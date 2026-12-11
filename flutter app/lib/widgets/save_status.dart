import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/save_queue.dart';
import '../models/participant.dart';

/// App bar chip showing whether saves have reached the server: "All saved", "Saving 3",
/// "Offline · 3 waiting" or "1 failed". Tap for details.
class SaveStatusButton extends StatelessWidget {
  const SaveStatusButton({super.key, required this.queue});

  final SaveQueue queue;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final (icon, label, color) = switch (queue) {
          SaveQueue(failed: > 0) => (Icons.error, '${queue.failed} failed', scheme.error),
          SaveQueue(pending: 0) => (Icons.cloud_done, 'All saved', null),
          SaveQueue(needsSignIn: true) => (Icons.lock_clock, 'Sign in · ${queue.pending} waiting', scheme.error),
          SaveQueue(offline: true) => (Icons.cloud_off, 'Offline · ${queue.pending} waiting', scheme.tertiary),
          _ => (Icons.cloud_upload, 'Saving ${queue.pending}', null),
        };
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: color),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _SaveStatusSheet(queue: queue),
            ),
            icon: Icon(icon),
            label: Text(label),
          ),
        );
      },
    );
  }
}

class _SaveStatusSheet extends StatefulWidget {
  const _SaveStatusSheet({required this.queue});
  final SaveQueue queue;

  @override
  State<_SaveStatusSheet> createState() => _SaveStatusSheetState();
}

class _SaveStatusSheetState extends State<_SaveStatusSheet> {
  List<PendingSave> _saves = [];

  @override
  void initState() {
    super.initState();
    widget.queue.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    widget.queue.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final saves = await widget.queue.list();
    if (mounted) setState(() => _saves = saves);
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.queue;
    final theme = Theme.of(context);
    final time = DateFormat('HH:mm:ss');
    final failed = _saves.where((s) => s.failed).toList();
    final waiting = _saves.where((s) => !s.failed).toList();

    final String summary;
    if (q.allSaved) {
      summary = 'Everything scanned on this device has reached the server.';
    } else if (q.pending > 0 && q.needsSignIn) {
      summary = '${q.pending} ${q.pending == 1 ? 'save is' : 'saves are'} kept on this device. The server needs '
          'you to sign in again (use "Sign in" at the top), then they are sent automatically. You can keep scanning.';
    } else if (q.pending > 0 && q.offline) {
      summary = '${q.pending} ${q.pending == 1 ? 'save is' : 'saves are'} kept on this device and will be sent '
          'automatically when the connection is back. You can keep scanning.';
    } else if (q.pending > 0) {
      summary = 'Sending ${q.pending} ${q.pending == 1 ? 'save' : 'saves'} to the server...';
    } else {
      summary = 'All other saves have reached the server.';
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text('Saving to the server', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(summary),
            if (q.lastError != null && q.pending > 0) ...[
              const SizedBox(height: 8),
              Text('Last try: ${q.lastError}', style: theme.textTheme.bodySmall),
            ],
            if (q.readingsPending > 0 || q.readingsFailed > 0) ...[
              const SizedBox(height: 8),
              Text([
                if (q.readingsPending > 0) '${q.readingsPending} machine ${q.readingsPending == 1 ? 'reading' : 'readings'} waiting to be sent',
                if (q.readingsFailed > 0) '${q.readingsFailed} refused by the server',
              ].join(' · ')),
            ],
            if (q.pending > 0) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: q.sending ? null : q.sendNow,
                icon: const Icon(Icons.sync),
                label: Text(q.sending ? 'Sending...' : 'Send now'),
              ),
            ],
            if (waiting.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Waiting', style: theme.textTheme.titleSmall),
              for (final s in waiting)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule),
                  title: Text(_describe(s)),
                  subtitle: Text('Saved at ${time.format(s.scannedAt)}'
                      '${s.attempts > 0 ? ' · ${s.attempts} ${s.attempts == 1 ? 'try' : 'tries'}' : ''}'),
                ),
            ],
            if (failed.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Refused by the server', style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.error)),
              for (final s in failed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
                  title: Text(_describe(s)),
                  subtitle: Text('${time.format(s.scannedAt)} · ${s.lastError ?? ''}'),
                  trailing: Wrap(children: [
                    IconButton(tooltip: 'Try again', icon: const Icon(Icons.refresh), onPressed: () => q.retry(s.id)),
                    IconButton(tooltip: 'Discard', icon: const Icon(Icons.delete_outline), onPressed: () => _discard(s)),
                  ]),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _discard(PendingSave s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this save?'),
        content: Text('${_describe(s)} will not be sent to the server. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Discard')),
        ],
      ),
    );
    if (ok == true) await widget.queue.discard(s.id);
  }

  static String _describe(PendingSave s) {
    final n = s.itsNumbers.length;
    final who = '$n ${n == 1 ? 'person' : 'people'} (ITS ${s.scannedIts})';
    return s.tableNumber == null ? who : '$who → Table ${s.tableNumber}';
  }
}
