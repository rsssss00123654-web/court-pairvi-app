/// Additional CSV-only marker preserves exact apostrophes on round-trip while
/// keeping legacy files readable. It adds no database column. Spreadsheet
/// consumers still receive all existing columns, in their original order.
class RegisterCsvCodec {
  static const markerHeader = '__pairvi_csv_v1';
  static const markerValue = 'apostrophe-escaped';
  static bool _formulaRisk(String value) =>
      RegExp(r'^[\s\x00-\x1f\ufeff]*[=+@-]').hasMatch(value) ||
      RegExp(r'^[\t\r\n]').hasMatch(value);
  /// For report CSVs that are not imported using this codec's marker.
  static String spreadsheetValue(Object? value) {
    final text = value?.toString() ?? '';
    return _formulaRisk(text) ? "'$text" : text;
  }
  static bool _needsEscape(String value) => value.startsWith("'") || _formulaRisk(value);
  static String encode(Object? value) {
    final text = value?.toString() ?? '';
    return _needsEscape(text) ? "'$text" : text;
  }
  static String decode(String value) => value.startsWith("'") &&
      _needsEscape(value.substring(1)) ? value.substring(1) : value;
  static List<List<String>> decodeRows(Iterable<List<String>> input) {
    final result = <List<String>>[];
    var marked = false;
    for (final row in input) {
      if (result.isEmpty) marked = row.isNotEmpty && row.last == markerHeader;
      if (marked && row.isNotEmpty &&
          (result.isEmpty || row.last == markerValue)) {
        result.add([for (final value in row.take(row.length - 1))
          result.isEmpty ? value : decode(value)]);
      } else {
        result.add(row);
      }
    }
    return result;
  }
}
