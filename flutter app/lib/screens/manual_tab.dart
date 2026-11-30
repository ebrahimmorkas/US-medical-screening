import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../models/participant.dart';
import '../widgets/family_checklist.dart';
import '../widgets/its_input.dart';
import '../widgets/table_picker.dart';

/// Enter (or capture) an ITS number and show that person's family from the device.
class ManualTab extends StatefulWidget {
  const ManualTab({super.key, required this.repo, required this.date});

  final Repository repo;
  final String date;

  @override
  State<ManualTab> createState() => _ManualTabState();
}

class _ManualTabState extends State<ManualTab> with AutomaticKeepAliveClientMixin {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  String? _error; // e.g. "ITS Not present"
  Participant? _person; // the person whose ITS was entered
  Family? _family;
  List<Participant> _selected = []; // members present now (ticked in the checklist)
  LocalDateInfo? _info; // today's download: table mode
  TableInfo? _table; // table chosen for the selected people
  bool _saving = false;
  String? _lastSaved; // confirmation of the previous save

  @override
  void initState() {
    super.initState();
    widget.repo.db.dateInfo(widget.date).then((info) {
      if (mounted) setState(() => _info = info);
    });
  }

  @override
  bool get wantKeepAlive => true; // keep the result when switching to NFC and back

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
        _person = null;
        _family = null;
      });
      return;
    }
    final person = await widget.repo.db.findByIts(widget.date, its);
    final family = person == null ? null : await widget.repo.db.family(widget.date, person.hofId);
    if (!mounted) return;
    setState(() {
      _error = person == null ? 'ITS Not present' : null;
      _person = person;
      _family = family;
      _selected = family == null ? [] : defaultSelection(family);
      _table = null;
      if (person != null) _lastSaved = null;
    });
    if (person != null) _focus.unfocus();
  }

  void _clear() {
    _controller.clear();
    setState(() {
      _error = null;
      _person = null;
      _family = null;
      _selected = [];
      _table = null;
    });
    _focus.requestFocus();
  }

  bool get _assignsTables => _info?.assignsTables ?? false;

  String _people(int n) => '$n ${n == 1 ? 'person' : 'people'}';

  Future<void> _chooseTable() async {
    final table = await showTablePicker(
      context,
      repo: widget.repo,
      date: widget.date,
      people: _selected,
      current: _table?.number,
    );
    if (table != null && mounted) setState(() => _table = table);
  }

  /// Stores the save on the device and returns at once; the server gets it in the background.
  Future<void> _save() async {
    if (_assignsTables && _table == null) {
      await _chooseTable();
      if (_table == null || !mounted) return;
    }
    final people = List.of(_selected);
    final table = _assignsTables ? _table : null;
    setState(() => _saving = true);
    try {
      await widget.repo.save(
        date: widget.date,
        scannedIts: _person!.its,
        people: people,
        tableNumber: table?.number,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save on this device: $e')));
      }
      return;
    }
    String message = 'Saved ${_people(people.length)}';
    if (table != null) {
      final now = (await widget.repo.db.tables(widget.date)).where((t) => t.number == table.number).firstOrNull;
      message = 'Saved ${_people(people.length)} to ${table.name}'
          '${now == null ? '' : ' · ${table.name} now has ${_people(now.people)}'}';
    }
    if (!mounted) return;
    _clear(); // ready for the next card
    setState(() {
      _saving = false;
      _lastSaved = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ItsInput(
          controller: _controller,
          focusNode: _focus,
          onLookup: (_) => _lookup(),
          onEdited: () => setState(() => _error = null),
          onClear: _clear,
        ),
        const SizedBox(height: 16),
        if (_lastSaved != null) _SuccessCard(_lastSaved!),
        if (_error != null) _ErrorCard(message: _error!, its: _controller.text),
        if (_person != null && _family != null)
          FamilyChecklist(
            key: ValueKey('${widget.date}-${_person!.its}'),
            family: _family!,
            searchedIts: _person!.its,
            onChanged: (selected) => setState(() => _selected = selected),
          ),
        if (_family != null) ...[
          const SizedBox(height: 12),
          if (_assignsTables)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _selected.isEmpty || _saving ? null : _chooseTable,
              icon: const Icon(Icons.table_restaurant),
              label: Text(_table == null ? 'Choose table' : '${_table!.name} · tap to change'),
            )
          else
            Text(
              _info?.tableMode == null
                  ? 'The table mode is not set for today, so people are saved without a table. '
                      'Ask the admin, then tap "Check for updates" on the home screen.'
                  : 'Tables are not assigned today - Save records who is present.',
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _selected.isEmpty || _saving || (_assignsTables && _table == null) ? null : _save,
            icon: const Icon(Icons.save),
            label: Text(_selected.isEmpty
                ? 'Select who is present'
                : _assignsTables && _table == null
                    ? 'Choose a table to save'
                    : 'Save ${_people(_selected.length)}'),
          ),
        ],
      ],
    );
  }
}

class _SuccessCard extends StatelessWidget {
  const _SuccessCard(this.message);
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer,
      child: ListTile(
        leading: Icon(Icons.check_circle, color: scheme.onPrimaryContainer, size: 32),
        title: Text(message, style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.bold)),
        subtitle: Text('Enter the next ITS number. Sending to the server happens in the background (see the top bar).',
            style: TextStyle(color: scheme.onPrimaryContainer)),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.its});

  final String message;
  final String its;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: ListTile(
        leading: Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 32),
        title: Text(message,
            style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.bold, fontSize: 18)),
        subtitle: message == 'ITS Not present'
            ? Text('ITS $its is not in the downloaded list for this date.',
                style: TextStyle(color: scheme.onErrorContainer))
            : null,
      ),
    );
  }
}
