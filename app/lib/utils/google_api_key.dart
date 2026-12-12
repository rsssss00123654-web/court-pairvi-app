/// Google credentials are opaque values. New auth keys and older API keys do
/// not share a fixed prefix, alphabet or length. Only HTTP-header safety is
/// checked locally; acceptance is established by an explicit provider request.
class GoogleApiKey {
  static const maxLength = 4096;

  static final _outerCopyMarks = RegExp(
    r'^[\s\u200B\u200C\u200D\u2060\uFEFF]+|[\s\u200B\u200C\u200D\u2060\uFEFF]+$',
  );

  /// Remove only boundary whitespace and invisible clipboard marks. Never
  /// repair internal characters: doing so could change the credential.
  static String normalize(String value) =>
      value.trim().replaceAll(_outerCopyMarks, '');

  static bool valid(String value) {
    final key = normalize(value);
    return key.isNotEmpty &&
        key.length <= maxLength &&
        key.codeUnits.every((unit) => unit >= 0x21 && unit <= 0x7e);
  }
}
