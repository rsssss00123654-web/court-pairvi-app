part of 'smart_parser_core.dart';

abstract final class _ParserDateEngine {
  static const months = <String, int>{
    'january':1, 'february':2, 'march':3, 'april':4, 'may':5, 'june':6,
    'july':7, 'august':8, 'september':9, 'october':10, 'november':11, 'december':12,
    'jan':1, 'feb':2, 'mar':3, 'apr':4, 'jun':6, 'jul':7, 'aug':8,
    'sep':9, 'sept':9, 'oct':10, 'nov':11, 'dec':12,
    'जनवरी':1, 'फरवरी':2, 'फ़रवरी':2, 'मार्च':3, 'अप्रैल':4, 'मई':5, 'जून':6,
    'जुलाई':7, 'अगस्त':8, 'सितंबर':9, 'सितम्बर':9, 'अक्टूबर':10,
    'नवंबर':11, 'नवम्बर':11, 'दिसंबर':12, 'दिसम्बर':12,
  };

  /// Short modern years are supported only by callers opting in to the
  /// explicit 2000–2049 policy. Older/ambiguous years require four digits.
  static DateTime? date(String input, {bool shortYear = false}) {
    final value = SmartParserCore.label(SmartParserCore.digits(input)).replaceAll('／', '/');
    final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    final numeric = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2}|\d{4})$').firstMatch(value);
    final named = RegExp(r'^(\d{1,2})(?:st|nd|rd|th)?[ -]+([a-z\u0900-\u097f]+)\.?[ -]+(\d{4})$').firstMatch(value);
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

}
