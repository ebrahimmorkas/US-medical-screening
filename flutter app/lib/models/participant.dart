import 'reading.dart';

/// A person to be screened on a given date, identified by ITS number.
///
/// Everyone in a family shares the same [hofId] (the family's HOF ID); [isHof] marks the head.
/// The HOF ID is usually the HOF's own ITS number, but it does not have to be.
class Participant {
  final String its;
  final String name;
  final bool isHof;
  final String hofId;

  /// Screening table this person was sent to, or null if not assigned yet.
  final int? tableNumber;

  /// Already saved as present by a scanner (on this device or, after a download, any device).
  final bool checkedIn;

  const Participant({
    required this.its,
    required this.name,
    required this.isHof,
    required this.hofId,
    this.tableNumber,
    this.checkedIn = false,
  });

  factory Participant.fromJson(Map<String, dynamic> json) {
    final its = json['its'] as String;
    final hofId = json['hofId'] as String?;
    return Participant(
      its: its,
      name: (json['name'] as String?) ?? '',
      // Older servers send no isHof and hofId = null for a HOF
      isHof: (json['isHof'] as bool?) ?? hofId == null,
      hofId: hofId ?? its,
      tableNumber: (json['table'] as num?)?.toInt(),
      checkedIn: (json['checkedIn'] as bool?) ?? false,
    );
  }

  factory Participant.fromRow(Map<String, Object?> row) => Participant(
        its: row['its'] as String,
        name: row['name'] as String,
        isHof: row['is_hof'] == 1,
        hofId: row['hof_id'] as String,
        tableNumber: row['table_number'] as int?,
        checkedIn: row['checked_in'] == 1,
      );
}

/// A family: its head (if present in the data) and everyone sharing the HOF ID.
class Family {
  final String hofId;
  final Participant? hof;
  final List<Participant> members; // excluding the HOF

  const Family({required this.hofId, required this.hof, required this.members});

  List<Participant> get everyone => [if (hof != null) hof!, ...members];
}

/// A screening date as listed by the server (GET /api/dates).
class ScreeningDate {
  final String date; // YYYY-MM-DD
  final int people;
  final int hofs;

  const ScreeningDate({required this.date, required this.people, required this.hofs});

  factory ScreeningDate.fromJson(Map<String, dynamic> json) => ScreeningDate(
        date: json['date'] as String,
        people: (json['people'] as num?)?.toInt() ?? 0,
        hofs: (json['hofs'] as num?)?.toInt() ?? 0,
      );
}

/// A screening table and how many people are assigned to it.
class TableInfo {
  final int number;
  final String name;
  final int people;

  const TableInfo({required this.number, required this.name, required this.people});

  factory TableInfo.fromJson(Map<String, dynamic> json) => TableInfo(
        number: (json['number'] as num).toInt(),
        name: (json['name'] as String?)?.trim().isNotEmpty == true ? json['name'] as String : 'Table ${json['number']}',
        people: (json['people'] as num?)?.toInt() ?? 0,
      );

  TableInfo withPeople(int people) => TableInfo(number: number, name: name, people: people);

  factory TableInfo.fromRow(Map<String, Object?> row) => TableInfo(
        number: row['number'] as int,
        name: row['name'] as String,
        people: row['people'] as int,
      );
}

/// Table modes set by the admin for a screening date.
class TableMode {
  static const assigned = 'assigned';
  static const notAssigned = 'not_assigned';
}

/// What is stored on this device for one date.
class LocalDateInfo {
  final String date;
  final String version;
  final int count;
  final DateTime syncedAt;
  final String? tableMode; // TableMode.assigned / notAssigned / null (not set yet)

  const LocalDateInfo({
    required this.date,
    required this.version,
    required this.count,
    required this.syncedAt,
    this.tableMode,
  });

  bool get assignsTables => tableMode == TableMode.assigned;
}

/// One press of Save: these people are present (and sent to [tableNumber], if tables are assigned).
/// Kept on the device until the server confirms it, so nothing is lost while offline.
class PendingSave {
  final String id; // also the server's clientId, so a save sent twice is stored once
  final String date;
  final String scannedIts;
  final List<String> itsNumbers;
  final int? tableNumber;
  final Map<String, int?> previousTables; // each person's table before this save (to adjust counts)
  final DateTime scannedAt;
  final bool failed; // the server refused it (will not be retried automatically)
  final int attempts;
  final String? lastError;

  const PendingSave({
    required this.id,
    required this.date,
    required this.scannedIts,
    required this.itsNumbers,
    required this.tableNumber,
    required this.previousTables,
    required this.scannedAt,
    this.failed = false,
    this.attempts = 0,
    this.lastError,
  });

  /// What the server receives (POST /api/scans).
  Map<String, dynamic> toServerJson(String deviceId) => {
        'clientId': id,
        'screeningDate': date,
        'deviceId': deviceId,
        'scannedIts': scannedIts,
        'itsNumbers': itsNumbers,
        'tableNumber': tableNumber,
        'scannedAt': scannedAt.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toPayload() => {
        'scannedIts': scannedIts,
        'itsNumbers': itsNumbers,
        'tableNumber': tableNumber,
        'previousTables': previousTables,
        'scannedAt': scannedAt.millisecondsSinceEpoch,
      };

  factory PendingSave.fromRow(Map<String, Object?> row, Map<String, dynamic> payload) => PendingSave(
        id: row['id'] as String,
        date: row['screening_date'] as String,
        scannedIts: payload['scannedIts'] as String? ?? '',
        itsNumbers: (payload['itsNumbers'] as List).cast<String>(),
        tableNumber: (payload['tableNumber'] as num?)?.toInt(),
        previousTables: (payload['previousTables'] as Map? ?? const {})
            .map((k, v) => MapEntry(k as String, (v as num?)?.toInt())),
        scannedAt: DateTime.fromMillisecondsSinceEpoch((payload['scannedAt'] as num).toInt()),
        failed: row['status'] == 'failed',
        attempts: row['attempts'] as int,
        lastError: row['last_error'] as String?,
      );
}

/// A reporter's table and its people (GET /api/desk).
class Desk {
  /// The reporter's table today, or null if they have none yet (choose one from [tables]).
  final DeskTable? table;

  /// How many people are assigned to [table].
  final int pending;

  /// People assigned to [table], most recently assigned first.
  final List<DeskPerson> people;

  /// Every table of the day, with who sits there.
  final List<DeskTable> tables;

  /// The day's tests. Those with a machine kind (BP, RBS, weight) get their readings at the table.
  final List<TestInfo> tests;

  const Desk({this.table, this.pending = 0, this.people = const [], this.tables = const [], this.tests = const []});

  /// Machine kinds the day's tests read through this phone (Bluetooth, e.g. [bp, rbs]); a person is done when they
  /// have all of them. Wi-Fi machines send straight to the server and are not tagged here.
  List<String> get machineKinds => [for (final t in tests) if (t.fromMachine && !t.viaWifi) t.kind];

  /// Machine kinds that come over Wi-Fi today (straight to the server).
  List<String> get wifiKinds => [for (final t in tests) if (t.viaWifi) t.kind];

  /// The admin set at least one BP / RBS / weight test for today (Bluetooth or Wi-Fi).
  bool get hasMachineTests => tests.any((t) => t.fromMachine);

  factory Desk.fromJson(Map<String, dynamic> j) {
    final mine = j['table'] as Map<String, dynamic>?;
    return Desk(
      table: mine == null ? null : DeskTable.fromJson(mine),
      pending: (j['pending'] as num?)?.toInt() ?? 0,
      people: ((j['people'] as List?) ?? const [])
          .map((p) => DeskPerson.fromJson(p as Map<String, dynamic>))
          .toList(),
      tables: ((j['tables'] as List?) ?? const [])
          .map((t) => DeskTable.fromJson(t as Map<String, dynamic>))
          .toList(),
      tests: ((j['tests'] as List?) ?? const [])
          .map((t) => TestInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
    );
  }

  /// The admin gave this table (the reporter can't leave it); otherwise the reporter chose it.
  bool get givenByAdmin => table?.assignedBy != 'self';
}

class DeskTable {
  final int number;
  final String name;
  final int people;
  final String? reporterName; // who sits here (null = free)
  final bool mine;
  final String? assignedBy; // for my table: 'admin' or 'self'

  const DeskTable({
    required this.number,
    required this.name,
    this.people = 0,
    this.reporterName,
    this.mine = false,
    this.assignedBy,
  });

  factory DeskTable.fromJson(Map<String, dynamic> j) {
    final r = j['reporter'] as Map<String, dynamic>?;
    final name = (j['name'] as String?)?.trim();
    return DeskTable(
      number: (j['number'] as num).toInt(),
      name: name == null || name.isEmpty ? 'Table ${j['number']}' : name,
      people: (j['people'] as num?)?.toInt() ?? 0,
      reporterName: r == null ? null : ((r['name'] as String?)?.isNotEmpty == true ? r['name'] : r['username']) as String?,
      mine: j['mine'] as bool? ?? false,
      assignedBy: j['assignedBy'] as String?,
    );
  }

  bool get free => reporterName == null;
}

class DeskPerson {
  final String its;
  final String name;
  final bool isHof;

  /// The server has a reading of every machine test for them.
  final bool done;

  /// Kinds of readings the server has for them (bp, rbs, weight).
  final Set<String> readings;

  const DeskPerson({
    required this.its,
    required this.name,
    required this.isHof,
    this.done = false,
    this.readings = const {},
  });

  factory DeskPerson.fromJson(Map<String, dynamic> j) => DeskPerson(
        its: j['its'] as String,
        name: (j['name'] as String?) ?? '',
        isHof: j['isHof'] as bool? ?? false,
        done: j['done'] as bool? ?? false,
        readings: {...((j['readings'] as List?) ?? const []).cast<String>()},
      );
}

/// One person looked up by a reporter, with their current table.
class PersonAtTable {
  final Participant person;
  final int? tableNumber;
  final String? tableName;

  /// True if this came from the phone's downloaded copy (the server could not be reached),
  /// so the table may be out of date.
  final bool fromDevice;

  const PersonAtTable({required this.person, this.tableNumber, this.tableName, this.fromDevice = false});

  factory PersonAtTable.fromJson(Map<String, dynamic> j) {
    final t = j['table'] as Map<String, dynamic>?;
    final tableNumber = (t?['number'] as num?)?.toInt();
    return PersonAtTable(
      person: Participant(
        its: j['its'] as String,
        name: (j['name'] as String?) ?? '',
        isHof: j['isHof'] as bool? ?? false,
        hofId: (j['hofId'] as String?) ?? j['its'] as String,
        tableNumber: tableNumber,
        checkedIn: j['checkedIn'] as bool? ?? false,
      ),
      tableNumber: tableNumber,
      tableName: t?['name'] as String?,
    );
  }
}
