import 'smart_parser_core.dart';

/// Shared exact, role-local matching primitives. Never fuzzy-match a name,
/// PNO or address; missing evidence is not contradictory evidence.
abstract final class ParserPersonMatch {
  static String key(String raw) => SmartParserCore.digits(raw)
      .toLowerCase().replaceAll(RegExp(r'\s+'), '').trim();

  static int? ordinal(String raw) {
    final number = int.tryParse(SmartParserCore.digits(raw.trim()));
    return number != null && number > 0 && number <= 999999 ? number : null;
  }

  static bool contradicts(Map<String, String> a, Map<String, String> b,
      Iterable<String> fields) => fields.any((field) {
    final x = key(a[field] ?? ''), y = key(b[field] ?? '');
    return x.isNotEmpty && y.isNotEmpty && x != y;
  });

  static bool corroborates(Map<String, String> a, Map<String, String> b,
      Iterable<String> fields) => fields.any((field) {
    final x = key(a[field] ?? ''), y = key(b[field] ?? '');
    return x.isNotEmpty && x == y;
  });

  static Map<String, String> fillMissing(Map<String, String> existing,
      Map<String, String> incoming) => {
    ...incoming,
    for (final e in existing.entries)
      if (e.value.trim().isNotEmpty || !incoming.containsKey(e.key)) e.key: e.value,
  };
}
