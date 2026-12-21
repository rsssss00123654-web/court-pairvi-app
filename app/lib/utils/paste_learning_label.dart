/// Guards only explicitly selected input labels. No raw document, recognized
/// value, person or record identifier belongs in a learned alias.
abstract final class PasteLearningLabel {
  static final _letters = RegExp(r'[\p{L}]', unicode: true);
  static final _shape = RegExp(r'^[\p{L}\p{M} .()/_–—\-॰०]+$', unicode: true);
  static final _words = RegExp(r'\s+');

  static bool canLearn(String label, {required String value}) {
    // A line delimiter or invisible formatting mark may hide pasted data.
    if (RegExp(r'[\r\n\t\u200B-\u200F\u2028-\u202E\u2066-\u2069]')
        .hasMatch(label)) {
      return false;
    }
    final plain = label.trim();
    if (plain.length < 2 ||
        plain.length > 48 ||
        plain.split(_words).length > 6 ||
        !_shape.hasMatch(plain) ||
        _letters.allMatches(plain).length < 2) {
      return false;
    }
    // The Devanagari zero is allowed only in abbreviation-style labels,
    // never in a numeric token. Digits in other scripts are not allowed.
    if (RegExp(r'(?:^|[ ./(_-])०').hasMatch(plain)) return false;
    final labelKey = _comparable(plain);
    final valueKey = _comparable(value);
    return valueKey.isNotEmpty && labelKey != valueKey;
  }

  static String _comparable(String text) => text.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true),
    '',
  );
}
