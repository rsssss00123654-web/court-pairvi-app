import 'case_model.dart';
import '../utils/smart_parser_core.dart';

/// Bounded bulk edits intentionally exclude identity, court, hearing dates,
/// disposal and witness records, which have their own lifecycle operations.
class CaseRegisterTools {
  static bool validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final date = DateTime.tryParse(value);
    return date != null && date.toIso8601String().substring(0, 10) == value;
  }

  static bool validYear(int? year) => year != null && year >= 1900 && year <= 2100;
  static const disposedStatuses={'सज़ा (Conviction)','दोषमुक्ति (Acquittal)','अन्य निस्तारण'};
  // Unknown outcomes stay unknown in reports. Their explicit dates still
  // need attention; do not quietly hide upcoming court work.
  static bool needsHearingReview(Object? status) =>
      !disposedStatuses.contains((status??'').toString().trim());
  static String hearingReviewSql([String prefix='']) =>
      "COALESCE(TRIM(${prefix}disposal_status),'') NOT IN ('सज़ा (Conviction)','दोषमुक्ति (Acquittal)','अन्य निस्तारण')";
  static bool validPartialIdentity({required String thana,required String crimeNo,
      required int? year,required String cnr}) {
    if (SmartParserCore.cnr(cnr) != null) return true;
    final number = SmartParserCore.caseNumber(crimeNo);
    return thana.trim().isNotEmpty && validYear(year) && number != null &&
        (!number.contains('/') || number.endsWith('/$year'));
  }

  static List<String> missingFields(CaseModel item) => [
    if (item.thana.trim().isEmpty) 'थाना',
    if (item.mukadmaNo.trim().isEmpty) 'मुकदमा संख्या',
    if (item.crimeNo.trim().isEmpty) 'अपराध संख्या',
    if (!validYear(item.year)) 'वर्ष',
    if (item.sections.trim().isEmpty) 'धारा',
    if (item.parties.trim().isEmpty || item.parties.trim() == 'राज्य बनाम अज्ञात') 'पक्षकार',
    if (item.courtName.trim().isEmpty || item.courtName == 'अन्य (मैन्युअल लिखें)') 'न्यायालय',
    if (item.caseStage.trim().isEmpty) 'केस स्टेज',
    if (item.fileCategory.trim().isEmpty) 'फाइल श्रेणी',
    if (item.custodyStatus.trim().isEmpty) 'अभियुक्त की स्थिति',
    if (item.summonStatus.trim().isEmpty) 'समन स्थिति',
    if (item.disposalStatus.trim().isEmpty) 'निस्तारण स्थिति',
    if (!validDate(item.nextDate) && needsHearingReview(item.disposalStatus)) 'अग्रिम तिथि',
    if (item.cnrNo.trim().isEmpty) 'CNR (वैकल्पिक)',
  ];

  static const maxBulk = 200;

  static bool canBulkDelete(CaseModel item) =>
      (item.id ?? 0) > 0 && item.archivedAtUtc == null && item.deletedAtUtc == null;

  /// Reject a stale snapshot, including changes to the case identity,
  /// hearing date, status or other saved case fields.
  static bool matchesBulkDeleteSnapshot(CaseModel expected, CaseModel current) {
    if (!canBulkDelete(expected) || !canBulkDelete(current)) return false;
    final a = expected.toMap(), b = current.toMap();
    return a.length == b.length && a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
  }
  static String fieldValue(CaseModel item, String field) {
    switch (field) {
      case 'file_category': return item.fileCategory;
      case 'suchna_tag': return item.suchnaTag;
      default: throw ArgumentError('असमर्थित समूह बदलाव');
    }
  }
}
