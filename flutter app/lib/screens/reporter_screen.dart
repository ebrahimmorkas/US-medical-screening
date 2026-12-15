import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../data/api_client.dart';
import '../data/repository.dart';
import '../data/ble/bluetooth_machines.dart';
import '../data/reading_source.dart';
import '../models/participant.dart';
import '../models/reading.dart';
import '../widgets/its_input.dart';
import '../widgets/save_status.dart';
import '../widgets/table_line.dart';
import 'machines_screen.dart';

/// Result of putting a searched person in the table's line.
typedef LinePlace = ({LineEntry entry, int place, bool added});

/// The reporter's screen for one date. First the reporter's table: given by the admin (opens directly)
/// or chosen here from the free tables. Then: how many people are pending at the table, and an ITS search
/// that shows whether the person is at this table, at another table (move them here), or at none
/// (e.g. skipped the scanner - assign them here). A person found at (or brought to) this table joins
/// the table's line; machine readings are tagged to the line in order (the n-th reading of each
/// machine goes to the n-th person), whichever of the two comes first.
class ReporterScreen extends StatefulWidget {
  const ReporterScreen({super.key, required this.repo, required this.date});

  final Repository repo;
  final String date;

  @override
  State<ReporterScreen> createState() => _ReporterScreenState();
}

class _ReporterScreenState extends State<ReporterScreen> {
  static const _refreshEvery = Duration(seconds: 15);

  Desk? _desk; // last answer from the server
  bool _loading = true;
  String? _error; // the desk could not be loaded
  bool _stale = false; // showing an older answer (the last refresh failed)
  int? _claiming;

  // People sent to my table from this phone that the server doesn't have yet (its -> name)
  Map<String, String> _unsent = {};

  Timer? _timer;

  // The line and readings of my table (from this phone's database)
  TableWork? _work;
  final _workNotifier = ValueNotifier<TableWork?>(null); // the same, for the open Line screen

  // Where readings come from. Only the simulator for now; Bluetooth machines will be another ReadingSource.
  final _simulator = SimulatedMachines();
  StreamSubscription<MachineEvent>? _readingSub;

  Repository get repo => widget.repo;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(_refreshEvery, (_) => _load(quiet: true));
    repo.saves.addListener(_mergeUnsent);
    _readingSub = _simulator.events.listen(_onReading);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _readingSub?.cancel();
    _simulator.dispose();
    _machineSub?.cancel();
    _machines?.dispose(); // disconnects; the machines keep unsent readings and send them next time
    _workNotifier.dispose();
    repo.saves.removeListener(_mergeUnsent);
    super.dispose();
  }

  /// The machine kinds this phone tags today (Bluetooth tests); all of them if the admin set no machine test
  /// (with a note on the screen). Tests set to Wi-Fi are left out: those machines send straight to the server.
  List<String> get _kinds {
    final desk = _desk;
    if (desk == null || !desk.hasMachineTests) return ReadingKind.all;
    return desk.machineKinds;
  }

  // Bluetooth BP monitors / glucometers / weighing scales (Android app only). Started once my table is known, so every reading
  // has a table to be tagged at.
  BluetoothMachines? _machines;
  StreamSubscription<MachineEvent>? _machineSub;

  void _startMachines() {
    if (kIsWeb || _machines != null) return;
    final machines = BluetoothMachines(repo.prefs);
    _machines = machines;
    _machineSub = machines.events.listen(_onReading);
    machines.start();
  }

  void _openMachines() {
    final machines = _machines;
    if (machines == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bluetooth machines work in the Android app (not in the browser).')));
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MachinesScreen(machines: machines)));
  }

  Future<void> _loadWork() async {
    final table = _desk?.table;
    if (table == null) return;
    _startMachines();
    final line = await repo.db.line(widget.date, table.number);
    final readings = await repo.db.readings(widget.date, table.number);
    if (!mounted) return;
    final work = TableWork(line, readings, _kinds);
    setState(() => _work = work);
    _workNotifier.value = work;
  }

  /// The person's place in my table's line, if they are in it.
  Future<LinePlace?> _findInLine(String its) async {
    final table = _desk?.table;
    if (table == null) return null;
    final place = await repo.db.linePlace(widget.date, table.number, its);
    return place == null ? null : (entry: place.$1, place: place.$2, added: false);
  }

  void _openLine(String tableName) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LineScreen(
          tableName: tableName,
          work: _workNotifier,
          onRemove: _removeFromLine,
          onDiscard: _discardReading,
        ),
      ));

  void _openSimulator() => showSimulatorSheet(
        context,
        kinds: _kinds,
        kindsFromTests: _desk?.hasMachineTests ?? false,
        wifiKinds: _desk?.wifiKinds ?? const [],
        onSimulate: (kind, count) => count == 1 ? _simulator.send(kind) : _simulator.burst(kind, count),
      );

  /// A reading arrived from a machine: store it, tag it to the next person, tell the reporter where it went.
  Future<void> _onReading(MachineEvent e) async {
    final table = _desk?.table;
    if (table == null) return;
    // Today this test's machine sends over Wi-Fi, straight to the server: a Bluetooth reading of it is not used
    if (_desk?.wifiKinds.contains(e.kind) ?? false) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('${ReadingKind.label(e.kind)} reading from ${e.source} not used: '
              '${ReadingKind.label(e.kind)} is set to Wi-Fi today'),
        ));
      return;
    }
    final r = await repo.addReading(widget.date, table.number, e);
    await _loadWork();
    if (!mounted) return;
    final to = r.its == null
        ? 'waiting for an ITS'
        : '-> ${_work?.line.where((p) => p.its == r.its).firstOrNull?.name ?? 'ITS ${r.its}'}';
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text('${ReadingKind.label(r.kind)} ${r.display} $to'),
      duration: const Duration(seconds: 2),
    ));
  }

  /// Puts the person at the end of my table's line (or finds their place if already in it).
  Future<LinePlace?> _addToLine(Participant p) async {
    final table = _desk?.table;
    if (table == null) return null;
    final existing = await repo.tapIts(widget.date, table.number, p.its, p.name);
    final place = await repo.db.linePlace(widget.date, table.number, p.its);
    await _loadWork();
    return place == null ? null : (entry: place.$1, place: place.$2, added: existing == null);
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ==
      true;

  /// Takes a person out of the line (they left before their test). Readings after them move up by one person.
  Future<void> _removeFromLine(LineEntry person, {bool ask = true}) async {
    final work = _work;
    if (work == null) return;
    if (ask) {
      final shift = work.shiftIfRemoved(person);
      final own = (work.byPerson[person.its] ?? const {}).values.map((r) => '${ReadingKind.label(r.kind)} ${r.display}');
      final ok = await _confirm(
        'Remove ${person.name.isEmpty ? 'ITS ${person.its}' : person.name} from the line?',
        [
          'Use this when someone left the line before their test.',
          if (own.isNotEmpty) 'They already have: ${own.join(', ')}. That reading will go to the next person.',
          shift == 0
              ? 'No reading changes person.'
              : '$shift ${shift == 1 ? 'reading moves' : 'readings move'} to the next person in the line.',
        ].join('\n\n'),
        'Remove',
      );
      if (!ok) return;
    }
    await repo.removeFromLine(person.id);
    await _loadWork();
  }

  /// Throws a wrong reading away (it was taken again). Later readings of that machine move back one person.
  Future<void> _discardReading(MachineReading r) async {
    final work = _work;
    if (work == null) return;
    final shift = work.shiftIfDiscarded(r);
    final owner = r.its == null ? null : work.line.where((p) => p.its == r.its).firstOrNull;
    final ok = await _confirm(
      'Discard ${ReadingKind.label(r.kind)} ${r.display}?',
      [
        if (owner != null) 'It is now tagged to ${owner.name.isEmpty ? 'ITS ${owner.its}' : owner.name}.',
        'Use this when the machine gave a wrong reading and the test was done again.',
        shift == 0
            ? 'No other reading changes person.'
            : shift == 1
                ? 'The next ${ReadingKind.label(r.kind)} reading moves one person earlier.'
                : 'The $shift ${ReadingKind.label(r.kind)} readings after it each move one person earlier.',
      ].join('\n\n'),
      'Discard',
    );
    if (!ok) return;
    await repo.discardReading(r.id);
    await _loadWork();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      final desk = await repo.desk(widget.date);
      if (!mounted) return;
      setState(() {
        _desk = desk;
        _error = null;
        _stale = false;
      });
      await _mergeUnsent();
      await _loadWork();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _desk == null ? _error = e.message : _stale = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Adds this phone's waiting saves for my table to the pending list, so the count goes up at once.
  Future<void> _mergeUnsent() async {
    final mine = _desk?.table?.number;
    if (mine == null) return;
    final onServer = _desk!.people.map((p) => p.its).toSet();
    final unsent = <String, String>{};
    for (final s in await repo.saves.list()) {
      if (s.failed || s.date != widget.date || s.tableNumber != mine) continue;
      for (final its in s.itsNumbers) {
        if (onServer.contains(its) || unsent.containsKey(its)) continue;
        unsent[its] = (await repo.db.findByIts(widget.date, its))?.name ?? '';
      }
    }
    if (!mounted) return;
    final sent = _unsent.keys.any((its) => !unsent.containsKey(its));
    setState(() => _unsent = unsent);
    if (sent) unawaited(_load(quiet: true)); // the server has them now: get its count
  }

  Future<void> _claim(DeskTable t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Sit at ${t.name}?'),
        content: const Text('No other reporter can take this table today.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Take this table')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _claiming = t.number);
    try {
      final desk = await repo.claimTable(widget.date, t.number);
      if (mounted) setState(() => _desk = desk);
      await _mergeUnsent();
      await _loadWork();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      await _load(quiet: true); // someone else may have taken it: show the latest
    } finally {
      if (mounted) setState(() => _claiming = null);
    }
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Leave ${_desk!.table!.name}?'),
        content: const Text('The table becomes free for another reporter. The people assigned to it stay there.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave table')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final desk = await repo.releaseTable(widget.date);
      if (mounted) setState(() => _desk = desk);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final desk = _desk;
    final table = desk?.table;

    if (desk == null || table == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text('Choose your table · ${widget.date}'),
          actions: [SaveStatusButton(queue: repo.saves)],
        ),
        body: RefreshIndicator(onRefresh: _load, child: _chooser(desk)),
      );
    }

    final work = _work ?? TableWork(const [], const [], _kinds);
    // At my table: everyone assigned here (incl. this phone's unsent moves); pending = at least one test not done
    final everyone = [
      for (final e in _unsent.entries) DeskPerson(its: e.key, name: e.value, isHof: false),
      ...desk.people,
    ];
    final pending = everyone.where((p) => !(p.done || work.done(p.its))).length;

    return DefaultTabController(
      length: 2,
      initialIndex: 1, // Manual, like the scanner
      child: Scaffold(
        appBar: AppBar(
          title: Text(table.name),
          actions: [
            if (_machines case final machines?)
              ListenableBuilder(
                listenable: machines,
                builder: (context, _) {
                  final connected = machines.machines.where((m) => m.state == MachineState.connected).length;
                  return IconButton(
                    tooltip: 'Bluetooth machines',
                    onPressed: _openMachines,
                    icon: Badge(
                      isLabelVisible: machines.machines.isNotEmpty,
                      label: Text('${machines.machines.length}'),
                      child: Icon(connected > 0 ? Icons.bluetooth_connected : Icons.bluetooth),
                    ),
                  );
                },
              ),
            SaveStatusButton(queue: repo.saves),
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'leave' => _leave(),
                'simulator' => _openSimulator(),
                _ => _load(),
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
                const PopupMenuItem(value: 'simulator', child: Text('Machine simulator (testing)')),
                if (!desk.givenByAdmin) const PopupMenuItem(value: 'leave', child: Text('Leave this table')),
              ],
            ),
          ],
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.nfc), text: 'NFC'),
            Tab(icon: Icon(Icons.keyboard), text: 'Manual'),
          ]),
        ),
        body: TabBarView(children: [
          const _NfcComingSoon(),
          _ReporterSearch(
            repo: repo,
            date: widget.date,
            table: table,
            header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _TableCard(
                wifiKinds: desk.wifiKinds,
                table: table,
                pending: pending,
                done: everyone.length - pending,
                unsent: _unsent.length,
                stale: _stale,
                loading: _loading,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => _openLine(table.name),
                icon: const Icon(Icons.format_list_numbered),
                label: Text([
                  'Line · ${work.line.length} ${work.line.length == 1 ? 'person' : 'people'}',
                  if (work.pendingCount > 0) '${work.pendingCount} with tests pending',
                  if (work.waiting.isNotEmpty) '${work.waiting.length} readings waiting for an ITS',
                ].join(' · ')),
              ),
            ]),
            onSent: _mergeUnsent,
            findInLine: _findInLine,
            onAddToLine: _addToLine,
            onUndoLine: (e) => _removeFromLine(e, ask: false),
          ),
        ]),
      ),
    );
  }

  Widget _chooser(Desk? desk) {
    final theme = Theme.of(context);
    if (desk == null) {
      return ListView(padding: const EdgeInsets.all(24), children: [
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else ...[
          const Icon(Icons.cloud_off, size: 48),
          const SizedBox(height: 12),
          Text('Could not load the tables', style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(_error ?? '', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Center(child: FilledButton(onPressed: _load, child: const Text('Try again'))),
        ],
      ]);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('The admin has not given you a table today. Choose a free table:', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text('Each table can have only one reporter.'),
        const SizedBox(height: 12),
        if (desk.tables.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No tables are set up for today. Ask the admin to add tables.'),
            ),
          ),
        for (final t in desk.tables)
          Card(
            child: ListTile(
              enabled: t.free && _claiming == null,
              leading: CircleAvatar(child: Text('${t.number}')),
              title: Text(t.name),
              subtitle: Text(t.free ? 'Free · ${t.people} assigned' : 'Taken by ${t.reporterName}'),
              trailing: _claiming == t.number
                  ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(t.free ? Icons.chevron_right : Icons.lock_outline),
              onTap: () => _claim(t),
            ),
          ),
      ],
    );
  }
}

/// "At your table: 12 pending" - people at my table still missing at least one test. No list of names.
class _TableCard extends StatelessWidget {
  const _TableCard({
    required this.table,
    required this.pending,
    required this.done,
    required this.unsent,
    required this.stale,
    required this.loading,
    this.wifiKinds = const [],
  });

  final List<String> wifiKinds;
  final DeskTable table;
  final int pending;
  final int done;
  final int unsent;
  final bool stale;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final fg = scheme.onPrimaryContainer;
    final notes = [
      '$done done',
      if (unsent > 0) '$unsent waiting to be sent',
      if (stale) 'offline - may be out of date',
    ];
    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('At your table', style: theme.textTheme.titleMedium?.copyWith(color: fg)),
              const SizedBox(height: 4),
              Text('$pending pending',
                  style: theme.textTheme.headlineMedium?.copyWith(color: fg, fontWeight: FontWeight.bold)),
              Text('Pending = at least one test not done yet · ${notes.join(' · ')}', style: TextStyle(color: fg)),
              if (wifiKinds.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(children: [
                  Icon(Icons.wifi, size: 16, color: fg),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${wifiKinds.map(ReadingKind.label).join(', ')} over Wi-Fi: straight to the server, '
                      'not tagged here',
                      style: theme.textTheme.bodySmall?.copyWith(color: fg),
                    ),
                  ),
                ]),
              ],
            ]),
          ),
          if (loading) const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ),
    );
  }
}

/// ITS search for the reporter: shows the person's record and where they are.
/// At my table: "Add to Line". At another table / none: move or assign them here first.
class _ReporterSearch extends StatefulWidget {
  const _ReporterSearch({
    required this.repo,
    required this.date,
    required this.table,
    required this.header,
    required this.onSent,
    required this.findInLine,
    required this.onAddToLine,
    required this.onUndoLine,
  });

  final Repository repo;
  final String date;
  final DeskTable table;
  final Widget header;
  final VoidCallback onSent;
  final Future<LinePlace?> Function(String its) findInLine;
  final Future<LinePlace?> Function(Participant) onAddToLine;
  final Future<void> Function(LineEntry) onUndoLine;

  @override
  State<_ReporterSearch> createState() => _ReporterSearchState();
}

class _ReporterSearchState extends State<_ReporterSearch> with AutomaticKeepAliveClientMixin {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  PersonAtTable? _result;
  LinePlace? _inLine; // the searched person's place, if already in the line
  String? _error; // e.g. "ITS Not present"
  bool _searching = false;
  bool _busy = false;
  ({String name, LinePlace place})? _added; // last person added to the line (with Undo)

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final its = _controller.text.trim();
    if (!RegExp(r'^\d{8}$').hasMatch(its)) {
      setState(() {
        _error = 'ITS number must be 8 digits';
        _result = null;
      });
      return;
    }
    // The lookup runs at the 8th digit and again on Enter: once is enough
    if (_searching || _result?.person.its == its) return;
    setState(() {
      _searching = true;
      _added = null;
    });
    try {
      final r = await widget.repo.personAtTable(widget.date, its);
      final inLine = r == null ? null : await widget.findInLine(its);
      if (!mounted) return;
      setState(() {
        _result = r;
        _inLine = inLine;
        _error = r == null ? 'ITS Not present' : null;
      });
      if (r != null) _focus.unfocus();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _clear() {
    _controller.clear();
    setState(() {
      _result = null;
      _inLine = null;
      _error = null;
    });
    _focus.requestFocus();
  }

  /// Puts the person at the end of the line; readings already waiting are tagged to them at once.
  Future<void> _addToLine() async {
    final r = _result!;
    setState(() => _busy = true);
    final place = await widget.onAddToLine(r.person);
    if (!mounted) return;
    setState(() => _busy = false);
    if (place == null) return;
    _clear();
    setState(() => _added = (name: r.person.name.isEmpty ? 'ITS ${r.person.its}' : r.person.name, place: place));
  }

  /// Sends the person to my table (moving them from another table, or a first assignment).
  /// Stored on the phone at once; the server gets it in the background. Then "Add to Line" is offered.
  Future<void> _bringHere() async {
    final r = _result!;
    final moving = r.tableNumber != null;
    setState(() => _busy = true);
    try {
      await widget.repo.save(
        date: widget.date,
        scannedIts: r.person.its,
        people: [r.person],
        tableNumber: widget.table.number,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save on this phone: $e')));
      }
      return;
    }
    if (!mounted) return;
    final name = r.person.name.isEmpty ? 'ITS ${r.person.its}' : r.person.name;
    setState(() {
      _busy = false;
      _result = PersonAtTable(
        person: r.person,
        tableNumber: widget.table.number,
        tableName: widget.table.name,
        fromDevice: r.fromDevice,
      );
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(moving
          ? 'Moved $name from ${r.tableName ?? 'Table ${r.tableNumber}'} to ${widget.table.name}'
          : 'Assigned $name to ${widget.table.name}'),
    ));
    widget.onSent();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        widget.header,
        const SizedBox(height: 16),
        ItsInput(
          controller: _controller,
          focusNode: _focus,
          onLookup: (_) => _lookup(),
          onEdited: () => setState(() {
            _error = null;
            if (_result != null && _controller.text.trim() != _result!.person.its) {
              _result = null;
              _inLine = null;
            }
          }),
          onClear: _clear,
        ),
        const SizedBox(height: 16),
        if (_searching) const LinearProgressIndicator(),
        if (_added case final a?)
          Card(
            color: scheme.primaryContainer,
            child: ListTile(
              leading: Icon(Icons.check_circle, color: scheme.onPrimaryContainer, size: 32),
              title: Text('${a.name} added to the line as #${a.place.place}',
                  style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.bold)),
              subtitle: Text('Enter the next ITS number', style: TextStyle(color: scheme.onPrimaryContainer)),
              trailing: TextButton(
                onPressed: () async {
                  await widget.onUndoLine(a.place.entry);
                  if (mounted) setState(() => _added = null);
                },
                child: const Text('Undo'),
              ),
            ),
          ),
        if (_error != null)
          Card(
            color: scheme.errorContainer,
            child: ListTile(
              leading: Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 32),
              title: Text(_error!,
                  style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.bold, fontSize: 18)),
              subtitle: _error == 'ITS Not present'
                  ? Text('ITS ${_controller.text} is not in the list for this date.',
                      style: TextStyle(color: scheme.onErrorContainer))
                  : null,
            ),
          ),
        if (_result != null) _resultCard(_result!),
      ],
    );
  }

  Widget _resultCard(PersonAtTable r) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final here = r.tableNumber == widget.table.number;
    final elsewhere = r.tableNumber != null && !here;
    final inLine = _inLine;

    final (Color bg, Color fg, IconData icon, String status, String? detail) = here
        ? (
            scheme.primaryContainer,
            scheme.onPrimaryContainer,
            Icons.check_circle,
            'At your table',
            inLine == null ? null : 'Already in the line as #${inLine.place}',
          )
        : elsewhere
            ? (
                scheme.tertiaryContainer,
                scheme.onTertiaryContainer,
                Icons.swap_horiz,
                'Not assigned to this table',
                'Assigned to ${r.tableName ?? 'Table ${r.tableNumber}'}',
              )
            : (
                scheme.errorContainer,
                scheme.onErrorContainer,
                Icons.help_outline,
                'Not assigned to any table',
                'This person may have skipped the scanner.',
              );

    final (String? label, IconData? buttonIcon, VoidCallback? action) = here
        ? (inLine == null ? ('Add to Line', Icons.playlist_add, _addToLine) : (null, null, null))
        : elsewhere
            ? ('Move to my table (${widget.table.name})', Icons.swap_horiz, _bringHere)
            : ('Assign to my table (${widget.table.name})', Icons.add, _bringHere);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: CircleAvatar(child: Icon(r.person.isHof ? Icons.home_outlined : Icons.person_outline)),
            title: Text(r.person.name.isEmpty ? '(no name)' : r.person.name, style: theme.textTheme.titleMedium),
            subtitle: Text('ITS ${r.person.its} · ${r.person.isHof ? 'HOF' : 'Family member'} · HOF ID ${r.person.hofId}'),
          ),
          Container(
            color: bg,
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Icon(icon, color: fg, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(status, style: theme.textTheme.titleMedium?.copyWith(color: fg, fontWeight: FontWeight.bold)),
                  if (detail != null) Text(detail, style: TextStyle(color: fg)),
                ]),
              ),
            ]),
          ),
          if (r.fromDevice)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('Offline - the table is from this phone\'s download and may be out of date.',
                  style: theme.textTheme.bodySmall),
            ),
          if (label != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _busy ? null : action,
                icon: Icon(buttonIcon),
                label: Text(label),
              ),
            ),
        ],
      ),
    );
  }
}

class _NfcComingSoon extends StatelessWidget {
  const _NfcComingSoon();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.nfc, size: 64, color: theme.colorScheme.outline),
          const SizedBox(height: 16),
          Text('NFC card reading is coming soon', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text('Use the Manual tab to enter or capture the ITS number.', textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}
