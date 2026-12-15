import 'package:flutter_test/flutter_test.dart';
import 'package:medical_screening/models/participant.dart';

void main() {
  Desk desk(List<Map<String, dynamic>> tests) => Desk.fromJson({'tests': tests});

  test('Wi-Fi tests are not tagged on the phone', () {
    final d = desk([
      {'_id': '1', 'name': 'BP', 'kind': 'bp', 'connection': 'wifi'},
      {'_id': '2', 'name': 'RBS', 'kind': 'rbs', 'connection': 'bluetooth'},
      {'_id': '3', 'name': 'Weight', 'kind': 'weight'}, // older server: no connection = Bluetooth
      {'_id': '4', 'name': 'Eyes', 'kind': 'other', 'connection': null},
    ]);
    expect(d.machineKinds, ['rbs', 'weight']);
    expect(d.wifiKinds, ['bp']);
    expect(d.hasMachineTests, isTrue);
  });

  test('all machine tests on Wi-Fi leaves nothing for the phone', () {
    final d = desk([
      {'_id': '1', 'name': 'BP', 'kind': 'bp', 'connection': 'wifi'},
    ]);
    expect(d.machineKinds, isEmpty);
    expect(d.hasMachineTests, isTrue);
  });

  test('no machine tests', () {
    final d = desk([
      {'_id': '1', 'name': 'Eyes', 'kind': 'other'},
    ]);
    expect(d.machineKinds, isEmpty);
    expect(d.hasMachineTests, isFalse);
  });
}
