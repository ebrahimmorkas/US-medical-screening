import 'package:shared_preferences/shared_preferences.dart';

import '../models/participant.dart';
import 'api_client.dart';
import 'local_db.dart';

/// Single entry point for the UI: server settings, downloading, and offline search.
class Repository {
  Repository._(this.db, this._prefs);

  final LocalDb db;
  final SharedPreferences _prefs;

  // Android emulator reaches the PC's localhost via 10.0.2.2.
  // On a real phone use the PC's Wi-Fi IP (or the deployed server URL).
  static const defaultServerUrl = 'http://10.0.2.2:5002';
  static const _serverKey = 'server_url';

  static Future<Repository> create() async =>
      Repository._(await LocalDb.open(), await SharedPreferences.getInstance());

  String get serverUrl => _prefs.getString(_serverKey) ?? defaultServerUrl;

  Future<void> setServerUrl(String url) =>
      _prefs.setString(_serverKey, url.trim().replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/api$'), ''));

  ApiClient get _api => ApiClient(serverUrl);

  Future<List<ScreeningDate>> serverDates() => _api.dates();

  /// Downloads the participants of [date] (only if they changed since the last download).
  /// Returns true if new data was stored.
  Future<bool> download(String date) async {
    final local = await db.dateInfo(date);
    final result = await _api.syncParticipants(date, version: local?.version);
    if (result.upToDate) {
      await db.markChecked(date, result.version, result.count);
      return false;
    }
    await db.replaceDate(date, result.version, result.participants);
    return true;
  }
}
