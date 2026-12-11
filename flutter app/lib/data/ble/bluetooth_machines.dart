import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/reading.dart';
import '../reading_source.dart';
import 'gatt_parsers.dart';

// Standard Bluetooth health services (Omron BP monitors use the Blood Pressure one, scales Weight Scale)
final _bpService = Uuid.parse('1810');
final _bpMeasurement = Uuid.parse('2A35');
final _glucoseService = Uuid.parse('1808');
final _glucoseMeasurement = Uuid.parse('2A18');
final _racp = Uuid.parse('2A52'); // glucose: "send stored records"
final _weightService = Uuid.parse('181D');
final _weightMeasurement = Uuid.parse('2A9D');
final _bodyService = Uuid.parse('181B');
final _bodyMeasurement = Uuid.parse('2A9C');
final _healthServices = [_bpService, _glucoseService, _weightService, _bodyService];
final _timeService = Uuid.parse('1805');
final _currentTime = Uuid.parse('2A2B');

bool _same(Uuid a, Uuid b) => a.expanded == b.expanded;

enum MachineState { connecting, connected, waiting, failed }

/// A machine the reporter added (remembered on the phone, reconnected automatically).
class Machine {
  final String id; // Bluetooth address
  final String name;
  MachineState state = MachineState.waiting;
  Set<String> kinds = {}; // what it measures, once connected: bp / rbs / weight
  String? lastReading; // e.g. "BP 128/84 · 10:15"
  String? problem; // last error or warning to show
  int ignoredOld = 0; // readings from the machine's memory of another day

  Machine(this.id, this.name);

  Map<String, String> toJson() => {'id': id, 'name': name};
}

/// A device found while scanning.
class FoundDevice {
  final String id;
  final String name;
  final bool health; // advertises the BP, glucose, weight or body composition service
  final int rssi;
  const FoundDevice(this.id, this.name, this.health, this.rssi);
}

/// Receives readings from Bluetooth BP monitors, glucometers and weighing scales and turns them into
/// [MachineEvent]s.
///
/// - Machines are added once (scan, tap) and remembered; they are reconnected automatically whenever they are
///   in range. Omron monitors connect after each measurement, send it, and disconnect again - that is normal.
/// - On connecting, the machine's clock is set from the phone (if it allows it), so its time stamps are right.
/// - A machine may also send older readings from its memory. Only readings taken today are used; each reading
///   is used once (remembered on the phone), so reconnecting never tags the same reading twice.
class BluetoothMachines extends ChangeNotifier implements ReadingSource {
  BluetoothMachines(this._prefs) {
    final saved = _prefs.getString(_machinesKey);
    if (saved != null) {
      for (final m in (jsonDecode(saved) as List).cast<Map<String, dynamic>>()) {
        machines.add(Machine(m['id'] as String, m['name'] as String));
      }
    }
    _seen.addAll(_prefs.getStringList(_seenKey) ?? const []);
  }

  static const _machinesKey = 'ble_machines';
  static const _seenKey = 'ble_seen_readings';
  static const _maxSeen = 2000;
  static const _connectTimeout = Duration(seconds: 20);

  final SharedPreferences _prefs;
  final _ble = FlutterReactiveBle();
  final _events = StreamController<MachineEvent>.broadcast();
  final List<Machine> machines = [];
  final _connections = <String, StreamSubscription<ConnectionStateUpdate>>{};
  final _subscriptions = <String, List<StreamSubscription<List<int>>>>{};
  final _retry = <String, Timer>{};
  final List<String> _seen = []; // keys of readings already used (oldest first)
  bool _started = false;
  bool _disposed = false;

  BleStatus status = BleStatus.unknown;
  StreamSubscription<BleStatus>? _statusSub;

  @override
  Stream<MachineEvent> get events => _events.stream;

  @override
  String get label => 'Bluetooth';

  /// Asks for the Bluetooth permissions and connects to the remembered machines.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await askPermissions();
    _statusSub = _ble.statusStream.listen((s) {
      status = s;
      if (s == BleStatus.ready) {
        for (final m in machines) {
          if (!_connections.containsKey(m.id)) _connect(m);
        }
      }
      _changed();
    });
  }

  /// Android 12+: "Nearby devices". Older Android: location (needed there for Bluetooth scanning).
  Future<bool> askPermissions() async {
    final r = await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
    await Permission.locationWhenInUse.request(); // only shown on Android 11 and older (see AndroidManifest)
    return r.values.every((s) => s.isGranted || s.isLimited);
  }

  /// Nearby Bluetooth devices with a name; BP monitors, glucometers and scales first.
  Stream<List<FoundDevice>> scan() {
    final found = <String, FoundDevice>{};
    return _ble.scanForDevices(withServices: const [], requireLocationServicesEnabled: false).where((d) {
      if (d.name.isEmpty) return false;
      final health = d.serviceUuids.any((u) => _healthServices.any((s) => _same(u, s)));
      found[d.id] = FoundDevice(d.id, d.name, health, d.rssi);
      return true;
    }).map((_) {
      final list = found.values.toList()
        ..sort((a, b) => a.health != b.health ? (a.health ? -1 : 1) : b.rssi.compareTo(a.rssi));
      return list;
    });
  }

  /// Adds a machine (remembered) and connects to it.
  Future<void> add(FoundDevice d) async {
    if (machines.any((m) => m.id == d.id)) return;
    final m = Machine(d.id, d.name);
    machines.add(m);
    await _saveMachines();
    _connect(m);
    _changed();
  }

  /// Forgets a machine: no more readings from it.
  Future<void> remove(Machine m) async {
    _disconnect(m.id);
    machines.remove(m);
    await _saveMachines();
    _changed();
  }

  Future<void> _saveMachines() =>
      _prefs.setString(_machinesKey, jsonEncode([for (final m in machines) m.toJson()]));

  void _connect(Machine m) {
    _retry.remove(m.id)?.cancel();
    m.state = MachineState.connecting;
    _changed();
    // A direct connection attempt with a timeout, retried by _reconnectLater until the machine is in range
    // (Omron connects only to send a reading). Without a timeout the library uses Android's background
    // auto-connect, which is slow and never connects to a device whose address changes (e.g. a phone
    // acting as a machine for testing).
    var connected = false;
    _connections[m.id] = _ble.connectToDevice(id: m.id, connectionTimeout: _connectTimeout).listen(
      (u) {
        switch (u.connectionState) {
          case DeviceConnectionState.connected:
            connected = true;
            m.state = MachineState.connected;
            m.problem = null;
            _changed();
            _setUp(m);
          case DeviceConnectionState.disconnected:
            // An attempt that times out only means the machine is not in range: no problem to show
            _reconnectLater(m, connected ? u.failure?.message : null);
          default:
            break;
        }
      },
      onError: (Object e) => _reconnectLater(m, connected ? '$e' : null),
    );
  }

  void _reconnectLater(Machine m, String? why) {
    _disconnect(m.id);
    if (_disposed || !machines.contains(m)) return;
    m.state = MachineState.waiting; // out of range or between measurements
    if (why != null && why.isNotEmpty) m.problem = why;
    _changed();
    _retry[m.id] = Timer(const Duration(seconds: 3), () => _connect(m));
  }

  void _disconnect(String id) {
    for (final s in _subscriptions.remove(id) ?? const <StreamSubscription<List<int>>>[]) {
      s.cancel();
    }
    _connections.remove(id)?.cancel(); // cancelling the connection stream disconnects
  }

  /// After connecting: set the clock, then listen for BP / glucose / weight measurements.
  Future<void> _setUp(Machine m) async {
    try {
      final services = await _ble.getDiscoveredServices(m.id);
      Characteristic? find(Uuid service, Uuid characteristic) {
        for (final s in services.where((s) => _same(s.id, service))) {
          for (final c in s.characteristics.where((c) => _same(c.id, characteristic))) {
            return c;
          }
        }
        return null;
      }

      final clock = find(_timeService, _currentTime);
      if (clock != null && clock.isWritableWithResponse) {
        try {
          await clock.write(currentTimeBytes(DateTime.now()));
        } catch (_) {
          // Some machines don't allow setting the time: their own clock is used
        }
      }

      final subs = _subscriptions.putIfAbsent(m.id, () => []);
      final bp = find(_bpService, _bpMeasurement);
      if (bp != null) {
        m.kinds.add(ReadingKind.bp);
        subs.add(bp.subscribe().listen((b) => _onBp(m, b), onError: (Object e) => _problem(m, e)));
      }
      final glucose = find(_glucoseService, _glucoseMeasurement);
      final racp = find(_glucoseService, _racp);
      if (glucose != null) {
        m.kinds.add(ReadingKind.rbs);
        subs.add(glucose.subscribe().listen((b) => _onGlucose(m, b), onError: (Object e) => _problem(m, e)));
        if (racp != null) {
          subs.add(racp.subscribe().listen((_) {}, onError: (Object e) => _problem(m, e)));
          // Glucometers keep readings in memory: ask for the ones after the last we got
          final last = _prefs.getInt('ble_glucose_seq_${m.id}');
          await racp.write(racpReportRecords(after: last));
        }
      }
      // Scales: the Weight Scale service, else the weight inside Body Composition (never both: one weighing
      // would then be two readings)
      final weight = find(_weightService, _weightMeasurement);
      final body = weight == null ? find(_bodyService, _bodyMeasurement) : null;
      if (weight != null || body != null) {
        m.kinds.add(ReadingKind.weight);
        subs.add((weight ?? body)!.subscribe().listen(
              (b) => _onWeight(m, b, body: weight == null),
              onError: (Object e) => _problem(m, e),
            ));
      }
      if (m.kinds.isEmpty) {
        m.problem = 'This device has no BP, glucose or weight service - is it the right machine?';
      }
      _changed();
    } catch (e) {
      _problem(m, e);
    }
  }

  void _problem(Machine m, Object e) {
    m.problem = '$e';
    _changed();
  }

  void _onBp(Machine m, List<int> bytes) {
    try {
      final r = parseBloodPressure(bytes);
      _emit(m, ReadingKind.bp, r.time, {
        'systolic': r.systolic.round(),
        'diastolic': r.diastolic.round(),
        if (r.pulse != null) 'pulse': r.pulse!.round(),
      });
    } on GattFormatException catch (e) {
      _problem(m, e);
    }
  }

  void _onGlucose(Machine m, List<int> bytes) {
    try {
      final r = parseGlucose(bytes);
      final last = _prefs.getInt('ble_glucose_seq_${m.id}');
      if (last == null || r.sequence > last) _prefs.setInt('ble_glucose_seq_${m.id}', r.sequence);
      if (r.mgdl == null) return;
      _emit(m, ReadingKind.rbs, r.time, {'glucose': r.mgdl!.round()}, key: 'seq${r.sequence}');
    } on GattFormatException catch (e) {
      _problem(m, e);
    }
  }

  void _onWeight(Machine m, List<int> bytes, {required bool body}) {
    try {
      final r = body ? parseBodyCompositionWeight(bytes) : parseWeight(bytes);
      if (r.kg == null) return; // unsuccessful measurement, or a body composition packet without the weight
      _emit(m, ReadingKind.weight, r.time, {'weight': (r.kg! * 10).round() / 10});
    } on GattFormatException catch (e) {
      _problem(m, e);
    }
  }

  /// Passes a reading on, unless it was already used or is from another day.
  void _emit(Machine m, String kind, DateTime? takenAt, Map<String, num> values, {String? key}) {
    final id = '${m.id}|$kind|${key ?? takenAt?.toIso8601String() ?? DateTime.now().toIso8601String()}|$values';
    if (_seen.contains(id)) return; // sent again after a reconnect
    _remember(id);
    final now = DateTime.now();
    if (takenAt != null && !_sameDay(takenAt, now)) {
      m.ignoredOld++;
      m.problem = 'Ignored ${m.ignoredOld} old reading(s) from the machine\'s memory'
          '${takenAt.isAfter(now) ? ' (its clock is ahead - set the machine\'s date and time)' : ''}';
      _changed();
      return;
    }
    final t = takenAt ?? now;
    final hhmm = '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
    m.lastReading = '${ReadingKind.label(kind)} ${ReadingKind.display(kind, values)} · $hhmm';
    _changed();
    _events.add(MachineEvent(kind, values, m.name));
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  void _remember(String id) {
    _seen.add(id);
    if (_seen.length > _maxSeen) _seen.removeRange(0, _seen.length - _maxSeen);
    _prefs.setStringList(_seenKey, _seen);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _statusSub?.cancel();
    for (final t in _retry.values) {
      t.cancel();
    }
    for (final id in _connections.keys.toList()) {
      _disconnect(id);
    }
    await _events.close();
    super.dispose();
  }
}
