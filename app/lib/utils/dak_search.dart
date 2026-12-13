/// Search normalization only; never used to merge records.
class DakSearch {
  static String normalize(String text) {
    var value = text.trim().toLowerCase();
    for (var i = 0; i < 10; i++) {
      value = value.replaceAll('०१२३४५६७८९'[i], '$i');
    }
    return value.replaceAll(RegExp(r'[\s\u200b\u200c\u200d]+'), '');
  }

  /// Input expression is a trusted constant; user values are bound separately.
  static String sqlNormalize(String expression) {
    var result = 'lower($expression)';
    for (final space in [' ', '\u200b', '\u200c', '\u200d']) {
      result = "replace($result, '$space', '')";
    }
    for (final code in [9, 10, 13]) {
      result = "replace($result, char($code), '')";
    }
    for (var i = 0; i < 10; i++) {
      final digit = '०१२३४५६७८९'[i];
      result = "replace($result, '$digit', '$i')";
    }
    return result;
  }
}
