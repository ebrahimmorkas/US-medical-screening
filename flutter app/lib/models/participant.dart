/// A person to be screened on a given date, identified by ITS number.
///
/// Everyone in a family shares the same [hofId] (the family's HOF ID); [isHof] marks the head.
/// The HOF ID is usually the HOF's own ITS number, but it does not have to be.
class Participant {
  final String its;
  final String name;
  final bool isHof;
  final String hofId;

  const Participant({required this.its, required this.name, required this.isHof, required this.hofId});

  factory Participant.fromJson(Map<String, dynamic> json) {
    final its = json['its'] as String;
    final hofId = json['hofId'] as String?;
    return Participant(
      its: its,
      name: (json['name'] as String?) ?? '',
      // Older servers send no isHof and hofId = null for a HOF
      isHof: (json['isHof'] as bool?) ?? hofId == null,
      hofId: hofId ?? its,
    );
  }

  factory Participant.fromRow(Map<String, Object?> row) => Participant(
        its: row['its'] as String,
        name: row['name'] as String,
        isHof: row['is_hof'] == 1,
        hofId: row['hof_id'] as String,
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

/// What is stored on this device for one date.
class LocalDateInfo {
  final String date;
  final String version;
  final int count;
  final DateTime syncedAt;

  const LocalDateInfo({required this.date, required this.version, required this.count, required this.syncedAt});
}
