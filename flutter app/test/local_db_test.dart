import 'package:flutter_test/flutter_test.dart';
import 'package:medical_screening/data/local_db.dart';
import 'package:medical_screening/models/participant.dart';
import 'package:medical_screening/services/its_card_reader.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalDb db;
  const date = '2026-12-01';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await databaseFactory.deleteDatabase('${await getDatabasesPath()}/medical_screening.db');
    db = await LocalDb.open();
    await db.replaceDate(date, 'v1', const [
      // Family 1: HOF ID equals the HOF's ITS
      Participant(its: '30451201', name: 'Mohammed Lokhandwala', isHof: true, hofId: '30451201'),
      Participant(its: '30451202', name: 'Fatema Lokhandwala', isHof: false, hofId: '30451201'),
      Participant(its: '30451203', name: 'Husain Lokhandwala', isHof: false, hofId: '30451201'),
      // Family 2: HOF ID differs from the HOF's ITS
      Participant(its: '40000001', name: 'Abbas Kapadia', isHof: true, hofId: '99990001'),
      Participant(its: '40000002', name: 'Zainab Kapadia', isHof: false, hofId: '99990001'),
    ]);
    // Same ITS on another date must not leak in
    await db.replaceDate('2026-12-02', 'v9',
        const [Participant(its: '30451204', name: 'Other Date', isHof: false, hofId: '30451201')]);
  });

  test('stores sync info', () async {
    final info = await db.dateInfo(date);
    expect(info!.version, 'v1');
    expect(info.count, 5);
    expect((await db.downloadedDates()).map((d) => d.date), ['2026-12-02', date]);
  });

  test('unknown ITS is not present', () async {
    expect(await db.findByIts(date, '12345678'), isNull);
    expect(await db.findByIts(date, '30451204'), isNull); // only on another date
  });

  test('HOF ITS -> whole family, HOF first', () async {
    final hof = (await db.findByIts(date, '30451201'))!;
    expect(hof.isHof, isTrue);
    final f = await db.family(date, hof.hofId);
    expect(f.hof!.its, '30451201');
    expect(f.members.map((m) => m.its), ['30451202', '30451203']);
  });

  test('family member ITS -> their HOF and the whole family', () async {
    final fm = (await db.findByIts(date, '30451203'))!;
    expect(fm.isHof, isFalse);
    final f = await db.family(date, fm.hofId);
    expect(f.everyone.map((p) => p.its), ['30451201', '30451202', '30451203']);
  });

  test('HOF ID different from HOF ITS still groups the family', () async {
    final fm = (await db.findByIts(date, '40000002'))!;
    final f = await db.family(date, fm.hofId);
    expect(f.hofId, '99990001');
    expect(f.hof!.its, '40000001');
    expect(f.members.single.its, '40000002');
    final hof = (await db.findByIts(date, '40000001'))!;
    expect((await db.family(date, hof.hofId)).everyone, hasLength(2));
  });

  test('re-download replaces old rows; delete removes only that date', () async {
    await db.replaceDate(date, 'v2', const [Participant(its: '40000001', name: 'A', isHof: true, hofId: '40000001')]);
    expect(await db.findByIts(date, '30451201'), isNull);
    expect((await db.dateInfo(date))!.version, 'v2');
    await db.deleteDate(date);
    expect(await db.dateInfo(date), isNull);
    expect(await db.findByIts('2026-12-02', '30451204'), isNotNull);
  });

  test('parses server JSON, including the older format', () {
    final hof = Participant.fromJson({'its': '1', 'name': 'H', 'isHof': true, 'hofId': '9'});
    expect((hof.isHof, hof.hofId), (true, '9'));
    final old = Participant.fromJson({'its': '1', 'name': 'H', 'hofId': null});
    expect((old.isHof, old.hofId), (true, '1'));
  });

  test('extracts an 8-digit ITS from OCR text', () {
    expect(ItsCardReader.extractIts('Name: Abbas\nITS: 30451201\nJamaat 123'), '30451201');
    expect(ItsCardReader.extractIts('phone 9876543210'), isNull);
  });
}
