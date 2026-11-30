import '../widgets/save_status.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/api_client.dart';
import '../data/repository.dart';
import '../models/participant.dart';
import '../widgets/server_dialog.dart';
import 'reporter_screen.dart';
import 'screening_screen.dart';

/// Only today's screening is available: download today's people, then screening opens.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repo});

  final Repository repo;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late String _today;
  ScreeningDate? _server; // today's counts on the server (null = nothing uploaded)
  LocalDateInfo? _local; // today's data on this device
  String? _serverError;
  bool _needsSignIn = false; // the server refused the sign-in
  bool _loading = true;
  bool _downloading = false;

  Repository get repo => widget.repo;

  /// Today's date on this device, as YYYY-MM-DD.
  static String todayDate() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    repo.session.addListener(_onSessionChanged);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final today = todayDate();
    await repo.db.deleteAllExcept(today); // older days are not usable any more
    final local = await repo.db.dateInfo(today);
    ScreeningDate? server;
    String? error;
    var needsSignIn = false;
    try {
      final dates = await repo.serverDates();
      server = dates.where((d) => d.date == today && d.people > 0).firstOrNull;
    } on AuthException catch (e) {
      error = e.toString();
      needsSignIn = true; // the banner at the top offers "Sign in"
    } catch (e) {
      error = e.toString();
    }
    if (!mounted) return;
    setState(() {
      _today = today;
      _local = local;
      _server = server;
      _serverError = error;
      _needsSignIn = needsSignIn;
      _loading = false;
    });
  }

  // Signed in again after the sign-in expired: fetch the server's counts again
  void _onSessionChanged() {
    if (_needsSignIn && !repo.session.expired && mounted) _load();
  }

  @override
  void dispose() {
    repo.session.removeListener(_onSessionChanged);
    super.dispose();
  }

  /// Downloads today's people (only if changed) and opens screening as soon as it is done.
  Future<void> _download() async {
    final today = _today;
    setState(() => _downloading = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final changed = await repo.download(today);
      final info = await repo.db.dateInfo(today);
      messenger.showSnackBar(SnackBar(
        content: Text(changed ? 'Downloaded ${info?.count ?? 0} people' : 'Already up to date'),
      ));
      if (mounted) await _open();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _downloading = false);
      await _load();
    }
  }

  Future<void> _open() async {
    // A new day may have started while the app was open
    if (todayDate() != _today) return _load();
    // A reporter works at a table; scanners (and admins) scan families
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          repo.isReporter ? ReporterScreen(repo: repo, date: _today) : ScreeningScreen(repo: repo, date: _today),
    ));
    if (mounted) await _load();
  }

  Future<void> _editServer() async {
    if (await editServerAddress(context, repo)) await _load();
  }

  Future<void> _signOut() async {
    final unsent = repo.saves.pending + repo.saves.failed;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(unsent > 0
            ? '$unsent ${unsent == 1 ? 'save has' : 'saves have'} not reached the server yet. '
                'They stay on this phone and are sent after the next sign-in.'
            : 'You will need the password to sign in again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok == true) await repo.logout();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Medical Screening'),
        actions: [
          SaveStatusButton(queue: repo.saves),
          PopupMenuButton<String>(
            tooltip: 'Account and server',
            icon: const Icon(Icons.account_circle_outlined),
            onSelected: (value) => value == 'server' ? _editServer() : _signOut(),
            itemBuilder: (_) => [
              PopupMenuItem(
                enabled: false,
                child: Text('Signed in as ${repo.session.user?.username ?? '-'}'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'server',
                child: ListTile(leading: Icon(Icons.dns_outlined), title: Text('Server address')),
              ),
              const PopupMenuItem(
                value: 'signout',
                child: ListTile(leading: Icon(Icons.logout), title: Text('Sign out')),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading && !_downloading) const LinearProgressIndicator(),
            if (_serverError != null)
              Card(
                child: ListTile(
                  leading: Icon(_needsSignIn ? Icons.lock_clock : Icons.cloud_off),
                  title: Text(_needsSignIn ? 'Sign in again to reach the server' : 'Cannot reach the server'),
                  subtitle: Text(_local != null
                      ? 'You can still screen with the data already on this device.\n$_serverError'
                      : _serverError!),
                  trailing: _needsSignIn ? null : TextButton(onPressed: _load, child: const Text('Retry')),
                ),
              ),
            if (!_loading || _downloading) _todayCard(),
          ],
        ),
      ),
    );
  }

  Widget _todayCard() {
    final theme = Theme.of(context);
    final local = _local;
    final server = _server;
    final updateAvailable = local != null && server != null && server.people != local.count;

    final String serverLine;
    if (_serverError != null) {
      serverLine = 'Server: not reachable';
    } else if (server == null) {
      serverLine = 'No people uploaded for today yet';
    } else {
      serverLine = '${server.people} people on server (${server.hofs} families)';
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Today', style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
            Text(DateFormat('EEEE, d MMMM yyyy').format(DateTime.parse(_today)), style: theme.textTheme.headlineSmall),
            const SizedBox(height: 12),
            _line(Icons.cloud_outlined, serverLine),
            _line(
              local != null ? Icons.offline_pin : Icons.phone_android,
              local != null
                  ? 'On this device: ${local.count} people · checked ${_ago(local.syncedAt)}'
                      '${updateAvailable ? ' · update available' : ''}'
                  : 'Not downloaded on this device',
            ),
            const SizedBox(height: 16),
            if (_downloading)
              const Row(children: [
                SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Text('Downloading...'),
              ])
            else if (local == null)
              FilledButton.icon(
                onPressed: server == null ? null : _download,
                icon: const Icon(Icons.download),
                label: const Text('Download and start screening'),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _open,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start screening'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _serverError != null ? null : _download,
                    icon: const Icon(Icons.sync),
                    label: Text(updateAvailable ? 'Download update' : 'Check for updates'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _line(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]),
      );

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return DateFormat('d MMM, HH:mm').format(t);
  }
}
