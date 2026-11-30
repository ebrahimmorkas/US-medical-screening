import 'package:flutter/material.dart';

import '../data/repository.dart';

/// Lets the user change the server address. Returns true if it was changed.
Future<bool> editServerAddress(BuildContext context, Repository repo) async {
  final controller = TextEditingController(text: repo.serverUrl);
  final url = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Server address'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            autocorrect: false,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'http://192.168.1.10:5002'),
            onSubmitted: (value) => Navigator.pop(ctx, value),
          ),
          const SizedBox(height: 12),
          Text(
            'Chrome, or phone on USB with adb reverse: http://localhost:5002\n'
            'Emulator: http://10.0.2.2:5002\n'
            'Phone on Wi-Fi: your PC\'s IP, e.g. http://192.168.1.10:5002',
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
      ],
    ),
  );
  controller.dispose();
  if (url == null || url.trim().isEmpty) return false;
  await repo.setServerUrl(url);
  return true;
}
