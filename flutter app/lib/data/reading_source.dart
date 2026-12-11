import 'dart:async';
import 'dart:math';

import '../models/reading.dart';

/// One reading as a machine sends it: what kind, the values, and which machine.
class MachineEvent {
  final String kind; // ReadingKind.bp / rbs / weight
  final Map<String, num> values;
  final String source; // e.g. 'simulator', later the Bluetooth device name

  const MachineEvent(this.kind, this.values, this.source);
}

/// Where readings come from. The reporter screen listens to [events] and tags every reading.
///
/// [SimulatedMachines] for testing, and [BluetoothMachines] (lib/data/ble/) for the real BP monitor,
/// glucometer and weighing scale: each only has to turn measurements into [MachineEvent]s.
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
    if (kind == ReadingKind.weight) return {'weight': between(250, 1100) / 10}; // 25.0 - 110.0 kg
    return {'glucose': between(75, 240)};
  }

  @override
  Future<void> dispose() => _events.close();
}
