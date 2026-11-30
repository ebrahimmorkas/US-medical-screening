import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/participant.dart';
import '../models/reading.dart';

class ApiException implements Exception {
  final String message;
  final bool offline; // the server could not be reached at all (no internet, wrong address, server down)
  ApiException(this.message, {this.offline = false});
  @override
  String toString() => message;
}

/// The server needs a (new) sign-in: no token, expired, signed out by the admin, or password changed.
/// Retrying will not help until the user signs in again.
class AuthException extends ApiException {
  AuthException(super.message);
}

/// The signed-in account. The username is also the role: admin, scanner or reporter.
class AuthUser {
  final String username;
  final String role;
  const AuthUser(this.username, this.role);

  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(j['username'] as String, j['role'] as String);
}

class LoginResult {
  final String token;
  final AuthUser user;
  const LoginResult(this.token, this.user);
}

class SyncResult {
  final String version;
  final bool upToDate;
  final int count;
  final String? tableMode;
  final List<TableInfo> tables;
  final List<Participant> participants;

  const SyncResult({
    required this.version,
    required this.upToDate,
    required this.count,
    this.tableMode,
    this.tables = const [],
    this.participants = const [],
  });
}

/// The server's answer for each queued save.
class ScanResult {
  final String clientId;
  final String status; // saved / duplicate / rejected
  final String? message;
  const ScanResult(this.clientId, this.status, this.message);
}

class ScanBatchResult {
  final List<ScanResult> results;
  final Map<String, List<TableInfo>> tables; // latest counts per screening date
  const ScanBatchResult(this.results, this.tables);
}

/// Talks to the Medical Screening backend.
class ApiClient {
  ApiClient(this.baseUrl, {this.token});

  /// e.g. http://192.168.1.10:5002 (no trailing /api)
  final String baseUrl;

  /// Sign-in token, sent in the `Authorization: Bearer` header (null = not signed in).
  final String? token;

  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> _send(String method, String path, Map<String, String> query, [Object? body]) async {
    final uri = Uri.parse('$baseUrl/api$path').replace(queryParameters: query);
    final headers = {
      if (token != null) 'Authorization': 'Bearer $token',
      if (method != 'GET') 'Content-Type': 'application/json',
    };
    final http.Response res;
    try {
      res = await (method == 'GET'
              ? http.get(uri, headers: headers)
              : http.post(uri, headers: headers, body: jsonEncode(body ?? const {})))
          .timeout(_timeout);
    } catch (e) {
      throw ApiException('Cannot reach the server at $baseUrl. Check the server address and your connection.',
          offline: true);
    }
    final Map<String, dynamic> json;
    try {
      json = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException('Unexpected reply from the server (${res.statusCode})');
    }
    final error = json['error']?.toString() ?? 'Server error (${res.statusCode})';
    // Only AUTH_REQUIRED means "sign in again"; a wrong password at login is a normal error
    if (res.statusCode == 401 && json['code'] == 'AUTH_REQUIRED') throw AuthException(error);
    if (res.statusCode >= 400) throw ApiException(error);
    return json;
  }

  /// Signs in. [deviceName] is shown to the admin on the Accounts page.
  Future<LoginResult> login(String username, String password, {String deviceName = ''}) async {
    final body = await _send('POST', '/auth/login', {},
        {'username': username, 'password': password, 'client': 'app', 'deviceName': deviceName});
    return LoginResult(body['token'] as String, AuthUser.fromJson(body['user'] as Map<String, dynamic>));
  }

  /// Checks the token; throws [AuthException] if it is no longer valid.
  Future<AuthUser> me() async => AuthUser.fromJson((await _send('GET', '/auth/me', {}))['user'] as Map<String, dynamic>);

  /// Ends this device's session on the server.
  Future<void> logout() => _send('POST', '/auth/logout', {});

  static List<TableInfo> _tables(Object? list) =>
      ((list as List?) ?? const []).map((t) => TableInfo.fromJson(t as Map<String, dynamic>)).toList();

  Future<List<ScreeningDate>> dates() async {
    final body = await _send('GET', '/dates', {});
    return (body['dates'] as List).map((d) => ScreeningDate.fromJson(d as Map<String, dynamic>)).toList();
  }

  /// Sends the version we already have; the server returns no data if it hasn't changed.
  Future<SyncResult> syncParticipants(String date, {String? version}) async {
    final body = await _send('GET', '/participants/sync', {'date': date, if (version != null) 'version': version});
    if (body['upToDate'] == true) {
      return SyncResult(version: body['version'] as String, upToDate: true, count: (body['count'] as num).toInt());
    }
    return SyncResult(
      version: body['version'] as String,
      upToDate: false,
      count: (body['count'] as num).toInt(),
      tableMode: body['tableMode'] as String?,
      tables: _tables(body['tables']),
      participants:
          (body['participants'] as List).map((p) => Participant.fromJson(p as Map<String, dynamic>)).toList(),
    );
  }

  /// Current tables with their people counts.
  Future<List<TableInfo>> tables(String date) async => _tables((await _send('GET', '/tables', {'date': date}))['tables']);

  /// Sends queued saves (oldest first). Each one is stored once on the server, even if sent again.
  Future<ScanBatchResult> saveScans(List<PendingSave> saves, String deviceId) async {
    final body = await _send('POST', '/scans', {}, {'scans': saves.map((s) => s.toServerJson(deviceId)).toList()});
    final results = (body['results'] as List)
        .map((r) => r as Map<String, dynamic>)
        .map((r) => ScanResult(r['clientId']?.toString() ?? '', r['status'] as String, r['message'] as String?))
        .toList();
    final tables = ((body['tables'] as Map?) ?? const {}).map((d, list) => MapEntry(d as String, _tables(list)));
    return ScanBatchResult(results, tables);
  }

  // ---------- reporter's table (reporter accounts only)

  /// My table today, its pending count and people, and every table (to choose one).
  Future<Desk> desk(String date) async => Desk.fromJson(await _send('GET', '/desk', {'date': date}));

  /// Sit at a free table. Throws [ApiException] if another reporter took it first.
  Future<Desk> claimTable(String date, int number) async =>
      Desk.fromJson(await _send('POST', '/desk/claim', {'date': date}, {'number': number}));

  /// Leave the table I chose.
  Future<Desk> releaseTable(String date) async => Desk.fromJson(await _send('POST', '/desk/release', {'date': date}, {}));

  /// The latest table of one person. Throws [ApiException] "ITS Not present" if unknown.
  Future<PersonAtTable> deskPerson(String date, String its) async =>
      PersonAtTable.fromJson(await _send('GET', '/desk/person', {'date': date, 'its': its}));

  // ---------- machine readings

  /// Sends readings (their latest version). Returns readingId -> (status, message);
  /// status is saved / stale (the server has this version or newer) / rejected.
  Future<Map<String, (String, String?)>> saveReadings(List<MachineReading> readings, String deviceId) async {
    final body =
        await _send('POST', '/readings', {}, {'readings': readings.map((r) => r.toServerJson(deviceId)).toList()});
    return {
      for (final r in (body['results'] as List).cast<Map<String, dynamic>>())
        r['readingId']?.toString() ?? '': (r['status'] as String, r['message'] as String?),
    };
  }
}
