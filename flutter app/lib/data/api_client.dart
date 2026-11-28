import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/participant.dart';

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}

class SyncResult {
  final String version;
  final bool upToDate;
  final int count;
  final List<Participant> participants;

  const SyncResult({required this.version, required this.upToDate, required this.count, required this.participants});
}

/// Talks to the Medical Screening backend.
class ApiClient {
  ApiClient(this.baseUrl);

  /// e.g. http://192.168.1.10:5002 (no trailing /api)
  final String baseUrl;

  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> _get(String path, [Map<String, String>? query]) async {
    final uri = Uri.parse('$baseUrl/api$path').replace(queryParameters: query);
    final http.Response res;
    try {
      res = await http.get(uri).timeout(_timeout);
    } catch (e) {
      throw ApiException('Cannot reach the server at $baseUrl. Check the server address and your connection.');
    }
    final body = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw ApiException(body['error']?.toString() ?? 'Server error (${res.statusCode})');
    return body;
  }

  Future<List<ScreeningDate>> dates() async {
    final body = await _get('/dates');
    return (body['dates'] as List).map((d) => ScreeningDate.fromJson(d as Map<String, dynamic>)).toList();
  }

  /// Sends the version we already have; the server returns no data if it hasn't changed.
  Future<SyncResult> syncParticipants(String date, {String? version}) async {
    final body = await _get('/participants/sync', {'date': date, if (version != null) 'version': version});
    final upToDate = body['upToDate'] == true;
    return SyncResult(
      version: body['version'] as String,
      upToDate: upToDate,
      count: (body['count'] as num).toInt(),
      participants: upToDate
          ? const []
          : (body['participants'] as List).map((p) => Participant.fromJson(p as Map<String, dynamic>)).toList(),
    );
  }
}
