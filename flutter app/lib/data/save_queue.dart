import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/participant.dart';
import 'api_client.dart';
import 'local_db.dart';

/// Sends the scanner's saves, and then the machine readings, to the server in the background, oldest first.
///
/// Every save is written to the device's outbox first (see [LocalDb.addSave]), so the scanner can
/// move on at once. This queue then sends the outbox in order. If the server can't be reached it
/// keeps the saves and tries again (every few seconds, up to every 30 s, and whenever the app comes
/// back to the foreground), so nothing is lost while the internet is down - even if the app is closed.
class SaveQueue extends ChangeNotifier with WidgetsBindingObserver {
  SaveQueue(this._db, this._api, this._deviceId, {this.onSignInNeeded});

  final LocalDb _db;
  final ApiClient Function() _api; // built each time, so a changed server address or new sign-in is used
  final String _deviceId;

  /// Called when the server refuses the sign-in (expired, or signed out by the admin), with the
  /// token that was refused.
  final void Function(String message, String? token)? onSignInNeeded;

  static const _batchSize = 20;
  static const _firstRetry = Duration(seconds: 3);
  static const _maxRetry = Duration(seconds: 30);

  int pending = 0; // waiting to be sent (saves + readings)
  int failed = 0; // refused by the server; shown to the user, not retried automatically
  int readingsPending = 0; // part of [pending]
  int readingsFailed = 0; // part of [failed]
  bool sending = false;
  bool offline = false; // last attempt could not reach the server
  // The server wants a new sign-in. Saves stay on the device and sending pauses (no retry timer)
  // until sendNow() is called after signing in.
  bool needsSignIn = false;
  String? lastError;

  bool _running = false;
  bool _again = false;
  Timer? _retryTimer;
  Duration _retryIn = _firstRetry;

  bool get allSaved => pending == 0 && failed == 0;

  /// Call once at app start: sends anything left over from last time.
  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    await _refreshCounts();
    sendNow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && pending > 0 && !needsSignIn) sendNow();
  }

  /// Stores [save] on the device (people are marked at once) and queues it for the server.
  Future<void> add(PendingSave save) async {
    await _db.addSave(save);
    await _refreshCounts();
    sendNow();
  }

  /// Try to send immediately (also cancels a waiting retry).
  void sendNow() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_running) {
      _again = true; // a save arrived while sending: go round once more
      return;
    }
    unawaited(_run());
  }

  Future<void> _run() async {
    _running = true;
    try {
      do {
        _again = false;
        await _sendAll();
        // sendNow() was called while this attempt ran (new save, retry button, app resumed):
        // try again at once rather than waiting for the retry timer.
        if (_again) {
          _retryTimer?.cancel();
          _retryTimer = null;
        }
      } while (_again);
    } finally {
      _running = false;
      sending = false;
      await _refreshCounts();
    }
  }

  /// A reading was added, or its tag changed (line fixed): send it.
  Future<void> readingsChanged() async {
    await _refreshCounts();
    sendNow();
  }

  // Saves first (they move people to tables), then readings.
  Future<void> _sendAll() async {
    if (await _sendSaves()) await _sendReadings();
  }

  /// Returns true when every save was sent.
  Future<bool> _sendSaves() async {
    while (true) {
      final batch = await _db.saves(status: 'pending', limit: _batchSize);
      if (batch.isEmpty) return true;
      sending = true;
      notifyListeners();

      final ids = batch.map((s) => s.id).toList();
      final api = _api();
      final ScanBatchResult result;
      try {
        result = await api.saveScans(batch, _deviceId);
      } on AuthException catch (e) {
        // Not the saves' fault: keep them as they are and wait for a sign-in (retrying can't help)
        needsSignIn = true;
        offline = false;
        lastError = e.message;
        _retryTimer?.cancel();
        _retryTimer = null;
        notifyListeners();
        onSignInNeeded?.call(e.message, api.token);
        return false;
      } on ApiException catch (e) {
        await _failedAttempt(ids, e.message, offline: e.offline);
        return false;
      } catch (e) {
        await _failedAttempt(ids, e.toString(), offline: false);
        return false;
      }

      offline = false;
      needsSignIn = false;
      lastError = null;
      _retryIn = _firstRetry;
      final answered = <String>[];
      for (final r in result.results) {
        if (!ids.contains(r.clientId)) continue;
        if (r.status == 'rejected') {
          await _db.markFailed(r.clientId, r.message ?? 'Refused by the server');
        } else {
          answered.add(r.clientId); // saved, or the server already had it
        }
      }
      await _db.removeSaves(answered);
      for (final e in result.tables.entries) {
        await _db.replaceTables(e.key, e.value);
      }
      await _refreshCounts();
      if (answered.isEmpty && result.results.every((r) => r.status != 'rejected')) {
        // The server answered without covering our saves - don't loop on it
        await _failedAttempt(ids, 'The server did not confirm the saves', offline: false);
        return false;
      }
    }
  }

  /// Returns true when every reading was sent.
  Future<bool> _sendReadings() async {
    while (true) {
      final batch = await _db.unsyncedReadings(limit: 50);
      if (batch.isEmpty) return true;
      sending = true;
      notifyListeners();

      final api = _api();
      final Map<String, (String, String?)> results;
      try {
        results = await api.saveReadings(batch, _deviceId);
      } on AuthException catch (e) {
        needsSignIn = true;
        offline = false;
        lastError = e.message;
        _retryTimer?.cancel();
        _retryTimer = null;
        notifyListeners();
        onSignInNeeded?.call(e.message, api.token);
        return false;
      } on ApiException catch (e) {
        await _failedAttempt(const [], e.message, offline: e.offline);
        return false;
      } catch (e) {
        await _failedAttempt(const [], e.toString(), offline: false);
        return false;
      }

      offline = false;
      needsSignIn = false;
      lastError = null;
      _retryIn = _firstRetry;
      var progressed = false;
      for (final r in batch) {
        final answer = results[r.id];
        if (answer == null) continue;
        progressed = true;
        if (answer.$1 == 'rejected') {
          await _db.markReadingRefused(r.id, r.version, answer.$2 ?? 'Refused by the server');
        } else {
          await _db.markReadingSynced(r.id, r.version); // saved, or the server has this version or newer
        }
      }
      await _refreshCounts();
      if (!progressed) {
        await _failedAttempt(const [], 'The server did not confirm the readings', offline: false);
        return false;
      }
    }
  }

  Future<void> _failedAttempt(List<String> ids, String error, {required bool offline}) async {
    this.offline = offline;
    lastError = error;
    await _db.markAttempt(ids, error);
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryIn, sendNow);
    final next = _retryIn * 2;
    _retryIn = next > _maxRetry ? _maxRetry : next;
  }

  Future<void> _refreshCounts() async {
    final c = await _db.outboxCounts();
    final r = await _db.readingCounts();
    readingsPending = r.pending;
    readingsFailed = r.failed;
    pending = c.pending + r.pending;
    failed = c.failed + r.failed;
    if (pending == 0) offline = false;
    notifyListeners();
  }

  // ---------- for the status sheet

  Future<List<PendingSave>> list() => _db.saves();

  Future<void> retry(String id) async {
    await _db.retryFailed(id);
    await _refreshCounts();
    sendNow();
  }

  Future<void> discard(String id) async {
    await _db.discardSave(id);
    await _refreshCounts();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    super.dispose();
  }
}
