import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../widgets/save_status.dart';
import 'manual_tab.dart';

/// Screening for one date: find a person by NFC card or manually, pick who is present, choose a table, save.
class ScreeningScreen extends StatelessWidget {
  const ScreeningScreen({super.key, required this.repo, required this.date});

  final Repository repo;
  final String date;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: 1, // Manual is the default for now
      child: Scaffold(
        appBar: AppBar(
          title: Text('Screening · $date'),
          actions: [SaveStatusButton(queue: repo.saves)],
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.nfc), text: 'NFC'),
            Tab(icon: Icon(Icons.keyboard), text: 'Manual'),
          ]),
        ),
        body: TabBarView(children: [
          const _NfcTab(),
          ManualTab(repo: repo, date: date),
        ]),
      ),
    );
  }
}

class _NfcTab extends StatelessWidget {
  const _NfcTab();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.nfc, size: 64, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text('NFC card reading is coming soon', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text('Use the Manual tab to enter or capture the ITS number.', textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
