import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/repository.dart';
import '../models/participant.dart';
import 'screening_screen.dart';

/// Lists screening dates (from the server and/or already on this device) and downloads them.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repo});

  final Repository repo;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Map<String, ScreeningDate> _server = {};
  Map<String, LocalDateInfo> _local = {};
  String? _serverError;
  bool _loading = true;
  final Set<String> _downloading = {};

  Repository get repo => widget.repo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final local = await repo.db.downloadedDates();
    Map<String, ScreeningDate> server = _server;
    String? error;
    try {
      server = {for (final d in await repo.serverDates()) d.date: d};
    } catch (e) {
      error = e.toString();
    }
    if (!mounted) return;
    setState(() {
      _local = {for (final d in local) d.date: d};
      _server = server;
      _serverError = error;
      _loading = false;
    });
  }

  Future<void> _download(String date, {bool open = false}) async {
    setState(() => _downloading.add(date));
    final messenger = ScaffoldMessenger.of(context);
    try {
      final changed = await repo.download(date);
      final info = await repo.db.dateInfo(date);
      messenger.showSnackBar(SnackBar(
        content: Text(changed ? 'Downloaded ${info?.count ?? 0} people' : 'Already up to date'),
      ));
      if (open && mounted) _open(date);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _downloading.remove(date));
      await _load();
    }
  }

  void _open(String date) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ScreeningScreen(repo: repo, date: date)));
  }

  Future<void> _delete(String date) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove from device?'),
        content: Text('The downloaded people for ${_formatDate(date)} will be removed from this phone. '
            'The server data is not affected.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await repo.db.deleteDate(date);
    await _load();
  }

  Future<void> _editServer() async {
    final controller = TextEditingController(text: repo.serverUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server address'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'http://192.168.1.10:5002'),
            ),
            const SizedBox(height: 12),
            Text(
              'Emulator: http://10.0.2.2:<port>\nPhone: your PC\'s Wi-Fi IP, e.g. http://192.168.1.10:<port>',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
        ],
      ),
    );
    if (url == null || url.trim().isEmpty) return;
    await repo.setServerUrl(url);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final dates = {..._server.keys, ..._local.keys}.toList()..sort((a, b) => b.compareTo(a));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Medical Screening'),
        actions: [IconButton(tooltip: 'Server address', icon: const Icon(Icons.dns_outlined), onPressed: _editServer)],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_serverError != null)
              MaterialBanner(
                leading: const Icon(Icons.cloud_off),
                content: Text('Offline - showing downloaded dates only.\n$_serverError'),
                actions: [TextButton(onPressed: _load, child: const Text('Retry'))],
              ),
            if (!_loading && dates.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('No screening dates yet. Upload people for a date from the web app, then pull to refresh.',
                    textAlign: TextAlign.center),
              ),
            for (final date in dates) _dateTile(date),
          ],
        ),
      ),
    );
  }

  Widget _dateTile(String date) {
    final local = _local[date];
    final server = _server[date];
    final busy = _downloading.contains(date);
    final outdated = local != null && server != null && server.people != local.count;

    final lines = <String>[
      if (server != null) '${server.people} people on server (${server.hofs} families)',
      if (local != null)
        'On device: ${local.count} people · checked ${_ago(local.syncedAt)}${outdated ? ' · update available' : ''}'
      else
        'Not downloaded',
    ];

    return ListTile(
      leading: Icon(local != null ? Icons.offline_pin : Icons.event, color: local != null ? Colors.teal : null),
      title: Text(_formatDate(date)),
      subtitle: Text(lines.join('\n')),
      isThreeLine: lines.length > 1,
      onTap: busy ? null : () => local != null ? _open(date) : _download(date, open: true),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)))
          else if (server != null)
            IconButton(
              tooltip: local == null ? 'Download' : 'Check for updates',
              icon: Icon(local == null ? Icons.download : Icons.sync),
              onPressed: () => _download(date),
            ),
          if (local != null && !busy)
            IconButton(tooltip: 'Remove from device', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(date)),
        ],
      ),
    );
  }

  static String _formatDate(String date) => DateFormat('EEE, d MMM yyyy').format(DateTime.parse(date));

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return DateFormat('d MMM, HH:mm').format(t);
  }
}
