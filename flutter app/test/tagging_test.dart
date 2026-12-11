import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medical_screening/data/api_client.dart';
import 'package:medical_screening/data/local_db.dart';
import 'package:medical_screening/data/save_queue.dart';
import 'package:medical_screening/models/participant.dart';
import 'package:medical_screening/models/reading.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The tagging rule: per test kind, the n-th reading belongs to the n-th person in the line.

const date = '2026-12-01';
const table = 1;

String its(int i) => (30000000 + i).toString(); // person i -> an 8-digit ITS
Map<String, num> bp(int i) => {'systolic': 100 + i % 80, 'diastolic': 60 + i % 40, 'pulse': 60 + i % 30};
Map<String, num> rbs(int i) => {'glucose': 80 + i % 200};
Map<String, num> weight(int i) => {'weight': 30 + (i % 700) / 10};

void main() {
  late LocalDb db;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await databaseFactory.deleteDatabase('${await getDatabasesPath()}/medical_screening.db');
    db = await LocalDb.open();
  });

  Future<void> tap(int i) async => expect(await db.tapIts(date, table, its(i), 'Person $i'), isNull);
  Future<MachineReading> sendBp(int i) => db.addReading(date, table, ReadingKind.bp, bp(i), source: 'test');
  Future<MachineReading> sendRbs(int i) => db.addReading(date, table, ReadingKind.rbs, rbs(i), source: 'test');
  Future<MachineReading> sendWeight(int i) =>
      db.addReading(date, table, ReadingKind.weight, weight(i), source: 'test');

  /// person ITS -> their reading values of [kind] (checks nobody has two of the same kind)
  Future<Map<String, Map<String, num>>> tagsOf(String kind) async {
    final out = <String, Map<String, num>>{};
    for (final r in await db.readings(date, table)) {
      if (r.kind != kind || r.discarded || r.its == null) continue;
      expect(out.containsKey(r.its), isFalse, reason: '${r.its} got two $kind readings');
      out[r.its!] = r.values;
    }
    return out;
  }

  test('pure rule: n-th reading of each kind -> n-th person; discarded readings are skipped', () {
    LineEntry e(int seq) =>
        LineEntry(id: 'l$seq', date: date, tableNumber: table, its: its(seq), name: '', tappedAt: DateTime(2026), seq: seq);
    MachineReading r(String id, String kind, int seq, {bool discarded = false}) => MachineReading(
        id: id, date: date, tableNumber: table, kind: kind, values: const {}, takenAt: DateTime(2026), seq: seq,
        discarded: discarded);
    final tags = pairReadings(
      [e(2), e(1)], // out of order on purpose: tap order is seq
      [r('b1', 'bp', 1), r('x', 'bp', 2, discarded: true), r('b2', 'bp', 3), r('b3', 'bp', 4), r('s1', 'rbs', 9)],
    );
    expect(tags, {'b1': its(1), 'x': null, 'b2': its(2), 'b3': null, 's1': its(1)});
  });

  test('speed: one tap / one reading with 1000 people already in the line', () async {
    for (var i = 1; i <= 1000; i++) {
      await tap(i);
    }
    final sw = Stopwatch()..start();
    await sendBp(1);
    await tap(1001);
    // ignore: avoid_print
    print('reading + tap with a 1000-person line: ${sw.elapsedMilliseconds} ms');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('doctor on break: 1000 ITS tapped first, then 1000 BP readings -> each to the right person', () async {
    for (var i = 1; i <= 1000; i++) {
      await tap(i);
    }
    expect((await db.readings(date, table)), isEmpty);
    for (var i = 1; i <= 1000; i++) {
      final r = await sendBp(i);
      expect(r.its, its(i), reason: 'reading $i is tagged as soon as it arrives');
    }
    final tags = await tagsOf(ReadingKind.bp);
    expect(tags.length, 1000);
    for (var i = 1; i <= 1000; i++) {
      expect(tags[its(i)], bp(i));
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('reporter on break: 1000 BP readings first, then 1000 ITS taps -> each to the right person', () async {
    for (var i = 1; i <= 1000; i++) {
      expect((await sendBp(i)).its, isNull, reason: 'no person in the line yet');
    }
    for (var i = 1; i <= 1000; i++) {
      await tap(i);
    }
    final tags = await tagsOf(ReadingKind.bp);
    expect(tags.length, 1000);
    for (var i = 1; i <= 1000; i++) {
      expect(tags[its(i)], bp(i));
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('BP, RBS and weight at the same table, arriving in any mixed order -> all tagged to the same person',
      () async {
    // 300 people; taps, BP, RBS and weight readings interleaved randomly (each stream keeps its own order)
    final rnd = Random(7);
    var t = 0, b = 0, s = 0, w = 0;
    const n = 300;
    while (t < n || b < n || s < n || w < n) {
      final options = [if (t < n) 0, if (b < n) 1, if (s < n) 2, if (w < n) 3];
      switch (options[rnd.nextInt(options.length)]) {
        case 0:
          await tap(++t);
        case 1:
          await sendBp(++b);
        case 2:
          await sendRbs(++s);
        case 3:
          await sendWeight(++w);
      }
    }
    // The quick path used for each tap/reading gives exactly what the rule says
    final stored = {for (final r in await db.readings(date, table)) r.id: r.its};
    expect(stored, pairReadings(await db.line(date, table), await db.readings(date, table)));
    final bps = await tagsOf(ReadingKind.bp);
    final sugars = await tagsOf(ReadingKind.rbs);
    final weights = await tagsOf(ReadingKind.weight);
    for (var i = 1; i <= n; i++) {
      expect(bps[its(i)], bp(i), reason: 'BP of person $i');
      expect(sugars[its(i)], rbs(i), reason: 'RBS of person $i');
      expect(weights[its(i)], weight(i), reason: 'Weight of person $i');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('one test ahead of the other: 50 BP done, RBS machine still off -> RBS tags start at person 1', () async {
    for (var i = 1; i <= 50; i++) {
      await tap(i);
      await sendBp(i);
    }
    expect(await tagsOf(ReadingKind.rbs), isEmpty);
    for (var i = 1; i <= 50; i++) {
      await sendRbs(i);
    }
    final sugars = await tagsOf(ReadingKind.rbs);
    for (var i = 1; i <= 50; i++) {
      expect(sugars[its(i)], rbs(i));
    }
  });

  test('person left the line: removing them moves later readings up one person', () async {
    for (var i = 1; i <= 5; i++) {
      await tap(i);
    }
    // Person 3 leaves before their BP; the doctor measures 1, 2, 4, 5
    final line = await db.line(date, table);
    await db.removeFromLine(line.firstWhere((e) => e.its == its(3)).id);
    for (final i in [1, 2, 4, 5]) {
      await sendBp(i);
    }
    final tags = await tagsOf(ReadingKind.bp);
    expect(tags.keys, unorderedEquals([its(1), its(2), its(4), its(5)]));
    for (final i in [1, 2, 4, 5]) {
      expect(tags[its(i)], bp(i));
    }
  });

  test('removing a person after readings were tagged shifts them (and the server is told)', () async {
    for (var i = 1; i <= 4; i++) {
      await tap(i);
    }
    // Readings arrive for 1, 2, then the reporter notices person 2 had left: the 2nd reading is really person 3's
    final r1 = await sendBp(1);
    final r2 = await sendBp(3);
    expect((await db.readings(date, table))[1].its, its(2));
    await db.removeFromLine((await db.line(date, table)).firstWhere((e) => e.its == its(2)).id);
    final after = {for (final r in await db.readings(date, table)) r.id: r};
    expect(after[r1.id]!.its, its(1));
    expect(after[r1.id]!.version, 1, reason: 'unchanged tag -> no new version');
    expect(after[r2.id]!.its, its(3));
    expect(after[r2.id]!.version, 2, reason: 'changed tag -> new version to send');
  });

  test('bad reading discarded: later readings move back one person', () async {
    for (var i = 1; i <= 3; i++) {
      await tap(i);
    }
    await sendBp(1);
    final bad = await sendBp(99); // a failed measurement, retaken
    await sendBp(2);
    await sendBp(3);
    expect((await tagsOf(ReadingKind.bp))[its(2)], bp(99));
    await db.discardReading(bad.id);
    final tags = await tagsOf(ReadingKind.bp);
    expect([for (var i = 1; i <= 3; i++) tags[its(i)]], [bp(1), bp(2), bp(3)]);
    final discarded = (await db.readings(date, table)).firstWhere((r) => r.id == bad.id);
    expect((discarded.discarded, discarded.its, discarded.version), (true, null, 2));
  });

  test('the same ITS tapped twice stays once in the line', () async {
    await tap(1);
    await tap(2);
    final again = await db.tapIts(date, table, its(1), 'Person 1');
    expect(again?.its, its(1));
    expect((await db.line(date, table)).map((e) => e.its), [its(1), its(2)]);
  });

  test('line and readings survive closing the app and a newer database version', () async {
    for (var i = 1; i <= 3; i++) {
      await tap(i);
    }
    await sendBp(1);
    final reopened = await LocalDb.open();
    expect((await reopened.line(date, table)).length, 3);
    // Downloaded data is replaced on re-download; the line and readings are not
    await reopened.replaceDate(date, 'v9', const [Participant(its: '1', name: 'x', isHof: true, hofId: '1')]);
    await reopened.deleteAllExcept('2030-01-01');
    expect((await reopened.line(date, table)).length, 3);
    expect((await reopened.readings(date, table)).single.its, its(1));
  });

  test('queue sends readings with their newest version; a changed tag is sent again', () async {
    await tap(1);
    await tap(2);
    final r1 = await sendBp(1);
    await sendBp(2);
    final api = _ReadingsApi();
    final queue = SaveQueue(db, () => api, 'phone-1');
    await queue.readingsChanged();
    await _until(() => !queue.sending && queue.pending == 0);
    expect(api.received.map((r) => (r['its'], r['version'])), [(its(1), 1), (its(2), 1)]);

    // Person 1 removed: reading 1 now belongs to person 2, reading 2 to nobody -> both re-sent
    await db.removeFromLine((await db.line(date, table)).first.id);
    await queue.readingsChanged();
    await _until(() => !queue.sending && queue.pending == 0);
    final last = api.received.skip(2).toList();
    final r2 = (await db.readings(date, table)).firstWhere((r) => r.id != r1.id);
    expect(last.map((r) => (r['readingId'], r['its'], r['version'])),
        unorderedEquals([(r1.id, its(2), 2), (r2.id, null, 2)]));
    queue.dispose();
  });
}

class _ReadingsApi extends ApiClient {
  _ReadingsApi() : super('http://test');
  final received = <Map<String, dynamic>>[];

  @override
  Future<Map<String, (String, String?)>> saveReadings(List<MachineReading> readings, String deviceId) async {
    received.addAll(readings.map((r) => r.toServerJson(deviceId)));
    return {for (final r in readings) r.id: ('saved', null)};
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: 'timed out');
}
