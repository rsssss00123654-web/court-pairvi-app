part of 'dak_ocr_parser.dart';

abstract final class _DakFieldPolicy {
  static String? normalizeField(String key, String raw) => _normalize(key, raw);

  // A High Court letterhead identifies its category, not necessarily the
  // local court through which the correspondence was received.
  static final _highCourtHeading = RegExp(
    r'^(?:(?:माननीय|अति\s*आवश्यक)\s+)*उच्च\s*न्यायालय|^\s*(?:in\s+the\s+)?(?:hon[\x27’]?ble\s+)?high\s+court\b',
    caseSensitive: false,
  );

  static String? _normalize(String key, String raw) {
    final value = raw.trim();
    final maxLength = DakRecord.personFieldKeys.contains(key) ||
        key == 'document_details' ? DakRecord.fieldValueLimit(key) : 500;
    if (value.isEmpty ||
        value.length > maxLength ||
        const {
          '-',
          '—',
          'null',
          'unknown',
          'n/a',
          'अज्ञात',
        }.contains(value.toLowerCase())) {
      return null;
    }
    if (key == 'witness_phone') return DakPersonIdentity.witnessPhone(value);
    if (key == 'next_date') {
      final explicit = value.replaceFirst(
          RegExp(r'\s+(?:को\s+)?(?:नियत|निर्धारित|मुक़र्रर)\s+है[।.]?$|\s+को\s+है[।.]?$'),
          '').trim();
      final date = SmartParserCore.isoDate(explicit, shortYear: true);
      return date != null && DakRecord.validDate(date) ? date : null;
    }
    if (key == 'crime_no' || key == 'case_no') {
      return SmartParserCore.caseNumber(value);
    }
    final digits = PrintedOcrParser.digits(value);
    if (key == 'sections' &&
        (!RegExp(r'\d').hasMatch(digits) ||
          RegExp(r'(?:^|[\s,;])(?:आवेदक|प्रार्थी|अभियुक्त|निवासी|पता|साक्षी|विपक्षी|न्यायालय|तारीख\s*पेशी)(?:[\s:：,]|$)').hasMatch(value) ||
          RegExp(r'^\d{1,4}[-/.]\d{1,2}[-/.]\d{1,4}$').hasMatch(digits))) {
      return null;
    }
    if (key == 'court_name' &&
        RegExp(r'^[\d\s/.-]+$').hasMatch(digits)) return null;
    return value;
  }

  // The procedural provision naming a 173(4) petition is not the
  // substantive offence section.
  static bool _procedural1734(DakCategory? category, String key, String value) =>
      category == DakCategory.application1734 && key == 'sections' &&
      RegExp(r'^173\s*\(\s*4\s*\)(?:\s*(?:BNSS|बीएनएसएस|भारतीय नागरिक सुरक्षा संहिता))?(?:\s*(?:प्रार्थना\s*पत्र|आवेदन))?\s*[।.]?$',
        caseSensitive: false).hasMatch(PrintedOcrParser.digits(value.trim()));

  static bool _bailHeadingSection(DakCategory? category, String key, String evidence, String text) {
    if (category != DakCategory.anticipatoryBail || key != 'sections') return false;
    return text.split('\n').take(5).any((line) =>
      line.contains(evidence.trim()) &&
      RegExp(r'अग्रिम\s*जमानत|anticipatory\s+bail', caseSensitive: false).hasMatch(line) &&
      RegExp(r'(?:धारा|section)\s*(?:482|438)(?:\s|$|[.,])', caseSensitive: false)
          .hasMatch(PrintedOcrParser.digits(line)));
  }

}
