import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/participant.dart';

/// Offline copy of participants, kept per screening date in SQLite.
/// All lookups happen here, so no API call is needed while screening.
class LocalDb {
  LocalDb._(this._db);

  final Database _db;

  static const _schemaVersion = 2;

  static Future<LocalDb> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'medical_screening.db'),
      version: _schemaVersion,
      onCreate: (db, _) => _createTables(db),
      // The local copy is only a cache of the server: on a schema change, drop it and download again.
      onUpgrade: (db, _, __) async {
        await db.execute('DROP TABLE IF EXISTS participants');
        await db.execute('DROP TABLE IF EXISTS sync_info');
        await _createTables(db);
      },
    );
    return LocalDb._(db);
  }

  static Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE participants (
        screening_date TEXT NOT NULL,
        its TEXT NOT NULL,
        name TEXT NOT NULL,
        is_hof INTEGER NOT NULL,
        hof_id TEXT NOT NULL,
        PRIMARY KEY (screening_date, its)
      )''');
    await db.execute('CREATE INDEX idx_participants_family ON participants (screening_date, hof_id)');
    await db.execute('''
      CREATE TABLE sync_info (
        screening_date TEXT PRIMARY KEY,
        version TEXT NOT NULL,
        count INTEGER NOT NULL,
        synced_at INTEGER NOT NULL
      )''');
  }

  Future<List<LocalDateInfo>> downloadedDates() async {
    final rows = await _db.query('sync_info', orderBy: 'screening_date DESC');
    return rows.map(_toInfo).toList();
  }

  Future<LocalDateInfo?> dateInfo(String date) async {
    final rows = await _db.query('sync_info', where: 'screening_date = ?', whereArgs: [date]);
    return rows.isEmpty ? null : _toInfo(rows.first);
  }

  LocalDateInfo _toInfo(Map<String, Object?> r) => LocalDateInfo(
        date: r['screening_date'] as String,
        version: r['version'] as String,
        count: r['count'] as int,
        syncedAt: DateTime.fromMillisecondsSinceEpoch(r['synced_at'] as int),
      );

  /// Replaces everything stored for [date] with [people] in one transaction.
  Future<void> replaceDate(String date, String version, List<Participant> people) async {
    await _db.transaction((txn) async {
      await txn.delete('participants', where: 'screening_date = ?', whereArgs: [date]);
      final batch = txn.batch();
      for (final person in people) {
        batch.insert('participants', {
          'screening_date': date,
          'its': person.its,
          'name': person.name,
          'is_hof': person.isHof ? 1 : 0,
          'hof_id': person.hofId,
        });
      }
      await batch.commit(noResult: true);
      await _saveInfo(txn, date, version, people.length);
    });
  }

  /// Server said nothing changed: just record that we checked.
  Future<void> markChecked(String date, String version, int count) => _saveInfo(_db, date, version, count);

  Future<void> _saveInfo(DatabaseExecutor db, String date, String version, int count) => db.insert(
        'sync_info',
        {
          'screening_date': date,
          'version': version,
          'count': count,
          'synced_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<void> deleteDate(String date) async {
    await _db.transaction((txn) async {
      await txn.delete('participants', where: 'screening_date = ?', whereArgs: [date]);
      await txn.delete('sync_info', where: 'screening_date = ?', whereArgs: [date]);
    });
  }

  /// The person with this ITS on [date], or null if not present.
  Future<Participant?> findByIts(String date, String its) async {
    final rows = await _db.query('participants', where: 'screening_date = ? AND its = ?', whereArgs: [date, its]);
    return rows.isEmpty ? null : Participant.fromRow(rows.first);
  }

  /// Everyone sharing [hofId]: the HOF (whose own ITS may differ from the HOF ID) and the members.
  Future<Family> family(String date, String hofId) async {
    final rows = await _db.query(
      'participants',
      where: 'screening_date = ? AND hof_id = ?',
      whereArgs: [date, hofId],
      orderBy: 'is_hof DESC, its',
    );
    final people = rows.map(Participant.fromRow).toList();
    final hofIndex = people.indexWhere((p) => p.isHof);
    return Family(
      hofId: hofId,
      hof: hofIndex == -1 ? null : people.removeAt(hofIndex),
      members: people,
    );
  }
}
