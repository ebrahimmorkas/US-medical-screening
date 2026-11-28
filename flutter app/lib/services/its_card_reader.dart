/// Reads the ITS number from a photo of an ITS card.
///
/// OCR is not implemented yet: this always returns null and the user types the ITS instead.
/// To add it later (e.g. google_mlkit_text_recognition), read the text from [imagePath]
/// and return the first 8-digit number found; the Manual tab will then look it up automatically.
class ItsCardReader {
  static const isAvailable = false;

  static final _its = RegExp(r'(?<!\d)\d{8}(?!\d)');

  Future<String?> readIts(String imagePath) async => null;

  /// Picks the ITS number out of OCR text (exposed for the future implementation and tests).
  static String? extractIts(String text) => _its.firstMatch(text)?.group(0);
}
