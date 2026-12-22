part of 'smart_parser_core.dart';

abstract final class _ParserNumberEngine {
  static String? cnr(String raw) {
    final value = SmartParserCore.digits(raw).replaceAll(RegExp(r'\s+'), '').toUpperCase();
    return RegExp(r'^[A-Z]{4}\d{12}$').hasMatch(value) ? value : null;
  }

  /// Leading zeroes are presentation only for an exact numeric serial.
  /// Do not infer a missing or abbreviated year.
  static String? canonicalNumber(String raw) {
    final number = caseNumber(raw);
    if (number == null) return null;
    final parts = number.split('/');
    return int.parse(parts.first).toString() +
        (parts.length == 2 ? '/${parts.last}' : '');
  }

  static String? caseNumber(String value) {
    final raw = SmartParserCore.digits(value).replaceAll('／', '/').replaceAll(RegExp(r'\s+'), '');
    final match = RegExp(r'^(\d{1,12})(?:/(\d{2}|\d{4}))?$').firstMatch(raw);
    if (match == null || (int.tryParse(match[1]!) ?? 0) <= 0) return null;
    final year = match[2];
    if (year != null && year.length == 4 &&
        ((int.tryParse(year) ?? 0) < 1900 || (int.tryParse(year) ?? 0) > 2100)) return null;
    return raw;
  }


}
