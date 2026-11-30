import 'package:flutter/material.dart';

import '../models/participant.dart';

/// The HOF and family members as checkboxes. Everyone not saved yet starts selected;
/// people already saved start unticked (tick them to save again, e.g. to move them to another table).
class FamilyChecklist extends StatefulWidget {
  const FamilyChecklist({super.key, required this.family, required this.searchedIts, this.onChanged});

  final Family family;
  final String searchedIts;
  final ValueChanged<List<Participant>>? onChanged;

  @override
  State<FamilyChecklist> createState() => _FamilyChecklistState();
}

/// Who is ticked when a family is shown: everyone not saved yet (and not at a table).
List<Participant> defaultSelection(Family family) =>
    family.everyone.where((p) => p.tableNumber == null && !p.checkedIn).toList();

class _FamilyChecklistState extends State<FamilyChecklist> {
  late final Set<String> _selected = defaultSelection(widget.family).map((p) => p.its).toSet();

  List<Participant> get selected => widget.family.everyone.where((p) => _selected.contains(p.its)).toList();

  void _toggle(String its, bool on) {
    setState(() => on ? _selected.add(its) : _selected.remove(its));
    widget.onChanged?.call(selected);
  }

  void _toggleAll(bool on) {
    setState(() {
      _selected.clear();
      if (on) _selected.addAll(widget.family.everyone.map((p) => p.its));
    });
    widget.onChanged?.call(selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final family = widget.family;
    final everyone = family.everyone;
    final allOn = _selected.length == everyone.length;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            tristate: true,
            value: allOn ? true : (_selected.isEmpty ? false : null),
            onChanged: (_) => _toggleAll(!allOn),
            title: Text('Family · HOF ID ${family.hofId}', style: theme.textTheme.titleMedium),
            subtitle: Text('${_selected.length} of ${everyone.length} selected'),
            tileColor: theme.colorScheme.secondaryContainer,
          ),
          if (family.hof == null)
            const ListTile(
              leading: Icon(Icons.warning_amber),
              title: Text('Head of Family is not in the downloaded list'),
            ),
          for (final p in everyone)
            CheckboxListTile(
              value: _selected.contains(p.its),
              onChanged: (v) => _toggle(p.its, v ?? false),
              secondary: CircleAvatar(child: Icon(p.isHof ? Icons.home_outlined : Icons.person_outline)),
              title: Text(p.name.isEmpty ? '(no name)' : p.name),
              subtitle: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('ITS ${p.its}'),
                  _Tag(p.isHof ? 'HOF' : 'Family member', theme.colorScheme.primary),
                  if (p.its == widget.searchedIts) _Tag('Searched', theme.colorScheme.tertiary),
                  if (p.tableNumber != null)
                    _Tag('Table ${p.tableNumber}', theme.colorScheme.error)
                  else if (p.checkedIn)
                    _Tag('Already saved', theme.colorScheme.error),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: color), borderRadius: BorderRadius.circular(4)),
        child: Text(text, style: TextStyle(fontSize: 11, color: color)),
      );
}
