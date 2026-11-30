import 'dart:async';
import 'dart:math';

import '../models/reading.dart';

/// One reading as a machine sends it: what kind, the values, and which machine.
class MachineEvent {
  final String kind; // ReadingKind.bp / ReadingKind.rbs
  final Map<String, num> values;
  final String source; // e.g. 'simulator', later the Bluetooth device name

  const MachineEvent(this.kind, this.values, this.source);
}

/// Where readings come from. The reporter screen listens to [events] and tags every reading.
///
/// Today there is only [SimulatedMachines]. A Bluetooth source plugs in here later: a BP monitor
/// (Bluetooth "Blood Pressure" service 0x1810, measurement 0x2A35) and a glucometer ("Glucose"
/// service 0x1808, measurement 0x2A18) - it only has to turn their measurements into [MachineEvent]s.
abstract class ReadingSource {
  Stream<MachineEvent> get events;
  String get label;
  Future<void> dispose();
}

/// Pretend machines for testing without a real device: each button press sends one plausible reading.
class SimulatedMachines implements ReadingSource {
  SimulatedMachines({Random? random}) : _random = random ?? Random();

  final Random _random;
  final _events = StreamController<MachineEvent>.broadcast();

  @override
  Stream<MachineEvent> get events => _events.stream;

  @override
  String get label => 'Simulator';

  /// Sends one reading of [kind], like a machine finishing a measurement.
  void send(String kind) => _events.add(MachineEvent(kind, valuesFor(kind), 'simulator'));

  /// Sends [count] readings of [kind] quickly one after another (e.g. a doctor working through the line).
  Future<void> burst(String kind, int count) async {
    for (var i = 0; i < count; i++) {
      send(kind);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  Map<String, num> valuesFor(String kind) {
    int between(int lo, int hi) => lo + _random.nextInt(hi - lo + 1);
    if (kind == ReadingKind.bp) {
      final systolic = between(100, 165);
      return {'systolic': systolic, 'diastolic': between(60, min(105, systolic - 25)), 'pulse': between(58, 105)};
    }
    return {'glucose': between(75, 240)};
  }

  @override
  Future<void> dispose() => _events.close();
}
