import 'universal_parser_labels.dart';
part 'parser_date_engine.dart';
part 'parser_number_engine.dart';

/// Pure, offline parsing primitives shared by source-specific adapters.
/// Normalization is for matching labels only. Original names, evidence and
/// document text are never rewritten by fuzzy matching.
class SmartParserCore {
  static const digitAlphabets = ['०१२३४५६७८९', '٠١٢٣٤٥٦٧٨٩',
    '۰۱۲۳۴۵۶۷۸۹', '０１２３４５６７８９'];
  static String digits(String value) => value.replaceAllMapped(
    RegExp(r'[०-९٠-٩۰-۹０-９]'),
    (m) {
      final code = m[0]!.codeUnitAt(0);
      final zero = code >= 0xFF10 ? 0xFF10 :
          code >= 0x0966 ? 0x0966 :
          code >= 0x06F0 ? 0x06F0 : 0x0660;
      return String.fromCharCode(code - zero + 0x30);
    },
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
      if (a.length == b.length && i + 1 < a.length && j + 1 < b.length &&
          a[i] == b[j + 1] && a[i + 1] == b[j]) {
        i += 2;
        j += 2;
        continue;
      }
      if (a.length >= b.length) i++;
      if (b.length >= a.length) j++;
    }
    return edits + a.length - i + b.length - j <= 1;
  }

  static String? uniqueLabel(String raw, Map<String, String> dictionary) {
    final key = label(raw);
    if (dictionary.containsKey(key)) return dictionary[key];
    // Numeric/procedural identifiers are never fuzzy-matched.
    if (RegExp(r'[0-9]').hasMatch(digits(key)) || key.length > 48) return null;
    final matches = <String>{};
    for (final entry in dictionary.entries) {
      if (!RegExp(r'[0-9]').hasMatch(digits(entry.key)) &&
          nearLabel(key, entry.key)) matches.add(entry.value);
      if (matches.length > 1) return null;
    }
    return matches.singleOrNull;
  }

  static const months = _ParserDateEngine.months;
  static DateTime? date(String input, {bool shortYear = false}) =>
      _ParserDateEngine.date(input, shortYear: shortYear);
  static String? isoDate(String value, {bool shortYear = false}) =>
      _ParserDateEngine.isoDate(value, shortYear: shortYear);
  static String? cnr(String raw) => _ParserNumberEngine.cnr(raw);
  static String? canonicalNumber(String raw) => _ParserNumberEngine.canonicalNumber(raw);
  static String? caseNumber(String value) => _ParserNumberEngine.caseNumber(value);

  /// Exact generic header registry for positioned court tables shared by the
  /// layout and text parsers. Never fuzzy-match cell contents.
  static const tableHeaders = <String,String>{
    ...UniversalParserLabels.commonFields,
    'अपराध संख्या':'crime_no', 'मुअसं':'crime_no', 'मु.अ.सं.':'crime_no',
    'fir no':'crime_no', 'crime no':'crime_no',
    'मुकदमा संख्या':'case_no', 'वाद संख्या':'case_no', 'case no':'case_no',
    'अपील संख्या':'appeal_no', 'अपील नंबर':'appeal_no', 'appeal no':'appeal_no',
    'धारा':'sections', 'sections':'sections', 'section':'sections',
    'न्यायालय':'court_name', 'न्यायालय का नाम':'court_name', 'court name':'court_name',
    'तारीख पेशी':'next_date', 'पेशी तिथि':'next_date', 'अग्रिम तिथि':'next_date',
    'नियत तिथि':'next_date', 'hearing date':'next_date',
    'अभियुक्त का नाम':'accused_name', 'accused name':'accused_name',
    'जमानतदार का नाम':'surety_name', 'surety name':'surety_name',
    'आवेदक का नाम':'applicant_name', 'प्रार्थी का नाम':'applicant_name',
    'applicant name':'applicant_name', 'साक्षी का नाम':'recipient_name',
    'गवाह का नाम':'recipient_name', 'witness name':'recipient_name',
    'पिता का नाम':'father_name', 'father name':'father_name',
    'पता':'address','address':'address',
    'विपक्षी का नाम':'opponent_name','विपक्षी का पता':'opponent_address',
    'वाहन संख्या':'vehicle_no','वाहन नंबर':'vehicle_no','vehicle no':'vehicle_no',
  };
  static String? tableField(String header) => tableHeaders[label(header)];

  static bool validTableValue(String key, String value) {
    if (value.isEmpty || value.length > 500 || tableField(value) != null) return false;
    if (const {'case_no','crime_no','appeal_no'}.contains(key)) return caseNumber(value) != null;
    if (key == 'next_date') return date(value, shortYear: true) != null;
    if (key == 'sections') return RegExp(r'[0-9]').hasMatch(digits(value));
    if (const {'applicant_name','accused_name','surety_name','recipient_name','father_name','opponent_name'}.contains(key)) {
      return RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097f .]+$').hasMatch(value) &&
          value.length <= 120;
    }
    if (key == 'vehicle_no') return RegExp(r'^[A-Z]{2}\s*\d{1,2}\s*[A-Z]{0,3}\s*\d{1,4}$',
        caseSensitive: false).hasMatch(digits(value));
    return true;
  }

  /// Neither a completeness score nor a probability of OCR correctness.
  static bool complete(Iterable<String> expected, Map<String, String> fields) =>
      expected.every((key) => fields[key]?.trim().isNotEmpty == true);
}
