import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/its_card_reader.dart';

/// The ITS number box (looks up as soon as 8 digits are typed) and "Capture ITS card".
/// Used by the scanner's Manual tab and the reporter's screen.
class ItsInput extends StatefulWidget {
  const ItsInput({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onLookup,
    this.onEdited,
    this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// Called with the text when 8 digits are typed, Search is pressed, or a card was read.
  final ValueChanged<String> onLookup;

  /// The text was changed by typing (e.g. to hide an old error).
  final VoidCallback? onEdited;

  /// The clear (x) button was pressed.
  final VoidCallback? onClear;

  @override
  State<ItsInput> createState() => _ItsInputState();
}

class _ItsInputState extends State<ItsInput> {
  final _cardReader = ItsCardReader();
  Uint8List? _photo; // last captured card (bytes work on phone and web)

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onText);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    super.dispose();
  }

  // The box was cleared (e.g. after a save): the old card photo goes too
  void _onText() => setState(() {
        if (widget.controller.text.isEmpty) _photo = null;
      }); // also shows/hides the clear button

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
    final bytes = await photo.readAsBytes();
    if (!mounted) return;
    setState(() => _photo = bytes);

    final its = await _cardReader.readIts(photo.path);
    if (!mounted) return;
    if (its != null) {
      widget.controller.text = its;
      widget.onLookup(its);
    } else {
      messenger.showSnackBar(const SnackBar(
        content: Text('Card captured. Reading the ITS from the photo is coming soon - please type the ITS number.'),
      ));
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = widget.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: c,
                focusNode: widget.focusNode,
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
                  suffixIcon: c.text.isEmpty
                      ? null
                      : IconButton(tooltip: 'Clear', icon: const Icon(Icons.clear), onPressed: widget.onClear),
                ),
                onChanged: (v) {
                  widget.onEdited?.call();
                  if (v.length == 8) widget.onLookup(v); // look up as soon as the 8th digit is typed
                },
                onSubmitted: widget.onLookup,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 64,
              child: FilledButton(onPressed: () => widget.onLookup(c.text.trim()), child: const Icon(Icons.search)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _captureCard,
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Capture ITS card'),
        ),
        if (_photo != null) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(_photo!, height: 160, fit: BoxFit.cover),
          ),
          if (!ItsCardReader.isAvailable)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Automatic ITS reading (OCR) is coming soon.', style: theme.textTheme.bodySmall),
            ),
        ],
      ],
    );
  }
}
