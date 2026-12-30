import 'case_identity.dart';
import 'smart_parser_core.dart';

/// Shared identity policy for provider fusion and local OCR field recovery.
/// A common FIR alone can describe several independent court proceedings.
class CaseExtractionIdentity {
  static bool matches(String Function(String) a, String Function(String) b) {
    const fields = ['cnr', 'case_no', 'court', 'crime_no', 'year', 'thana'];
    String normalized(String value) => CaseIdentity.normalize(value);
    for (final key in fields) {
      if (a(key).trim().isNotEmpty && b(key).trim().isNotEmpty &&
          normalized(a(key)) != normalized(b(key))) return false;
    }
    final cnr = SmartParserCore.cnr(a('cnr'));
    if (cnr != null && cnr == SmartParserCore.cnr(b('cnr'))) return true;
    if (fields.skip(1).any((key) => a(key).trim().isEmpty || b(key).trim().isEmpty)) return false;
    Map<String, Object?> row(String Function(String) value) => {
      'cnr_no': value('cnr'), 'mukadma_no': value('case_no'),
      'court_name': value('court'), 'crime_no': value('crime_no'),
      'year': value('year'), 'thana': value('thana'),
    };
    return CaseIdentity.matches(row(a), row(b));
  }
}
