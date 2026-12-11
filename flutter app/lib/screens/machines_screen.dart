import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/ble/bluetooth_machines.dart';
import '../models/reading.dart';

/// The table's Bluetooth machines: add them once, then their readings are tagged automatically.
class MachinesScreen extends StatefulWidget {
  const MachinesScreen({super.key, required this.machines});

  final BluetoothMachines machines;

  @override
  State<MachinesScreen> createState() => _MachinesScreenState();
}

class _MachinesScreenState extends State<MachinesScreen> {
  StreamSubscription<List<FoundDevice>>? _scan;
  List<FoundDevice> _found = const [];
  String? _scanError;
  Timer? _scanStop;

  BluetoothMachines get machines => widget.machines;

  @override
  void dispose() {
    _stopScan();
    super.dispose();
  }

  Future<void> _startScan() async {
    await machines.askPermissions();
    _stopScan();
    setState(() {
      _found = const [];
      _scanError = null;
    });
    _scan = machines.scan().listen(
          (list) => setState(() => _found = list),
          onError: (Object e) => setState(() {
            _scanError = '$e';
            _stopScan();
          }),
        );
    _scanStop = Timer(const Duration(seconds: 30), () => setState(_stopScan)); // scanning drains the battery
    setState(() {});
  }

  void _stopScan() {
    _scanStop?.cancel();
    _scanStop = null;
    _scan?.cancel();
    _scan = null;
  }

  Future<void> _remove(Machine m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${m.name}?'),
        content: const Text('Readings from this machine will no longer reach this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await machines.remove(m);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Bluetooth machines')),
      body: ListenableBuilder(
        listenable: machines,
        builder: (context, _) {
          final added = machines.machines.map((m) => m.id).toSet();
          final scanning = _scan != null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_statusProblem() case final problem?) problem,
              Text('Your machines', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text('Readings from these machines are tagged to the line automatically - nothing to press.'),
              const SizedBox(height: 8),
              if (machines.machines.isEmpty)
                const Card(child: ListTile(title: Text('No machine added yet. Tap "Find machines" below.'))),
              for (final m in machines.machines) _MachineCard(machine: m, onRemove: () => _remove(m)),
              const SizedBox(height: 24),
              Text('Add a machine', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text('Omron: hold the Bluetooth button on the monitor until "P" blinks (pairing mode), then '
                  'find it here and tap Add. Android may ask to pair - tap Pair. Glucometer and weighing '
                  'scale: switch on their Bluetooth / pairing mode the same way (a scale usually wakes up and '
                  'sends when someone steps on it).'),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: scanning ? () => setState(_stopScan) : _startScan,
                icon: Icon(scanning ? Icons.stop : Icons.bluetooth_searching),
                label: Text(scanning ? 'Stop searching' : 'Find machines'),
              ),
              if (scanning) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
              if (_scanError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_scanError!, style: TextStyle(color: theme.colorScheme.error)),
                ),
              const SizedBox(height: 8),
              for (final d in _found)
                Card(
                  child: ListTile(
                    leading: Icon(d.health ? Icons.monitor_heart_outlined : Icons.bluetooth),
                    title: Text(d.name),
                    subtitle: Text(d.health ? 'BP monitor / glucometer / weighing scale' : 'Other Bluetooth device · ${d.id}'),
                    trailing: added.contains(d.id)
                        ? const Text('Added')
                        : FilledButton.tonal(onPressed: () => machines.add(d), child: const Text('Add')),
                  ),
                ),
              if (scanning && _found.isEmpty)
                const Padding(padding: EdgeInsets.all(16), child: Text('Searching... keep the machine in pairing mode.')),
            ],
          );
        },
      ),
    );
  }

  Widget? _statusProblem() {
    final (String text, String? action, VoidCallback? onAction) = switch (machines.status) {
      BleStatus.ready || BleStatus.unknown => ('', null, null),
      BleStatus.poweredOff => ('Bluetooth is off. Turn it on to receive readings.', null, null),
      BleStatus.unauthorized => (
          'This app may not use Bluetooth. Allow "Nearby devices" for it.',
          'Allow',
          () async {
            if (!await machines.askPermissions()) await openAppSettings();
          },
        ),
      BleStatus.locationServicesDisabled => ('Turn on Location (older Android needs it for Bluetooth).', null, null),
      BleStatus.unsupported => ('This phone does not support Bluetooth Low Energy.', null, null),
    };
    if (text.isEmpty) return null;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: ListTile(
        leading: Icon(Icons.bluetooth_disabled, color: scheme.onErrorContainer),
        title: Text(text, style: TextStyle(color: scheme.onErrorContainer)),
        trailing: action == null ? null : TextButton(onPressed: onAction, child: Text(action)),
      ),
    );
  }
}

class _MachineCard extends StatelessWidget {
  const _MachineCard({required this.machine, required this.onRemove});

  final Machine machine;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = machine;
    final (IconData icon, Color color, String state) = switch (m.state) {
      MachineState.connected => (Icons.bluetooth_connected, scheme.primary, 'Connected'),
      MachineState.connecting => (Icons.bluetooth_searching, scheme.outline, 'Connecting...'),
      MachineState.waiting => (
          Icons.bluetooth,
          scheme.outline,
          'Waiting for the machine (it connects when it has a reading)',
        ),
      MachineState.failed => (Icons.error_outline, scheme.error, 'Problem'),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                [m.name, if (m.kinds.isNotEmpty) m.kinds.map(ReadingKind.label).join(' + ')].join(' · '),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(state),
              if (m.lastReading != null) Text('Last: ${m.lastReading}'),
              if (m.problem != null) Text(m.problem!, style: TextStyle(color: scheme.error)),
            ]),
          ),
          IconButton(onPressed: onRemove, icon: const Icon(Icons.delete_outline), tooltip: 'Remove'),
        ]),
      ),
    );
  }
}
