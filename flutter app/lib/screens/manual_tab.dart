import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../data/repository.dart';
import '../models/participant.dart';
import '../services/its_card_reader.dart';
import '../widgets/family_checklist.dart';

/// Enter (or capture) an ITS number and show that person's family from the device.
class ManualTab extends StatefulWidget {
  const ManualTab({super.key, required this.repo, required this.date});

  final Repository repo;
  final String date;

  @override
  State<ManualTab> createState() => _ManualTabState();
}

class _ManualTabState extends State<ManualTab> with AutomaticKeepAliveClientMixin {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _cardReader = ItsCardReader();

  String? _error; // e.g. "ITS Not present"
  String? _photoPath; // last captured card
  Participant? _person; // the person whose ITS was entered
  Family? _family;

  @override
  bool get wantKeepAlive => true; // keep the result when switching to NFC and back

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final its = _controller.text.trim();
    if (!RegExp(r'^\d{8}$').hasMatch(its)) {
      setState(() {
        _error = 'ITS number must be 8 digits';
        _person = null;
        _family = null;
      });
      return;
    }
    final person = await widget.repo.db.findByIts(widget.date, its);
    final family = person == null ? null : await widget.repo.db.family(widget.date, person.hofId);
    if (!mounted) return;
    setState(() {
      _error = person == null ? 'ITS Not present' : null;
      _person = person;
      _family = family;
    });
    if (person != null) _focus.unfocus();
  }

  void _clear() {
    _controller.clear();
    setState(() {
      _error = null;
      _person = null;
      _family = null;
      _photoPath = null;
    });
    _focus.requestFocus();
  }

  Future<void> _captureCard() async {
    final messenger = ScaffoldMessenger.of(context);
    final XFile? photo;
    try {
      photo = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 1600);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open the camera: $e')));
      return;
    }
    if (photo == null || !mounted) return;
    setState(() => _photoPath = photo!.path);

    final its = await _cardReader.readIts(photo.path);
    if (!mounted) return;
    if (its != null) {
      _controller.text = its;
      await _lookup();
    } else {
      messenger.showSnackBar(const SnackBar(
        content: Text('Card captured. Reading the ITS from the photo is coming soon - please type the ITS number.'),
      ));
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                autofocus: true,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.search,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
                style: theme.textTheme.titleLarge?.copyWith(letterSpacing: 2),
                decoration: InputDecoration(
                  labelText: 'ITS number',
                  hintText: '8 digits',
                  border: const OutlineInputBorder(),
                  counterText: '',
                  suffixIcon: _controller.text.isEmpty
                      ? null
                      : IconButton(tooltip: 'Clear', icon: const Icon(Icons.clear), onPressed: _clear),
                ),
                onChanged: (v) {
                  setState(() => _error = null);
                  if (v.length == 8) _lookup(); // look up as soon as the 8th digit is typed
                },
                onSubmitted: (_) => _lookup(),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 64,
              child: FilledButton(onPressed: _lookup, child: const Icon(Icons.search)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _captureCard,
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Capture ITS card'),
        ),
        if (_photoPath != null) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(File(_photoPath!), height: 160, fit: BoxFit.cover),
          ),
          if (!ItsCardReader.isAvailable)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Automatic ITS reading (OCR) is coming soon.', style: theme.textTheme.bodySmall),
            ),
        ],
        const SizedBox(height: 16),
        if (_error != null) _ErrorCard(message: _error!, its: _controller.text),
        if (_person != null && _family != null)
          FamilyChecklist(
            key: ValueKey('${widget.date}-${_person!.its}'),
            family: _family!,
            searchedIts: _person!.its,
          ),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.its});

  final String message;
  final String its;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: ListTile(
        leading: Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 32),
        title: Text(message,
            style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.bold, fontSize: 18)),
        subtitle: message == 'ITS Not present'
            ? Text('ITS $its is not in the downloaded list for this date.',
                style: TextStyle(color: scheme.onErrorContainer))
            : null,
      ),
    );
  }
}
