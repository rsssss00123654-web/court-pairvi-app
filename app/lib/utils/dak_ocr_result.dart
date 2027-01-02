part of 'dak_ocr_parser.dart';

/// A proposal for one source page, never a saved record. A page is deliberately
/// not joined to the next page: the operator decides which pages are one letter.
class DakOcrResult {
  DakOcrResult({
    required this.rawText,
    required this.page,
    required this.category,
    required Iterable<DakCategory> categories,
    required Map<String, String> fields,
    required Map<String, String> evidence,
    required Iterable<String> warnings,
    Iterable<String> conflictedFields = const [],
    this.readings = const [],
    this.sourceDocument,
    this.requiresDocumentSplit = false,
  }) : categories = List.unmodifiable(categories),
       fields = Map.unmodifiable(fields),
       evidence = Map.unmodifiable(evidence),
       conflictedFields = Set.unmodifiable(conflictedFields),
       warnings = List.unmodifiable(warnings);

  final String rawText;
  final List<String> readings;
  final int page;
  final String? sourceDocument;
  final DakCategory? category;
  final List<DakCategory> categories;
  final Map<String, String> fields;
  final Map<String, String> evidence;
  final List<String> warnings;
  final Set<String> conflictedFields;
  final bool requiresDocumentSplit;
  bool get needsCategoryReview => category == null;
  /// Evidence quality, not a probability of OCR correctness.
  String fieldReview(String key) => conflictedFields.contains(key) ? 'conflict' :
      fields.containsKey(key) && evidence[key]?.trim().isNotEmpty == true
          ? 'source_evidence' : 'missing';

  /// Heuristic evidence points (not percentages). An exact scalar/date/role
  /// anchor is stronger than a candidate reconstructed from a text block.
  /// A conflict always has zero usable evidence, even if other engines agree.
  int fieldEvidencePoints(String key) {
    if (fieldReview(key) != 'source_evidence') return 0;
    final quote = evidence[key]!, value = fields[key]!;
    if (key == 'next_date') return DakOcrParser.hasHearingDateRole(quote, expectedDate: value) ? 80 : 30;
    if (const {'applicant_name','recipient_name','father_name','opponent_name','accused_name','surety_name'}.contains(key)) {
      return DakOcrParser.hasFieldRole(key, value, quote) ? 80 : 40;
    }
    final direct = SmartParserCore.label(SmartParserCore.digits(quote))
        .contains(SmartParserCore.label(SmartParserCore.digits(value)));
    return direct ? 70 : 40;
  }

  Set<String> get expectedReviewKeys {
    final type = category;
    if (type == null) return const {};
    return switch (type) {
      DakCategory.application1734 => {'applicant_name','opponent_name'},
      DakCategory.highCourt => {'court_name','appeal_no','parties','next_date'},
      DakCategory.mediation => {'recipient_name','next_date'},
      DakCategory.suretyVerification => {'court_name','crime_no','sections','accused_name','surety_name','next_date'},
      DakCategory.witnessSummons => {'court_name','recipient_name','case_no','next_date'},
      DakCategory.surrenderApplication || DakCategory.anticipatoryBail => {'court_name','applicant_name','next_date'},
      DakCategory.surrenderNotice => {'court_name','accused_name','next_date'},
      DakCategory.vehicleRelease => {'subject','court_name','vehicle_no','applicant_name'},
      DakCategory.other => switch (DakRecord.letterSubjectType(fields['subject'] ?? '')) {
        DakRecord.nbwType || DakRecord.bwType || DakRecord.arrestType ||
        DakRecord.accusedSummonsType => {'subject','court_name','accused_name','next_date'},
        DakRecord.mobileApplicationType => {'subject','court_name','applicant_name','document_details'},
        DakRecord.decisionType => {'subject','court_name','case_no','document_details'},
        _ => {'subject','court_name','recipient_name','next_date'},
      },
    };
  }

  Set<String> get missingReviewKeys =>
      expectedReviewKeys.where((key) => fieldReview(key) != 'source_evidence').toSet();
  Set<String> get weakReviewKeys => expectedReviewKeys.where((key) =>
      fieldReview(key) == 'source_evidence' && fieldEvidencePoints(key) < 60).toSet();
  bool get needsFieldReview => needsCategoryReview || requiresDocumentSplit ||
      conflictedFields.isNotEmpty || missingReviewKeys.isNotEmpty || weakReviewKeys.isNotEmpty;
}
