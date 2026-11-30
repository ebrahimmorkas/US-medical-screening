import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/participant.dart';
import '../models/reading.dart';
import 'api_client.dart';
import 'local_db.dart';
import 'reading_source.dart';
import 'save_queue.dart';

/// Who is signed in on this device. The UI listens to it.
class SessionState extends ChangeNotifier {
  /// The account signed in on this device (kept until "Sign out", also while offline).
  AuthUser? user;

  /// The server refused the sign-in (expired, signed out by the admin, password changed).
  /// Screening can go on with the data on the device; saves wait until the user signs in again.
  bool expired = false;
  String? message;

  bool get signedIn => user != null;

  void _set({AuthUser? user, required bool expired, String? message}) {
    this.user = user;
    this.expired = expired;
    this.message = message;
    notifyListeners();
  }
}

/// Single entry point for the UI: sign-in, server settings, downloading, offline lookups and saving.
class Repository {
  Repository._(this.db, this._prefs, String deviceId) {
    saves = SaveQueue(db, () => _api, deviceId, onSignInNeeded: _signInNeeded);
    final username = _prefs.getString(_userKey);
    final role = _prefs.getString(_roleKey);
    if (username != null && role != null) {
      session.user = AuthUser(username, role);
      session.expired = _prefs.getString(_tokenKey) == null;
    }
  }

  final LocalDb db;
  final SharedPreferences _prefs;

  /// Settings stored on this phone (e.g. the Bluetooth machines a reporter added).
  SharedPreferences get prefs => _prefs;

  /// Saves waiting for the server (sent in the background).
  late final SaveQueue saves;

  final session = SessionState();

  /// Roles that may use this app. A reporter sits at one table and gets the reporter screen.
  static const appRoles = {'scanner', 'reporter', 'admin', 'superadmin'};

  /// The signed-in user works at a table (reporter screen) rather than scanning families.
  bool get isReporter => session.user?.role == 'reporter';

  // Browser and USB phone with `adb reverse tcp:5002 tcp:5002` reach the PC as localhost.
  // Android emulator: http://10.0.2.2:5002. Phone over Wi-Fi: the PC's Wi-Fi IP (or the deployed server URL).
  // The hosted backend is built in with: flutter build apk --dart-define=SERVER_URL=https://...
  static const defaultServerUrl = String.fromEnvironment('SERVER_URL', defaultValue: 'http://localhost:5002');
  static const _serverKey = 'server_url';
  static const _deviceKey = 'device_id';
  // Sign-in, kept in the app's private storage on the phone
  static const _tokenKey = 'auth_token';
  static const _userKey = 'auth_username';
  static const _roleKey = 'auth_role';

  static Future<Repository> create() async {
    final prefs = await SharedPreferences.getInstance();
    var deviceId = prefs.getString(_deviceKey);
    if (deviceId == null) {
      deviceId = newId();
      await prefs.setString(_deviceKey, deviceId);
    }
    final repo = Repository._(await LocalDb.open(), prefs, deviceId);
    await repo.saves.start(); // sends saves left from last time
    return repo;
  }

  /// Random 128-bit id (hex).
  static String newId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  String get serverUrl => _prefs.getString(_serverKey) ?? defaultServerUrl;

  Future<void> setServerUrl(String url) async {
    await _prefs.setString(
        _serverKey, url.trim().replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/api$'), ''));
    saves.sendNow(); // waiting saves can go to the new address
  }

  ApiClient get _api => ApiClient(serverUrl, token: _prefs.getString(_tokenKey));

  // ---------- sign-in

  static String get _deviceName =>
      'Scanning app (${kIsWeb ? 'browser' : defaultTargetPlatform.name})';

  /// Signs in and stores the token on the device. Waiting saves are sent right after.
  /// Throws [ApiException] for a wrong password, no connection, or an account that can't use this app.
  Future<AuthUser> login(String username, String password) async {
    final result = await ApiClient(serverUrl).login(username.trim(), password, deviceName: _deviceName);
    if (!appRoles.contains(result.user.role)) {
      unawaited(ApiClient(serverUrl, token: result.token).logout().catchError((_) {}));
      throw ApiException('${result.user.username} is a ${result.user.role} user and can\'t use the scanning app. '
          'Sign in with a scanner or reporter user.');
    }
    await _prefs.setString(_tokenKey, result.token);
    await _prefs.setString(_userKey, result.user.username);
    await _prefs.setString(_roleKey, result.user.role);
    session._set(user: result.user, expired: false);
    saves.sendNow(); // saves that waited for a sign-in
    return result.user;
  }

  /// Signs out on this device. Unsent saves stay on the device and are sent after the next sign-in.
  Future<void> logout() async {
    final api = _api;
    await _prefs.remove(_tokenKey);
    await _prefs.remove(_userKey);
    await _prefs.remove(_roleKey);
    session._set(user: null, expired: false);
    // Tell the server too, but don't wait for it (the phone may be offline)
    if (api.token != null) unawaited(api.logout().catchError((_) {}));
  }

  /// The server refused [failedToken]: forget it, and ask the user to sign in again.
  void _signInNeeded(String message, String? failedToken) {
    final current = _prefs.getString(_tokenKey);
    if (current != null && current != failedToken) return; // already signed in again with a new token
    if (current == null && session.expired) return; // already asking
    unawaited(_prefs.remove(_tokenKey));
    session._set(user: session.user, expired: true, message: message);
  }

  /// Runs a server call; an [AuthException] also switches the app to "sign in again".
  Future<T> _call<T>(Future<T> Function(ApiClient api) request) async {
    final api = _api;
    try {
      return await request(api);
    } on AuthException catch (e) {
      _signInNeeded(e.message, api.token);
      rethrow;
    }
  }

  // ---------- data

  Future<List<ScreeningDate>> serverDates() => _call((api) => api.dates());

  /// Downloads the people, tables and table mode of [date] (only if they changed since the last download).
  /// Returns true if new data was stored.
  Future<bool> download(String date) async {
    final local = await db.dateInfo(date);
    final result = await _call((api) => api.syncParticipants(date, version: local?.version));
    if (result.upToDate) {
      await db.markChecked(date);
      return false;
    }
    await db.replaceDate(date, result.version, result.participants,
        tableMode: result.tableMode, tables: result.tables);
    return true;
  }

  /// Latest table counts (other scanners save people too), including this device's unsent saves.
  /// Throws [ApiException] if the server can't be reached; the caller can fall back to [LocalDb.tables].
  Future<List<TableInfo>> refreshTables(String date) async {
    await db.replaceTables(date, await _call((api) => api.tables(date)));
    return db.tables(date);
  }

  /// Saves these people as present (at [tableNumber], if tables are assigned).
  /// Returns as soon as it is stored on the device; the server gets it in the background.
  Future<void> save({
    required String date,
    required String scannedIts,
    required List<Participant> people,
    int? tableNumber,
  }) =>
      saves.add(PendingSave(
        id: newId(),
        date: date,
        scannedIts: scannedIts,
        itsNumbers: people.map((p) => p.its).toList(),
        tableNumber: tableNumber,
        previousTables: {for (final p in people) p.its: p.tableNumber},
        scannedAt: DateTime.now(),
      ));

  // ---------- reporter's table

  Future<Desk> desk(String date) => _call((api) => api.desk(date));

  Future<Desk> claimTable(String date, int number) => _call((api) => api.claimTable(date, number));

  Future<Desk> releaseTable(String date) => _call((api) => api.releaseTable(date));

  // ---------- the table's line and machine readings (stored on the phone first, sent in the background)

  /// Adds the person to the end of the table's line; readings already waiting may get tagged to them.
  /// Returns null if added, or their entry if they were already in the line.
  Future<LineEntry?> tapIts(String date, int tableNumber, String its, String name) async {
    final existing = await db.tapIts(date, tableNumber, its, name);
    if (existing == null) unawaited(saves.readingsChanged());
    return existing;
  }

  /// A reading from a machine (or the simulator): stored and tagged to the next person in the line.
  Future<MachineReading> addReading(String date, int tableNumber, MachineEvent e) async {
    final r = await db.addReading(date, tableNumber, e.kind, e.values, source: e.source);
    unawaited(saves.readingsChanged());
    return r;
  }

  Future<void> removeFromLine(String lineId) async {
    await db.removeFromLine(lineId);
    unawaited(saves.readingsChanged());
  }

  Future<void> discardReading(String readingId) async {
    await db.discardReading(readingId);
    unawaited(saves.readingsChanged());
  }

  /// One person's current table: asked from the server (scanners keep changing it);
  /// if the server can't be reached (or the sign-in expired), from the phone's download
  /// (marked [PersonAtTable.fromDevice]).
  /// Returns null if the ITS is not present.
  Future<PersonAtTable?> personAtTable(String date, String its) async {
    try {
      return await _call((api) => api.deskPerson(date, its));
    } on ApiException catch (e) {
      // Offline, or signed out by the server (the banner asks to sign in): use the phone's copy
      if (!e.offline && e is! AuthException) {
        if (e.message == 'ITS Not present') return null;
        rethrow;
      }
      final p = await db.findByIts(date, its);
      if (p == null) return null;
      final table = p.tableNumber == null
          ? null
          : (await db.tables(date)).where((t) => t.number == p.tableNumber).firstOrNull;
      return PersonAtTable(person: p, tableNumber: p.tableNumber, tableName: table?.name, fromDevice: true);
    }
  }
}
