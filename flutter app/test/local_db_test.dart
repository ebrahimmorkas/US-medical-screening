import 'package:flutter_test/flutter_test.dart';
import 'package:medical_screening/data/api_client.dart';
import 'package:medical_screening/data/local_db.dart';
import 'package:medical_screening/data/save_queue.dart';
import 'package:medical_screening/models/participant.dart';
import 'package:medical_screening/services/its_card_reader.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalDb db;
  const date = '2026-12-01';

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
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

  test('deleteAllExcept keeps only the given date', () async {
    await db.deleteAllExcept(date);
    expect((await db.downloadedDates()).map((d) => d.date), [date]);
    expect(await db.findByIts('2026-12-02', '30451204'), isNull);
    expect(await db.findByIts(date, '30451201'), isNotNull);
  });

  test('stores tables, table mode and assignments', () async {
    await db.replaceDate(
      date,
      'v3',
      const [
        Participant(its: '30451201', name: 'H', isHof: true, hofId: '30451201', tableNumber: 2),
        Participant(its: '30451202', name: 'M', isHof: false, hofId: '30451201'),
      ],
      tableMode: TableMode.assigned,
      tables: const [TableInfo(number: 1, name: 'BP', people: 0), TableInfo(number: 2, name: 'Table 2', people: 1)],
    );
    expect((await db.dateInfo(date))!.assignsTables, isTrue);
    expect((await db.tables(date)).map((t) => (t.number, t.name, t.people)), [(1, 'BP', 0), (2, 'Table 2', 1)]);
    expect((await db.findByIts(date, '30451201'))!.tableNumber, 2);
    expect((await db.findByIts(date, '30451202'))!.tableNumber, isNull);

    // New counts from the server
    await db.replaceTables(date, const [TableInfo(number: 1, name: 'BP', people: 1), TableInfo(number: 2, name: 'Table 2', people: 1)]);
    expect((await db.tables(date)).first.people, 1);

    // Tables of other dates are untouched; deleting the date removes its tables
    await db.deleteDate(date);
    expect(await db.tables(date), isEmpty);
  });

  PendingSave save(String id, List<String> its, int? table, {Map<String, int?> previous = const {}}) => PendingSave(
        id: id,
        date: date,
        scannedIts: its.first,
        itsNumbers: its,
        tableNumber: table,
        previousTables: {for (final i in its) i: previous[i]},
        scannedAt: DateTime(2026, 12, 1, 9),
      );

  Future<void> withTables() => db.replaceDate(
        date,
        'v3',
        const [
          Participant(its: '30451201', name: 'H', isHof: true, hofId: '30451201', tableNumber: 2),
          Participant(its: '30451202', name: 'M', isHof: false, hofId: '30451201'),
          Participant(its: '30451203', name: 'M2', isHof: false, hofId: '30451201'),
        ],
        tableMode: TableMode.assigned,
        tables: const [TableInfo(number: 1, name: 'Table 1', people: 0), TableInfo(number: 2, name: 'Table 2', people: 1)],
      );

  test('a save marks people at once and adds unsent saves to the table counts', () async {
    await withTables();
    // Member 1 and 2 go to table 1; the HOF moves from table 2 to table 1
    await db.addSave(save('s1', ['30451202', '30451201'], 1, previous: {'30451201': 2}));

    expect((await db.findByIts(date, '30451202'))!.checkedIn, isTrue);
    expect((await db.findByIts(date, '30451201'))!.tableNumber, 1);
    expect((await db.tables(date)).map((t) => t.people), [2, 0]);
    expect((await db.outboxCounts()).pending, 1);

    // Saved without a table (tables not assigned): present, no table
    await db.addSave(save('s2', ['30451203'], null));
    final m2 = (await db.findByIts(date, '30451203'))!;
    expect((m2.checkedIn, m2.tableNumber), (true, null));

    // A new download (server doesn't have the saves yet) keeps them on screen
    await withTables();
    expect((await db.findByIts(date, '30451201'))!.tableNumber, 1);
    expect((await db.findByIts(date, '30451203'))!.checkedIn, isTrue);
    expect((await db.tables(date)).map((t) => t.people), [2, 0]);

    // Downloaded data is cleared, the outbox is not
    await db.deleteAllExcept('2030-01-01');
    expect((await db.outboxCounts()).pending, 2);

    // Server confirmed: leaves the outbox, counts come from the server only
    await db.removeSaves(['s1', 's2']);
    expect((await db.outboxCounts()).pending, 0);
  });

  test('queue: keeps saves while offline, sends them in order when back, marks refused ones', () async {
    await withTables();
    final api = _FakeApi();
    final queue = SaveQueue(db, () => api, 'device-1');

    api.online = false;
    await queue.add(save('a', ['30451202'], 1));
    await queue.add(save('b', ['30451203'], 1));
    await _until(() => queue.offline);
    expect((queue.pending, queue.offline), (2, true));
    expect((await db.findByIts(date, '30451202'))!.tableNumber, 1); // shown as saved on the device already

    api.online = true;
    api.reject = {'b'};
    queue.sendNow();
    await _until(() => !queue.sending && queue.pending == 0);
    expect(api.received.map((s) => s['clientId']), ['a', 'b']); // oldest first
    expect(api.received.first['deviceId'], 'device-1');
    expect((queue.pending, queue.failed, queue.offline), (0, 1, false));
    expect((await db.tables(date)).first.people, 5); // counts from the server reply

    // Try the refused one again; the server now accepts it
    api.reject = {};
    await queue.retry('b');
    await _until(() => !queue.sending && queue.allSaved);
    expect(api.received.map((s) => s['clientId']), ['a', 'b', 'b']);
    queue.dispose();
  });

  test('queue: an expired sign-in pauses sending (no retry loop) and keeps the saves until signed in again', () async {
    await withTables();
    final api = _FakeApi(token: 'old-token');
    final refused = <String?>[];
    final queue = SaveQueue(db, () => api, 'device-1', onSignInNeeded: (_, token) => refused.add(token));

    api.signedIn = false;
    await queue.add(save('a', ['30451202'], 1));
    await _until(() => queue.needsSignIn);
    expect((queue.pending, queue.failed, queue.offline), (1, 0, false)); // kept, not failed, not "offline"
    expect(refused, ['old-token']); // the app is told which token was refused

    final calls = api.calls;
    await Future<void>.delayed(const Duration(milliseconds: 3500)); // longer than the first retry delay (3 s)
    expect(api.calls, calls, reason: 'no automatic retries while waiting for a sign-in');

    // Signed in again: sending resumes
    api.signedIn = true;
    queue.sendNow();
    await _until(() => !queue.sending && queue.allSaved);
    expect(queue.needsSignIn, isFalse);
    expect(api.received.map((s) => s['clientId']), ['a']);
    queue.dispose();
  });

  test('parses tables and assigned table from server JSON', () {
    final t = TableInfo.fromJson({'number': 3, 'name': '', 'people': 4});
    expect((t.number, t.name, t.people), (3, 'Table 3', 4));
    expect(Participant.fromJson({'its': '1', 'name': 'A', 'isHof': true, 'hofId': '1', 'table': 3}).tableNumber, 3);
    expect(Participant.fromJson({'its': '1', 'name': 'A', 'isHof': true, 'hofId': '1', 'table': null}).tableNumber, isNull);
    expect(Participant.fromJson({'its': '1', 'name': 'A', 'isHof': true, 'hofId': '1', 'checkedIn': true}).checkedIn, isTrue);
  });

  test('parses the reporter desk and a person lookup', () {
    final desk = Desk.fromJson({
      'table': {'number': 2, 'name': 'BP', 'assignedBy': 'self'},
      'pending': 1,
      'people': [{'its': '30451201', 'name': 'H', 'isHof': true}],
      'tables': [
        {'number': 1, 'name': '', 'people': 0, 'reporter': {'id': 'x', 'username': 'rep2', 'name': ''}, 'mine': false},
        {'number': 2, 'name': 'BP', 'people': 1, 'reporter': {'id': 'y', 'username': 'rep1', 'name': 'Ali'}, 'mine': true},
        {'number': 3, 'name': 'Table 3', 'people': 0, 'reporter': null, 'mine': false},
      ],
    });
    expect((desk.table!.number, desk.table!.name, desk.givenByAdmin), (2, 'BP', false));
    expect((desk.pending, desk.people.single.its), (1, '30451201'));
    expect(desk.tables.map((t) => (t.name, t.reporterName, t.free)),
        [('Table 1', 'rep2', false), ('BP', 'Ali', false), ('Table 3', null, true)]);
    expect(Desk.fromJson({'table': null, 'tables': []}).table, isNull);
    expect(Desk.fromJson({'table': {'number': 1, 'name': 'T', 'assignedBy': 'admin'}}).givenByAdmin, isTrue);

    final p = PersonAtTable.fromJson(
        {'its': '40112308', 'name': 'M', 'isHof': false, 'hofId': '30451201', 'checkedIn': true, 'table': {'number': 3, 'name': 'Eye'}});
    expect((p.tableNumber, p.tableName, p.person.tableNumber, p.fromDevice), (3, 'Eye', 3, false));
    expect(PersonAtTable.fromJson({'its': '1', 'name': '', 'isHof': false, 'hofId': '2', 'table': null}).tableNumber, isNull);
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

/// Server stand-in: can be offline, can refuse the sign-in, and can refuse chosen saves.
class _FakeApi extends ApiClient {
  _FakeApi({String? token}) : super('http://test', token: token);

  bool online = true;
  bool signedIn = true;
  Set<String> reject = {};
  int calls = 0;
  final received = <Map<String, dynamic>>[];

  @override
  Future<ScanBatchResult> saveScans(List<PendingSave> saves, String deviceId) async {
    calls++;
    if (!online) throw ApiException('Cannot reach the server', offline: true);
    if (!signedIn) throw AuthException('Your sign-in has expired. Please sign in again.');
    received.addAll(saves.map((s) => s.toServerJson(deviceId)));
    return ScanBatchResult(
      [for (final s in saves) ScanResult(s.id, reject.contains(s.id) ? 'rejected' : 'saved', null)],
      {saves.first.date: const [TableInfo(number: 1, name: 'Table 1', people: 5), TableInfo(number: 2, name: 'Table 2', people: 0)]},
    );
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: 'timed out');
}
