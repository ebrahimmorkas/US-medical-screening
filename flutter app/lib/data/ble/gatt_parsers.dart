// Decoders for the standard Bluetooth health formats that BP monitors (e.g. Omron), glucometers and weighing
// scales send.
// Pure functions, no Bluetooth here, so they can be unit-tested with byte arrays.
//
// Blood Pressure service 0x1810, characteristic Blood Pressure Measurement 0x2A35 (indicated):
//   flags (1 byte): bit0 units kPa (else mmHg), bit1 time stamp, bit2 pulse rate, bit3 user id, bit4 status
//   systolic, diastolic, mean arterial pressure: SFLOAT each
//   [time stamp: 7 bytes] [pulse: SFLOAT] [user id: 1 byte] [status: 2 bytes]
//
// Glucose service 0x1808, characteristic Glucose Measurement 0x2A18 (notified):
//   flags (1 byte): bit0 time offset, bit1 concentration + type/location, bit2 units mol/L (else kg/L),
//                   bit3 sensor status, bit4 context follows
//   sequence number (uint16) - base time (7 bytes) - [time offset: sint16 minutes]
//   [concentration: SFLOAT, type/sample location: 1 byte] [status: 2 bytes]
//
// Weight Scale service 0x181D, characteristic Weight Measurement 0x2A9D (indicated):
//   flags (1 byte): bit0 units lb/inch (else kg/m), bit1 time stamp, bit2 user id, bit3 BMI + height
//   weight: uint16, 0.005 kg or 0.01 lb steps (0xFFFF = measurement unsuccessful)
//   [time stamp: 7 bytes] [user id: 1 byte] [BMI: uint16 0.1, height: uint16 0.001 m or 0.1 inch]
//
// Body Composition service 0x181B, characteristic Body Composition Measurement 0x2A9C (indicated), used by
// scales that have no Weight Scale service:
//   flags (2 bytes): bit0 units lb (else kg), bit1 time stamp, bit2 user id, bit3 basal metabolism,
//                    bit4 muscle %, bit5 muscle mass, bit6 fat free mass, bit7 soft lean mass,
//                    bit8 body water mass, bit9 impedance, bit10 weight, bit11 height
//   body fat %: uint16 - then each field whose flag is set, in that order (uint16 each; time 7, user id 1)

/// A BP reading as the machine sent it (always in mmHg).
class BpMeasurement {
  final double systolic;
  final double diastolic;
  final double? pulse;
  final DateTime? time; // the machine's own clock, if it sent one

  const BpMeasurement({required this.systolic, required this.diastolic, this.pulse, this.time});
}

/// A glucose reading as the meter sent it (in mg/dL).
class GlucoseMeasurement {
  final int sequence; // the meter's record number
  final DateTime time;
  final double? mgdl; // null if the record has no value (e.g. a control-solution record without one)

  const GlucoseMeasurement({required this.sequence, required this.time, this.mgdl});
}

/// A weight as the scale sent it (in kg).
class WeightMeasurement {
  final double? kg; // null if the scale reports the measurement as unsuccessful
  final DateTime? time; // the scale's own clock, if it sent one

  const WeightMeasurement({this.kg, this.time});
}

class GattFormatException implements Exception {
  final String message;
  const GattFormatException(this.message);
  @override
  String toString() => message;
}

/// IEEE-11073 16-bit SFLOAT: 4-bit signed exponent, 12-bit signed mantissa. Returns null for the
/// special values (NaN, not-at-this-resolution, +/- infinity, reserved).
double? sfloat(int lo, int hi) {
  final raw = (hi << 8) | lo;
  var mantissa = raw & 0x0FFF;
  var exponent = raw >> 12;
  if (mantissa >= 0x07FE && mantissa <= 0x0802) return null; // special values
  if (mantissa >= 0x0800) mantissa -= 0x1000;
  if (exponent >= 0x8) exponent -= 0x10;
  var value = mantissa.toDouble();
  for (var i = 0; i < exponent.abs(); i++) {
    value = exponent > 0 ? value * 10 : value / 10;
  }
  return value;
}

DateTime? _dateTime(List<int> b, int i) {
  final year = b[i] | (b[i + 1] << 8);
  final month = b[i + 2], day = b[i + 3];
  if (year == 0 || month == 0 || day == 0) return null; // "not known"
  return DateTime(year, month, day, b[i + 4], b[i + 5], b[i + 6]);
}

void _need(List<int> b, int length, String what) {
  if (b.length < length) throw GattFormatException('$what: ${b.length} bytes, need $length');
}

const _kPaToMmHg = 7.50061683;

BpMeasurement parseBloodPressure(List<int> b) {
  _need(b, 7, 'Blood pressure');
  final flags = b[0];
  final kPa = flags & 0x01 != 0;
  var i = 1;
  double? read() {
    _need(b, i + 2, 'Blood pressure');
    final v = sfloat(b[i], b[i + 1]);
    i += 2;
    return v == null ? null : (kPa ? v * _kPaToMmHg : v);
  }

  final systolic = read();
  final diastolic = read();
  read(); // mean arterial pressure: not used
  DateTime? time;
  if (flags & 0x02 != 0) {
    _need(b, i + 7, 'Blood pressure time');
    time = _dateTime(b, i);
    i += 7;
  }
  double? pulse;
  if (flags & 0x04 != 0) {
    _need(b, i + 2, 'Blood pressure pulse');
    pulse = sfloat(b[i], b[i + 1]); // pulse is never in kPa
    i += 2;
  }
  if (systolic == null || diastolic == null) throw const GattFormatException('Blood pressure: no value');
  return BpMeasurement(systolic: systolic, diastolic: diastolic, pulse: pulse, time: time);
}

GlucoseMeasurement parseGlucose(List<int> b) {
  _need(b, 10, 'Glucose');
  final flags = b[0];
  final sequence = b[1] | (b[2] << 8);
  var time = _dateTime(b, 3) ?? DateTime.fromMillisecondsSinceEpoch(0);
  var i = 10;
  if (flags & 0x01 != 0) {
    _need(b, i + 2, 'Glucose time offset');
    var offset = b[i] | (b[i + 1] << 8);
    if (offset >= 0x8000) offset -= 0x10000;
    time = time.add(Duration(minutes: offset));
    i += 2;
  }
  double? mgdl;
  if (flags & 0x02 != 0) {
    _need(b, i + 3, 'Glucose concentration');
    final v = sfloat(b[i], b[i + 1]);
    if (v != null) {
      // kg/L -> mg/dL is x 100 000; mol/L -> mmol/L is x 1000, and 1 mmol/L of glucose = 18.016 mg/dL
      mgdl = flags & 0x04 != 0 ? v * 1000 * 18.016 : v * 100000;
    }
  }
  return GlucoseMeasurement(sequence: sequence, time: time, mgdl: mgdl);
}

const _lbToKg = 0.45359237;

int _uint16(List<int> b, int i) => b[i] | (b[i + 1] << 8);

/// Mass in kg from a uint16 in 0.005 kg (SI) or 0.01 lb (imperial) steps; null for 0xFFFF (unsuccessful).
double? _mass(int raw, bool imperial) => raw == 0xFFFF ? null : (imperial ? raw * 0.01 * _lbToKg : raw * 0.005);

WeightMeasurement parseWeight(List<int> b) {
  _need(b, 3, 'Weight');
  final flags = b[0];
  final imperial = flags & 0x01 != 0;
  final kg = _mass(_uint16(b, 1), imperial);
  DateTime? time;
  if (flags & 0x02 != 0) {
    _need(b, 10, 'Weight time');
    time = _dateTime(b, 3);
  }
  return WeightMeasurement(kg: kg, time: time);
}

/// The weight inside a Body Composition Measurement, or kg null if the packet has none.
WeightMeasurement parseBodyCompositionWeight(List<int> b) {
  _need(b, 4, 'Body composition');
  final flags = _uint16(b, 0);
  final imperial = flags & 0x0001 != 0;
  var i = 4; // after flags and body fat %
  DateTime? time;
  if (flags & 0x0002 != 0) {
    _need(b, i + 7, 'Body composition time');
    time = _dateTime(b, i);
    i += 7;
  }
  if (flags & 0x0004 != 0) i += 1; // user id
  for (var bit = 3; bit <= 9; bit++) {
    if (flags & (1 << bit) != 0) i += 2; // basal metabolism ... impedance
  }
  if (flags & 0x0400 == 0) return WeightMeasurement(time: time);
  _need(b, i + 2, 'Body composition weight');
  return WeightMeasurement(kg: _mass(_uint16(b, i), imperial), time: time);
}

/// Record Access Control Point (0x2A52) request: "send me the stored records". With [after], only records
/// whose sequence number is >= after + 1 (so a meter doesn't send the same records again).
List<int> racpReportRecords({int? after}) {
  if (after == null) return [0x01, 0x01]; // report stored records, all
  final from = after + 1;
  return [0x01, 0x03, 0x01, from & 0xFF, (from >> 8) & 0xFF]; // >= sequence number
}

/// Current Time (0x2A2B) value for [t], to set a machine's clock.
List<int> currentTimeBytes(DateTime t) => [
      t.year & 0xFF,
      (t.year >> 8) & 0xFF,
      t.month,
      t.day,
      t.hour,
      t.minute,
      t.second,
      t.weekday, // 1 = Monday ... 7 = Sunday, as in the Bluetooth spec
      0, // fractions of a second
      1, // adjust reason: manual time update
    ];
