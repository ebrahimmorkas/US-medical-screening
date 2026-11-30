import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../models/participant.dart';

/// Bottom sheet listing the tables with their people counts, to choose where [people] go.
/// Returns the chosen table, or null if closed. Nothing is saved here - that happens on Save.
Future<TableInfo?> showTablePicker(
  BuildContext context, {
  required Repository repo,
  required String date,
  required List<Participant> people,
  int? current,
}) =>
    showModalBottomSheet<TableInfo>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TablePicker(repo: repo, date: date, people: people, current: current),
    );

class _TablePicker extends StatefulWidget {
  const _TablePicker({required this.repo, required this.date, required this.people, this.current});

  final Repository repo;
  final String date;
  final List<Participant> people;
  final int? current; // table already chosen

  @override
  State<_TablePicker> createState() => _TablePickerState();
}

class _TablePickerState extends State<_TablePicker> {
  List<TableInfo> _tables = [];
  bool _refreshing = true;
  bool _offline = false; // the latest counts couldn't be fetched

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Show the counts on the device at once (including unsent saves),
    // then fetch the latest - other scanners save people too.
    final local = await widget.repo.db.tables(widget.date);
    if (!mounted) return;
    setState(() {
      _tables = local;
      _refreshing = true;
      _offline = false;
    });
    try {
      final fresh = await widget.repo.refreshTables(widget.date);
      if (mounted) setState(() => _tables = fresh);
    } catch (_) {
      if (mounted) setState(() => _offline = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fewest = _tables.isEmpty ? null : _tables.map((t) => t.people).reduce((a, b) => a < b ? a : b);
    final n = widget.people.length;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Choose a table for $n ${n == 1 ? 'person' : 'people'}', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(widget.people.map((p) => p.name.isEmpty ? p.its : p.name).join(', '),
                      style: theme.textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (_refreshing) const LinearProgressIndicator(),
            if (_offline)
              _Notice(
                icon: Icons.cloud_off,
                text: 'Offline - showing the counts on this device. Other scanners\' latest saves may be missing.',
                action: TextButton(onPressed: _load, child: const Text('Retry')),
              ),
            if (_tables.isEmpty && !_refreshing)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No tables are set up for today. Ask the admin to add tables.', textAlign: TextAlign.center),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final t in _tables)
                    ListTile(
                      selected: t.number == widget.current,
                      leading: CircleAvatar(child: Text('${t.number}')),
                      title: Text(t.name),
                      subtitle: t.people == fewest ? const Text('Fewest people') : null,
                      trailing: _Count(t.people, highlight: t.people == fewest),
                      onTap: () => Navigator.of(context).pop(t),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.people, {required this.highlight});
  final int people;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: highlight ? scheme.primaryContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        '$people ${people == 1 ? 'person' : 'people'}',
        style: TextStyle(fontWeight: FontWeight.bold, color: highlight ? scheme.onPrimaryContainer : null),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(children: [
        Icon(icon),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
        if (action != null) action!,
      ]),
    );
  }
}
