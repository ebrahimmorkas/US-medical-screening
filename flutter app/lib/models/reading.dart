import 'dart:convert';

/// The kinds of machine readings. A test of the day has one of these kinds (or 'other' = no machine).
class ReadingKind {
  static const bp = 'bp'; // BP monitor: systolic / diastolic / pulse
  static const rbs = 'rbs'; // glucometer: random blood sugar in mg/dL
  static const weight = 'weight'; // weighing scale: weight in kg (1 decimal)
  static const all = [bp, rbs, weight];

  static String label(String kind) =>
      switch (kind) { bp => 'BP', rbs => 'RBS', weight => 'Weight', _ => kind.toUpperCase() };

  /// "128/84 · pulse 72", "112 mg/dL" or "72.4 kg"
  static String display(String kind, Map<String, num> values) => switch (kind) {
        bp => '${values['systolic']}/${values['diastolic']}${values['pulse'] == null ? '' : ' · pulse ${values['pulse']}'}',
        rbs => '${values['glucose']} mg/dL',
        weight => '${values['weight']?.toStringAsFixed(1)} kg',
        _ => values.toString(),
      };
}

/// How a machine test's readings reach the server (set per test by the admin).
class Connection {
  static const bluetooth = 'bluetooth'; // machine -> this phone (tagged to the line) -> server
  static const wifi = 'wifi'; // machine -> server directly; the phone has nothing to do
}

/// A test of the screening day, e.g. "Blood Pressure" (kind bp).
class TestInfo {
  final String id;
  final String name;
  final String kind; // bp / rbs / weight / other
  final String connection; // Connection.bluetooth / wifi (bluetooth for 'other' and older servers)

  const TestInfo({required this.id, required this.name, required this.kind, this.connection = Connection.bluetooth});

  factory TestInfo.fromJson(Map<String, dynamic> j) => TestInfo(
        id: (j['_id'] ?? j['id'] ?? '').toString(),
        name: (j['name'] as String?) ?? '',
        kind: (j['kind'] as String?) ?? 'other',
        connection: (j['connection'] as String?) ?? Connection.bluetooth,
      );

  bool get fromMachine => ReadingKind.all.contains(kind);

  /// The machine sends to the server over Wi-Fi, not to the reporter's phone.
  bool get viaWifi => fromMachine && connection == Connection.wifi;
}

/// One reading received from a machine at the table.
class MachineReading {
  final String id; // made on the phone; also the server's readingId
  final String date;
  final int tableNumber;
  final String kind; // ReadingKind
  final Map<String, num> values; // bp: systolic, diastolic, pulse; rbs: glucose; weight: weight (kg)
  final DateTime takenAt; // when the phone received it
  final int seq; // arrival order on this phone
  final String source; // 'simulator' or the machine's name
  final String? its; // tagged person (null = waiting for an ITS in the line)
  final bool discarded;
  final int version; // goes up whenever the tag or discarded changes (the server keeps the newest)
  final int syncedVersion; // the version the server has
  final String? syncError; // refused by the server

  const MachineReading({
    required this.id,
    required this.date,
    required this.tableNumber,
    required this.kind,
    required this.values,
    required this.takenAt,
    required this.seq,
    this.source = '',
    this.its,
    this.discarded = false,
    this.version = 1,
    this.syncedVersion = 0,
    this.syncError,
  });

  /// "128/84 · pulse 72", "112 mg/dL" or "72.4 kg"
  String get display => ReadingKind.display(kind, values);

  factory MachineReading.fromRow(Map<String, Object?> r) => MachineReading(
        id: r['id'] as String,
        date: r['screening_date'] as String,
        tableNumber: r['table_number'] as int,
        kind: r['kind'] as String,
        values: (jsonDecode(r['reading_values'] as String) as Map<String, dynamic>).map((k, v) => MapEntry(k, v as num)),
        takenAt: DateTime.fromMillisecondsSinceEpoch(r['taken_at'] as int),
        seq: r['seq'] as int,
        source: (r['source'] as String?) ?? '',
        its: r['its'] as String?,
        discarded: r['discarded'] == 1,
        version: r['version'] as int,
        syncedVersion: r['synced_version'] as int,
        syncError: r['sync_error'] as String?,
      );

  Map<String, dynamic> toServerJson(String deviceId) => {
        'readingId': id,
        'screeningDate': date,
        'tableNumber': tableNumber,
        'kind': kind,
        'values': values,
        'takenAt': takenAt.toUtc().toIso8601String(),
        'its': its,
        'discarded': discarded,
        'version': version,
        'deviceId': deviceId,
        'source': source,
      };
}

/// A person in the table's line: the reporter tapped their ITS. Readings are paired with the line in order.
class LineEntry {
  final String id;
  final String date;
  final int tableNumber;
  final String its;
  final String name;
  final DateTime tappedAt;
  final int seq; // tap order on this phone

  const LineEntry({
    required this.id,
    required this.date,
    required this.tableNumber,
    required this.its,
    required this.name,
    required this.tappedAt,
    required this.seq,
  });

  factory LineEntry.fromRow(Map<String, Object?> r) => LineEntry(
        id: r['id'] as String,
        date: r['screening_date'] as String,
        tableNumber: r['table_number'] as int,
        its: r['its'] as String,
        name: r['name'] as String,
        tappedAt: DateTime.fromMillisecondsSinceEpoch(r['tapped_at'] as int),
        seq: r['seq'] as int,
      );
}

/// THE tagging rule. For each kind separately: the n-th reading (in arrival order, discarded ones
/// left out) belongs to the n-th person in the line (in tap order). So it does not matter which came
/// first - 1000 ITS taps and then 1000 readings, or the other way round, or mixed - the result is the same.
/// Removing a person or discarding a reading shifts everything after it by one.
///
/// Returns readingId -> ITS (null = no person for it yet) for every reading.
Map<String, String?> pairReadings(List<LineEntry> line, List<MachineReading> readings) {
  final people = [...line]..sort((a, b) => a.seq.compareTo(b.seq));
  final result = <String, String?>{};
  final byKind = <String, List<MachineReading>>{};
  for (final r in readings) {
    if (r.discarded) {
      result[r.id] = null;
    } else {
      byKind.putIfAbsent(r.kind, () => []).add(r);
    }
  }
  for (final list in byKind.values) {
    list.sort((a, b) => a.seq.compareTo(b.seq));
    for (var i = 0; i < list.length; i++) {
      result[list[i].id] = i < people.length ? people[i].its : null;
    }
  }
  return result;
}
