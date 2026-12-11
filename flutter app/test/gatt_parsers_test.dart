import 'package:flutter_test/flutter_test.dart';
import 'package:medical_screening/data/ble/gatt_parsers.dart';

/// SFLOAT bytes (little endian) for mantissa * 10^exponent.
List<int> sf(int mantissa, [int exponent = 0]) {
  final raw = ((exponent & 0xF) << 12) | (mantissa & 0x0FFF);
  return [raw & 0xFF, raw >> 8];
}

List<int> dt(int y, int mo, int d, int h, int mi, int s) => [y & 0xFF, y >> 8, mo, d, h, mi, s];

void main() {
  test('SFLOAT: plain, negative exponent, negative mantissa, special values', () {
    expect(sfloat(sf(120)[0], sf(120)[1]), 120);
    expect(sfloat(sf(1234, -1)[0], sf(1234, -1)[1]), closeTo(123.4, 1e-9));
    expect(sfloat(sf(-5)[0], sf(-5)[1]), -5);
    expect(sfloat(sf(5, 2)[0], sf(5, 2)[1]), 500);
    expect(sfloat(0xFF, 0x07), isNull); // NaN
    expect(sfloat(0x00, 0x08), isNull); // NRes
  });

  test('Omron-style BP: mmHg with time stamp and pulse', () {
    final bytes = [0x06, ...sf(128), ...sf(84), ...sf(99), ...dt(2026, 11, 30, 10, 15, 42), ...sf(72)];
    final m = parseBloodPressure(bytes);
    expect(m.systolic, 128);
    expect(m.diastolic, 84);
    expect(m.pulse, 72);
    expect(m.time, DateTime(2026, 11, 30, 10, 15, 42));
  });

  test('BP without time or pulse, and with user id + status fields after', () {
    final m = parseBloodPressure([0x18, ...sf(141), ...sf(92), ...sf(108), 0x01, 0x00, 0x00]);
    expect((m.systolic, m.diastolic, m.pulse, m.time), (141, 92, null, null));
  });

  test('BP in kPa is converted to mmHg', () {
    final m = parseBloodPressure([0x01, ...sf(160, -1), ...sf(107, -1), ...sf(125, -1)]);
    expect(m.systolic, closeTo(120.0, 0.1));
    expect(m.diastolic, closeTo(80.3, 0.1));
  });

  test('BP: too short or no value is refused', () {
    expect(() => parseBloodPressure([0x00, 1, 2]), throwsA(isA<GattFormatException>()));
    expect(() => parseBloodPressure([0x00, 0xFF, 0x07, ...sf(80), ...sf(90)]), throwsA(isA<GattFormatException>()));
  });

  test('glucose in kg/L (mg/dL meters) with time offset', () {
    // 0.00142 kg/L = 142 mg/dL: mantissa 142, exponent -5
    final bytes = [0x03, 0x07, 0x00, ...dt(2026, 11, 30, 9, 0, 0), 0x0F, 0x00, ...sf(142, -5), 0x11];
    final m = parseGlucose(bytes);
    expect(m.sequence, 7);
    expect(m.time, DateTime(2026, 11, 30, 9, 15));
    expect(m.mgdl, closeTo(142, 1e-6));
  });

  test('glucose in mol/L (mmol/L meters) is converted to mg/dL', () {
    // 7.8 mmol/L = 0.0078 mol/L: mantissa 78, exponent -4
    final m = parseGlucose([0x06, 0x01, 0x01, ...dt(2026, 11, 30, 9, 0, 0), ...sf(78, -4), 0x11]);
    expect(m.sequence, 257);
    expect(m.mgdl, closeTo(140.5, 0.1));
  });

  test('glucose record without a value', () {
    expect(parseGlucose([0x00, 0x02, 0x00, ...dt(2026, 11, 30, 9, 0, 0)]).mgdl, isNull);
  });

  List<int> u16(int v) => [v & 0xFF, v >> 8];

  test('weight scale: kg with time stamp', () {
    final m = parseWeight([0x02, ...u16(14480), ...dt(2026, 12, 11, 9, 30, 0)]); // 14480 x 0.005 = 72.4 kg
    expect(m.kg, closeTo(72.4, 1e-9));
    expect(m.time, DateTime(2026, 12, 11, 9, 30, 0));
  });

  test('weight scale: lb is converted to kg; BMI and height are skipped', () {
    final m = parseWeight([0x09, ...u16(16000), 0x00, ...u16(250), ...u16(700)]); // 160.00 lb + BMI + height
    expect(m.kg, closeTo(72.57, 0.01));
    expect(m.time, isNull);
  });

  test('weight scale: unsuccessful measurement gives no weight', () {
    expect(parseWeight([0x00, 0xFF, 0xFF]).kg, isNull);
    expect(() => parseWeight([0x00, 0x10]), throwsA(isA<GattFormatException>()));
  });

  test('body composition: the weight after the other fields', () {
    // flags: time stamp + user id + impedance + weight; body fat 22.5 %
    final flags = 0x0002 | 0x0004 | 0x0200 | 0x0400;
    final m = parseBodyCompositionWeight(
        [...u16(flags), ...u16(225), ...dt(2026, 12, 11, 9, 31, 0), 0x01, ...u16(5000), ...u16(13000)]);
    expect(m.kg, closeTo(65.0, 1e-9));
    expect(m.time, DateTime(2026, 12, 11, 9, 31, 0));
    expect(parseBodyCompositionWeight([...u16(0), ...u16(225)]).kg, isNull); // no weight in this packet
  });

  test('requests and clock bytes', () {
    expect(racpReportRecords(), [0x01, 0x01]);
    expect(racpReportRecords(after: 299), [0x01, 0x03, 0x01, 0x2C, 0x01]); // >= 300
    expect(currentTimeBytes(DateTime(2026, 11, 30, 10, 5, 9)), [0xEA, 0x07, 11, 30, 10, 5, 9, 1, 0, 1]);
  });
}
