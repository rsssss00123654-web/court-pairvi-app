/// Pure, offline parsing primitives shared by source-specific adapters.
/// Normalization is for matching labels only. Original names, evidence and
/// document text are never rewritten by fuzzy matching.
class SmartParserCore {
  static String digits(String value) => value.replaceAllMapped(
    RegExp(r'[०-९]'),
    (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0x0966 + 0x30),
  );

  static String label(String value) => value.toLowerCase()
      .replaceAll(RegExp(r'[\u200b-\u200d\u2060\ufeff]'), '')
      .replaceAll('\u00a0', ' ')
      .replaceAll(RegExp(r'\s+'), ' ').trim();

  static String comparisonKey(String value) => label(value)
      .replaceAll(RegExp(r'[ \t.\u0964]'), '');

  /// One edit (insertion/deletion/substitution) on generic labels only.
  /// Refuse short words and ambiguous matches; never apply to a field value.
  static bool nearLabel(String first, String second) {
    final a = comparisonKey(first).runes.toList();
    final b = comparisonKey(second).runes.toList();
    if (a.length < 5 || b.length < 5 || a.length > 48 || b.length > 48 ||
        (a.length - b.length).abs() > 1) return false;
    var i = 0, j = 0, edits = 0;
    while (i < a.length && j < b.length) {
      if (a[i] == b[j]) { i++; j++; continue; }
      if (++edits > 1) return false;
      if (a.length >= b.length) i++;
      if (b.length >= a.length) j++;
    }
    return edits + a.length - i + b.length - j <= 1;
  }

  static String? uniqueLabel(String raw, Map<String, String> dictionary) {
    final key = label(raw);
    if (dictionary.containsKey(key)) return dictionary[key];
    // Numeric/procedural identifiers are never fuzzy-matched.
    if (RegExp(r'[0-9०-९]').hasMatch(key) || key.length > 48) return null;
    final matches = <String>{};
    for (final entry in dictionary.entries) {
      if (!RegExp(r'[0-9०-९]').hasMatch(entry.key) &&
          nearLabel(key, entry.key)) matches.add(entry.value);
      if (matches.length > 1) return null;
    }
    return matches.singleOrNull;
  }

  static const months = <String, int>{
    'january':1, 'february':2, 'march':3, 'april':4, 'may':5, 'june':6,
    'july':7, 'august':8, 'september':9, 'october':10, 'november':11, 'december':12,
    'जनवरी':1, 'फरवरी':2, 'फ़रवरी':2, 'मार्च':3, 'अप्रैल':4, 'मई':5, 'जून':6,
    'जुलाई':7, 'अगस्त':8, 'सितंबर':9, 'सितम्बर':9, 'अक्टूबर':10,
    'नवंबर':11, 'नवम्बर':11, 'दिसंबर':12, 'दिसम्बर':12,
  };

  /// Short modern years are supported only by callers opting in to the
  /// explicit 2000–2049 policy. Older/ambiguous years require four digits.
  static DateTime? date(String input, {bool shortYear = false}) {
    final value = label(digits(input));
    final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    final numeric = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2}|\d{4})$').firstMatch(value);
    final named = RegExp(r'^(\d{1,2})(?:st|nd|rd|th)? ([a-z\u0900-\u097f]+) (\d{4})$').firstMatch(value);
    int? day, month, year;
    if (iso != null) {
      year = int.parse(iso[1]!); month = int.parse(iso[2]!); day = int.parse(iso[3]!);
    } else if (numeric != null) {
      day = int.parse(numeric[1]!); month = int.parse(numeric[2]!);
      year = int.parse(numeric[3]!);
      if (numeric[3]!.length == 2) {
        if (!shortYear || year > 49) return null;
        year += 2000;
      }
    } else if (named != null) {
      day = int.parse(named[1]!); month = months[named[2]!]; year = int.parse(named[3]!);
    }
    if (year == null || month == null || day == null ||
        year < 1900 || year > 2100 || month < 1 || month > 12 ||
        day < 1 || day > 31) return null;
    final result = DateTime(year, month, day);
    return result.year == year && result.month == month && result.day == day ? result : null;
  }

  static String? isoDate(String value, {bool shortYear = false}) =>
      date(value, shortYear: shortYear)?.toIso8601String().substring(0, 10);

  static String? caseNumber(String value) {
    final raw = digits(value).replaceAll(RegExp(r'\s+'), '');
    final match = RegExp(r'^(\d{1,12})(?:/(\d{2,4}))?$').firstMatch(raw);
    if (match == null || (int.tryParse(match[1]!) ?? 0) <= 0) return null;
    final year = match[2];
    if (year != null && year.length == 4 &&
        ((int.tryParse(year) ?? 0) < 1900 || (int.tryParse(year) ?? 0) > 2100)) return null;
    return raw;
  }

  /// Neither a completeness score nor a probability of OCR correctness.
  static bool complete(Iterable<String> expected, Map<String, String> fields) =>
      expected.every((key) => fields[key]?.trim().isNotEmpty == true);
}
