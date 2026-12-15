import 'package:flutter/material.dart';

import '../models/reading.dart';

/// The table's line and the machine readings, already paired (see [pairReadings]).
class TableWork {
  /// People in tap order.
  final List<LineEntry> line;

  /// All readings in arrival order (discarded ones included).
  final List<MachineReading> readings;

  /// The kinds this table measures (from the day's tests).
  final List<String> kinds;

  TableWork(this.line, this.readings, this.kinds)
      : byPerson = _byPerson(readings),
        waiting = [for (final r in readings) if (!r.discarded && r.its == null) r];

  /// ITS -> kind -> their reading.
  final Map<String, Map<String, MachineReading>> byPerson;

  /// Readings no one in the line has yet (the reporter is behind the doctor).
  final List<MachineReading> waiting;

  static Map<String, Map<String, MachineReading>> _byPerson(List<MachineReading> readings) {
    final out = <String, Map<String, MachineReading>>{};
    for (final r in readings) {
      if (!r.discarded && r.its != null) out.putIfAbsent(r.its!, () => {})[r.kind] = r;
    }
    return out;
  }

  /// The tests this person still needs.
  List<String> pendingFor(String its) => [for (final k in kinds) if (!(byPerson[its]?.containsKey(k) ?? false)) k];

  /// Every test of the table has a reading for this person.
  bool done(String its) => kinds.isNotEmpty && pendingFor(its).isEmpty;

  /// People in the line still missing a test.
  int get pendingCount => line.where((e) => !done(e.its)).length;

  /// How many readings would go to a different person if [person] left the line.
  int shiftIfRemoved(LineEntry person) {
    final place = line.indexOf(person);
    final from = {for (final e in line.skip(place)) e.its};
    return readings.where((r) => !r.discarded && from.contains(r.its)).length;
  }

  /// How many readings would go to a different person if [reading] were discarded.
  int shiftIfDiscarded(MachineReading reading) =>
      readings.where((r) => r.kind == reading.kind && !r.discarded && r.seq > reading.seq).length;
}

/// The whole queue of the table, in order (#1 first), with each person's done and pending tests.
/// Updates live while readings arrive.
class LineScreen extends StatefulWidget {
  const LineScreen({
    super.key,
    required this.tableName,
    required this.work,
    required this.onRemove,
    required this.onDiscard,
  });

  final String tableName;
  final ValueNotifier<TableWork?> work;
  final void Function(LineEntry person) onRemove;
  final void Function(MachineReading reading) onDiscard;

  @override
  State<LineScreen> createState() => _LineScreenState();
}

class _LineScreenState extends State<LineScreen> {
  bool _pendingOnly = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TableWork?>(
      valueListenable: widget.work,
      builder: (context, work, _) {
        work ??= TableWork(const [], const [], const []);
        final places = {for (var i = 0; i < work.line.length; i++) work.line[i].id: i + 1};
        final shown = _pendingOnly ? work.line.where((e) => !work!.done(e.its)).toList() : work.line;
        final header = <Widget>[
          if (work.waiting.isNotEmpty) ...[
            _WaitingCard(readings: work.waiting, onDiscard: widget.onDiscard),
            const SizedBox(height: 12),
          ],
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text('All (${work.line.length})')),
              ButtonSegment(value: true, label: Text('Tests pending (${work.pendingCount})')),
            ],
            selected: {_pendingOnly},
            onSelectionChanged: (v) => setState(() => _pendingOnly = v.first),
          ),
          const SizedBox(height: 12),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                work.line.isEmpty
                    ? 'The line is empty. Search an ITS and tap "Add to Line".'
                    : 'Everyone in the line has all their tests.',
                textAlign: TextAlign.center,
              ),
            ),
        ];
        return Scaffold(
          appBar: AppBar(title: Text('Line · ${widget.tableName}')),
          body: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: header.length + shown.length,
            itemBuilder: (context, i) {
              if (i < header.length) return header[i];
              final person = shown[i - header.length];
              return _PersonTile(
                person: person,
                place: places[person.id]!,
                work: work!,
                onRemove: () => widget.onRemove(person),
                onDiscard: widget.onDiscard,
              );
            },
          ),
        );
      },
    );
  }
}

class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.readings, required this.onDiscard});

  final List<MachineReading> readings;
  final void Function(MachineReading) onDiscard;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${readings.length} ${readings.length == 1 ? 'reading is' : 'readings are'} waiting for an ITS',
              style: TextStyle(color: scheme.onTertiaryContainer, fontWeight: FontWeight.bold)),
          Text('They are tagged automatically to the next people you add to the line, in order.',
              style: TextStyle(color: scheme.onTertiaryContainer)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final r in readings.take(30))
              ActionChip(
                label: Text('${ReadingKind.label(r.kind)} ${r.display}'),
                tooltip: 'Tap to discard this reading',
                onPressed: () => onDiscard(r),
              ),
            if (readings.length > 30) Chip(label: Text('+${readings.length - 30} more')),
          ]),
        ]),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({
    required this.person,
    required this.place,
    required this.work,
    required this.onRemove,
    required this.onDiscard,
  });

  final LineEntry person;
  final int place;
  final TableWork work;
  final VoidCallback onRemove;
  final void Function(MachineReading) onDiscard;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final mine = work.byPerson[person.its] ?? const {};
    final pending = work.pendingFor(person.its);
    final done = work.done(person.its);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(
              backgroundColor: done ? scheme.primary : scheme.surfaceContainerHighest,
              foregroundColor: done ? scheme.onPrimary : scheme.onSurface,
              child: Text('#$place', style: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(person.name.isEmpty ? '(no name)' : person.name,
                    style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                Text(
                  done ? 'ITS ${person.its} · all tests done' : 'ITS ${person.its} · pending: ${pending.map(ReadingKind.label).join(', ')}',
                  style: theme.textTheme.bodySmall?.copyWith(color: done ? null : scheme.error),
                ),
              ]),
            ),
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (_) => onRemove(),
              itemBuilder: (_) => const [PopupMenuItem(value: 'remove', child: Text('Remove from the line'))],
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final kind in work.kinds)
              if (mine[kind] case final r?)
                ActionChip(
                  avatar: const Icon(Icons.check, size: 16),
                  label: Text('${ReadingKind.label(kind)} ${r.display}'),
                  tooltip: 'Tap to discard this reading',
                  onPressed: () => onDiscard(r),
                )
              else
                Chip(
                  avatar: Icon(Icons.hourglass_empty, size: 16, color: scheme.error),
                  label: Text('${ReadingKind.label(kind)} pending'),
                  side: BorderSide(color: scheme.error.withValues(alpha: 0.5)),
                  backgroundColor: scheme.surface,
                ),
          ]),
        ]),
      ),
    );
  }
}

/// For testing without Bluetooth machines: each press is one reading arriving from a machine.
/// Real machines need no buttons - their readings are tagged automatically when they arrive.
Future<void> showSimulatorSheet(
  BuildContext context, {
  required List<String> kinds,
  required bool kindsFromTests,
  List<String> wifiKinds = const [],
  required void Function(String kind, int count) onSimulate,
}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Machine simulator (testing only)', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Pretends to be the Bluetooth machines. Real machines need no buttons: '
                'their readings are tagged to the line automatically.',
                style: theme.textTheme.bodySmall,
              ),
              if (!kindsFromTests)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('No BP, RBS or weight test is set for today, so all are shown.',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                ),
              if (wifiKinds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                      '${wifiKinds.map(ReadingKind.label).join(', ')} ${wifiKinds.length == 1 ? 'is' : 'are'} on Wi-Fi '
                      'today (straight to the server), so not here.',
                      style: theme.textTheme.bodySmall),
                ),
              const SizedBox(height: 12),
              for (final kind in kinds)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => onSimulate(kind, 1),
                        icon: Icon(switch (kind) {
                          ReadingKind.bp => Icons.favorite_border,
                          ReadingKind.weight => Icons.monitor_weight_outlined,
                          _ => Icons.water_drop_outlined,
                        }),
                        label: Text('Send ${ReadingKind.label(kind)} reading'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(onPressed: () => onSimulate(kind, 10), child: const Text('×10')),
                  ]),
                ),
            ]),
          ),
        );
      },
    );
