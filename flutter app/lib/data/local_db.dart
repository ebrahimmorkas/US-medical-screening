import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/participant.dart';
import '../models/reading.dart';

/// Offline copy of a screening date: people (with their table), the tables, and the table mode.
/// All lookups happen here, so no API call is needed while screening.
///
/// Also holds the outbox: saves made by the scanner that the server has not confirmed yet.
/// The outbox is never dropped with the cache - it is the only copy of that data.
class LocalDb {
  LocalDb._(this._db);

  final Database _db;

  static const _schemaVersion = 5;

  static Future<LocalDb> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'medical_screening.db'),
      version: _schemaVersion,
      // Every tap and every machine reading is its own small transaction. In the default journal mode each
      // one creates, syncs and deletes a journal file (~300 ms on some disks); WAL makes them a few ms.
      // NORMAL sync in WAL still keeps every commit if the app crashes.
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.rawQuery('PRAGMA synchronous = NORMAL');
        } catch (_) {
          // Not supported here (e.g. the web build): the default mode is slower but works.
        }
      },
      onCreate: (db, _) async {
        await _createCache(db);
        await _createOutbox(db);
        await _createTableWork(db);
      },
      // The downloaded data is only a cache of the server: on a schema change, drop it and download again.
      // The outbox is kept (it is created only if missing).
      onUpgrade: (db, _, __) async {
        for (final t in _cacheTables) {
          await db.execute('DROP TABLE IF EXISTS $t');
        }
        await _createCache(db);
        await _createOutbox(db);
        await _createTableWork(db);
      },
    );
    return LocalDb._(db);
  }

  static const _cacheTables = ['participants', 'screening_tables', 'sync_info'];

  static Future<void> _createOutbox(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS outbox (
        id TEXT PRIMARY KEY,
        screening_date TEXT NOT NULL,
        payload TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT
      )''');
  }

  /// The reporter's line and the machine readings. Like the outbox, never dropped: it is the only copy
  /// until the server has it.
  static Future<void> _createTableWork(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS line (
        id TEXT PRIMARY KEY,
        screening_date TEXT NOT NULL,
        table_number INTEGER NOT NULL,
        its TEXT NOT NULL,
        name TEXT NOT NULL,
        tapped_at INTEGER NOT NULL,
        seq INTEGER NOT NULL
      )''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_line ON line (screening_date, table_number, seq)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS readings (
        id TEXT PRIMARY KEY,
        screening_date TEXT NOT NULL,
        table_number INTEGER NOT NULL,
        kind TEXT NOT NULL,
        reading_values TEXT NOT NULL,
        taken_at INTEGER NOT NULL,
        seq INTEGER NOT NULL,
        source TEXT NOT NULL DEFAULT '',
        its TEXT,
        discarded INTEGER NOT NULL DEFAULT 0,
        version INTEGER NOT NULL DEFAULT 1,
        synced_version INTEGER NOT NULL DEFAULT 0,
        sync_error TEXT
      )''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_readings ON readings (screening_date, table_number, kind, seq)');
  }

  static Future<void> _createCache(Database db) async {
    await db.execute('''
      CREATE TABLE participants (
        screening_date TEXT NOT NULL,
        its TEXT NOT NULL,
        name TEXT NOT NULL,
        is_hof INTEGER NOT NULL,
        hof_id TEXT NOT NULL,
        table_number INTEGER,
        checked_in INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (screening_date, its)
      )''');
    await db.execute('CREATE INDEX idx_participants_family ON participants (screening_date, hof_id)');
    await db.execute('''
      CREATE TABLE screening_tables (
        screening_date TEXT NOT NULL,
        number INTEGER NOT NULL,
        name TEXT NOT NULL,
        people INTEGER NOT NULL,
        PRIMARY KEY (screening_date, number)
      )''');
    await db.execute('''
      CREATE TABLE sync_info (
        screening_date TEXT PRIMARY KEY,
        version TEXT NOT NULL,
        count INTEGER NOT NULL,
        synced_at INTEGER NOT NULL,
        table_mode TEXT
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
        tableMode: r['table_mode'] as String?,
      );

  /// Replaces everything stored for [date] in one transaction.
  /// Saves still waiting in the outbox are applied again on top, so they don't disappear from the screen.
  Future<void> replaceDate(
    String date,
    String version,
    List<Participant> people, {
    String? tableMode,
    List<TableInfo> tables = const [],
  }) async {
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
          'table_number': person.tableNumber,
          'checked_in': person.checkedIn ? 1 : 0,
        });
      }
      await batch.commit(noResult: true);
      for (final save in await _saves(txn, date: date, status: 'pending')) {
        await _applySave(txn, save);
      }
      await _replaceTables(txn, date, tables);
      await txn.insert(
        'sync_info',
        {
          'screening_date': date,
          'version': version,
          'count': people.length,
          'synced_at': DateTime.now().millisecondsSinceEpoch,
          'table_mode': tableMode,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// Server said nothing changed: just record that we checked.
  Future<void> markChecked(String date) => _db.update(
        'sync_info',
        {'synced_at': DateTime.now().millisecondsSinceEpoch},
        where: 'screening_date = ?',
        whereArgs: [date],
      );

  Future<void> deleteDate(String date) async {
    await _db.transaction((txn) async {
      for (final t in _cacheTables) {
        await txn.delete(t, where: 'screening_date = ?', whereArgs: [date]);
      }
    });
  }

  /// Removes every downloaded date except [date] (only today's data is kept on the device).
  /// Unsent saves of older dates stay in the outbox until the server has them.
  Future<void> deleteAllExcept(String date) async {
    await _db.transaction((txn) async {
      for (final t in _cacheTables) {
        await txn.delete(t, where: 'screening_date != ?', whereArgs: [date]);
      }
    });
  }

  // ---------- people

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

  // ---------- tables

  /// The tables of [date] with their people counts: the last counts from the server,
  /// plus the saves on this device that the server doesn't have yet.
  Future<List<TableInfo>> tables(String date) async {
    final rows = await _db.query('screening_tables', where: 'screening_date = ?', whereArgs: [date], orderBy: 'number');
    final delta = <int, int>{};
    for (final save in await _saves(_db, date: date, status: 'pending')) {
      final to = save.tableNumber;
      if (to == null) continue;
      for (final its in save.itsNumbers) {
        final from = save.previousTables[its];
        if (from == to) continue;
        delta[to] = (delta[to] ?? 0) + 1;
        if (from != null) delta[from] = (delta[from] ?? 0) - 1;
      }
    }
    return rows.map((r) {
      final t = TableInfo.fromRow(r);
      final people = t.people + (delta[t.number] ?? 0);
      return t.withPeople(people < 0 ? 0 : people);
    }).toList();
  }

  /// Stores the latest table list and counts from the server.
  Future<void> replaceTables(String date, List<TableInfo> tables) =>
      _db.transaction((txn) => _replaceTables(txn, date, tables));

  Future<void> _replaceTables(DatabaseExecutor db, String date, List<TableInfo> tables) async {
    await db.delete('screening_tables', where: 'screening_date = ?', whereArgs: [date]);
    for (final t in tables) {
      await db.insert('screening_tables', {
        'screening_date': date,
        'number': t.number,
        'name': t.name,
        'people': t.people,
      });
    }
  }

  // ---------- outbox (saves waiting for the server)

  /// Records a save: marks the people as present (and at their table) on the device at once,
  /// and queues it for the server - both in one transaction.
  Future<void> addSave(PendingSave save) => _db.transaction((txn) async {
        await txn.insert('outbox', {
          'id': save.id,
          'screening_date': save.date,
          'payload': jsonEncode(save.toPayload()),
          'created_at': DateTime.now().microsecondsSinceEpoch,
        });
        await _applySave(txn, save);
      });

  Future<void> _applySave(DatabaseExecutor db, PendingSave save) async {
    if (save.itsNumbers.isEmpty) return;
    await db.update(
      'participants',
      {'checked_in': 1, if (save.tableNumber != null) 'table_number': save.tableNumber},
      where: 'screening_date = ? AND its IN (${List.filled(save.itsNumbers.length, '?').join(',')})',
      whereArgs: [save.date, ...save.itsNumbers],
    );
  }

  /// Oldest first. [status]: 'pending', 'failed' or null for both.
  Future<List<PendingSave>> saves({String? status, int? limit}) => _saves(_db, status: status, limit: limit);

  Future<List<PendingSave>> _saves(DatabaseExecutor db, {String? date, String? status, int? limit}) async {
    final where = [if (date != null) 'screening_date = ?', if (status != null) 'status = ?'];
    final rows = await db.query(
      'outbox',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: [if (date != null) date, if (status != null) status],
      orderBy: 'created_at',
      limit: limit,
    );
    return rows
        .map((r) => PendingSave.fromRow(r, jsonDecode(r['payload'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<({int pending, int failed})> outboxCounts() async {
    final rows = await _db.rawQuery('SELECT status, COUNT(*) AS n FROM outbox GROUP BY status');
    int count(String s) => rows.where((r) => r['status'] == s).fold(0, (a, r) => a + (r['n'] as int));
    return (pending: count('pending'), failed: count('failed'));
  }

  /// The server has these saves: they leave the outbox.
  Future<void> removeSaves(List<String> ids) async {
    if (ids.isEmpty) return;
    await _db.delete('outbox', where: 'id IN (${List.filled(ids.length, '?').join(',')})', whereArgs: ids);
  }

  /// Sending failed (e.g. no internet): they stay pending; remember why.
  Future<void> markAttempt(List<String> ids, String error) async {
    if (ids.isEmpty) return;
    await _db.rawUpdate(
      'UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE id IN (${List.filled(ids.length, '?').join(',')})',
      [error, ...ids],
    );
  }

  /// The server refused this save; it stays on the device but is not retried automatically.
  Future<void> markFailed(String id, String error) =>
      _db.update('outbox', {'status': 'failed', 'last_error': error}, where: 'id = ?', whereArgs: [id]);

  /// Puts a refused save back in the queue.
  Future<void> retryFailed(String id) => _db.update('outbox', {'status': 'pending'}, where: 'id = ?', whereArgs: [id]);

  /// Throws a refused save away (the people stay marked on this device until the next download).
  Future<void> discardSave(String id) => _db.delete('outbox', where: 'id = ?', whereArgs: [id]);

  // ---------- the reporter's line and the machine readings

  static final _random = Random.secure();

  /// A random 128-bit id (hex). Reading ids must be unique across all phones (the server keys on them).
  static String newLocalId() => List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  Future<int> _nextSeq(DatabaseExecutor db, String table) async {
    final r = await db.rawQuery('SELECT MAX(seq) AS m FROM $table');
    return ((r.first['m'] as int?) ?? 0) + 1;
  }

  static const _tableWhere = 'screening_date = ? AND table_number = ?';

  /// How many people are in the line.
  Future<int> _lineLength(DatabaseExecutor db, String date, int tableNumber) async =>
      ((await db.rawQuery('SELECT COUNT(*) AS n FROM line WHERE $_tableWhere', [date, tableNumber])).first['n']
          as int);

  /// The [index]-th (0-based) reading of [kind] that is not discarded, or null.
  Future<MachineReading?> _readingAt(DatabaseExecutor db, String date, int tableNumber, String kind, int index) async {
    final rows = await db.query('readings',
        where: '$_tableWhere AND kind = ? AND discarded = 0',
        whereArgs: [date, tableNumber, kind],
        orderBy: 'seq',
        limit: 1,
        offset: index);
    return rows.isEmpty ? null : MachineReading.fromRow(rows.first);
  }

  /// The line of a table, in tap order.
  Future<List<LineEntry>> line(String date, int tableNumber) => _line(_db, date, tableNumber);

  Future<List<LineEntry>> _line(DatabaseExecutor db, String date, int tableNumber) async {
    final rows = await db.query('line',
        where: 'screening_date = ? AND table_number = ?', whereArgs: [date, tableNumber], orderBy: 'seq');
    return rows.map(LineEntry.fromRow).toList();
  }

  /// The person's entry in the line and their place in it (1 = first), or null if they are not in it.
  Future<(LineEntry, int)?> linePlace(String date, int tableNumber, String its) async {
    final rows = await _db.query('line', where: '$_tableWhere AND its = ?', whereArgs: [date, tableNumber, its]);
    if (rows.isEmpty) return null;
    final e = LineEntry.fromRow(rows.first);
    final before = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM line WHERE $_tableWhere AND seq < ?', [date, tableNumber, e.seq]);
    return (e, (before.first['n'] as int) + 1);
  }

  /// Readings of a table (discarded ones included), in arrival order.
  Future<List<MachineReading>> readings(String date, int tableNumber) => _readings(_db, date, tableNumber);

  Future<List<MachineReading>> _readings(DatabaseExecutor db, String date, int tableNumber) async {
    final rows = await db.query('readings',
        where: 'screening_date = ? AND table_number = ?', whereArgs: [date, tableNumber], orderBy: 'seq');
    return rows.map(MachineReading.fromRow).toList();
  }

  /// Adds a person to the end of the line. Returns null if added, or the person already in the line.
  Future<LineEntry?> tapIts(String date, int tableNumber, String its, String name) =>
      _db.transaction((txn) async {
        final existing = await txn.query('line', where: '$_tableWhere AND its = ?', whereArgs: [date, tableNumber, its]);
        if (existing.isNotEmpty) return LineEntry.fromRow(existing.first);
        // The new person is number [position] in the line: for each kind, the reading with the same
        // number (if it already arrived) is theirs - the same result as pairReadings, without re-reading everything.
        final position = await _lineLength(txn, date, tableNumber);
        await txn.insert('line', {
          'id': newLocalId(),
          'screening_date': date,
          'table_number': tableNumber,
          'its': its,
          'name': name,
          'tapped_at': DateTime.now().millisecondsSinceEpoch,
          'seq': await _nextSeq(txn, 'line'),
        });
        for (final kind in ReadingKind.all) {
          final r = await _readingAt(txn, date, tableNumber, kind, position);
          if (r != null && r.its != its) {
            await txn.rawUpdate('UPDATE readings SET its = ?, version = version + 1 WHERE id = ?', [its, r.id]);
          }
        }
        return null;
      });

  /// Stores a reading from a machine and tags it (to the next person in the line still waiting for this kind).
  Future<MachineReading> addReading(
    String date,
    int tableNumber,
    String kind,
    Map<String, num> values, {
    String source = '',
  }) =>
      _db.transaction((txn) async {
        final id = newLocalId();
        // The new reading is number [position] of its kind: it belongs to person number [position] in the line
        final position = ((await txn.rawQuery(
                'SELECT COUNT(*) AS n FROM readings WHERE $_tableWhere AND kind = ? AND discarded = 0',
                [date, tableNumber, kind]))
            .first['n'] as int);
        final person = await txn.query('line',
            columns: ['its'], where: _tableWhere, whereArgs: [date, tableNumber], orderBy: 'seq', limit: 1, offset: position);
        await txn.insert('readings', {
          'id': id,
          'screening_date': date,
          'table_number': tableNumber,
          'kind': kind,
          'reading_values': jsonEncode(values),
          'taken_at': DateTime.now().millisecondsSinceEpoch,
          'seq': await _nextSeq(txn, 'readings'),
          'source': source,
          'its': person.isEmpty ? null : person.first['its'],
        });
        final row = await txn.query('readings', where: 'id = ?', whereArgs: [id]);
        return MachineReading.fromRow(row.first);
      });

  /// Takes a person out of the line (e.g. they left). Readings after them move up by one person.
  Future<void> removeFromLine(String lineId) => _db.transaction((txn) async {
        final row = await txn.query('line', where: 'id = ?', whereArgs: [lineId]);
        if (row.isEmpty) return;
        final e = LineEntry.fromRow(row.first);
        await txn.delete('line', where: 'id = ?', whereArgs: [lineId]);
        await _repair(txn, e.date, e.tableNumber);
      });

  /// Throws a reading away (e.g. a BP that was retaken). Later readings of that kind move back by one person.
  Future<void> discardReading(String readingId) => _db.transaction((txn) async {
        final row = await txn.query('readings', where: 'id = ?', whereArgs: [readingId]);
        if (row.isEmpty) return;
        final r = MachineReading.fromRow(row.first);
        if (r.discarded) return;
        await txn.rawUpdate(
            'UPDATE readings SET discarded = 1, its = NULL, version = version + 1 WHERE id = ?', [readingId]);
        await _repair(txn, r.date, r.tableNumber);
      });

  /// Re-applies the tagging rule ([pairReadings]) to a table; a reading whose person changed gets a new
  /// version, so the server is told.
  Future<void> _repair(DatabaseExecutor db, String date, int tableNumber) async {
    final readings = await _readings(db, date, tableNumber);
    final tags = pairReadings(await _line(db, date, tableNumber), readings);
    final batch = db.batch();
    var changed = false;
    for (final r in readings) {
      if (r.discarded) continue;
      final its = tags[r.id];
      if (its != r.its) {
        // Always a new version, even if the previous one is still being sent: the server keeps the newest
        batch.rawUpdate('UPDATE readings SET its = ?, version = version + 1 WHERE id = ?', [its, r.id]);
        changed = true;
      }
    }
    if (changed) await batch.commit(noResult: true);
  }

  /// Readings the server doesn't have in their latest version (oldest first).
  Future<List<MachineReading>> unsyncedReadings({int limit = 50}) async {
    final rows = await _db.query('readings',
        where: 'version > synced_version AND sync_error IS NULL', orderBy: 'seq', limit: limit);
    return rows.map(MachineReading.fromRow).toList();
  }

  /// The server has [version] of this reading (a newer local change stays unsynced).
  Future<void> markReadingSynced(String id, int version) => _db.rawUpdate(
      'UPDATE readings SET synced_version = MAX(synced_version, ?) WHERE id = ?', [version, id]);

  Future<void> markReadingRefused(String id, int version, String error) => _db.rawUpdate(
      'UPDATE readings SET synced_version = MAX(synced_version, ?), sync_error = ? WHERE id = ?',
      [version, error, id]);

  Future<({int pending, int failed})> readingCounts() async {
    final r = await _db.rawQuery('''
      SELECT SUM(CASE WHEN version > synced_version AND sync_error IS NULL THEN 1 ELSE 0 END) AS pending,
             SUM(CASE WHEN sync_error IS NOT NULL THEN 1 ELSE 0 END) AS failed
      FROM readings''');
    return (pending: (r.first['pending'] as int?) ?? 0, failed: (r.first['failed'] as int?) ?? 0);
  }
}
