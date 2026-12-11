/// The document fingerprint identifies the input without exposing its path.
class OcrSourceSelection {
  const OcrSourceSelection({
    required this.document,
    required this.page,
    required this.line,
    required this.confirmedAt,
    required this.accepted,
    this.previous = '',
    this.continuation,
  });

  final String document;
  final int page;
  final int line;
  final DateTime confirmedAt;
  final Map<String, String> accepted;
  final String previous;
  final Map<String, Object>? continuation;

  static OcrSourceSelection? fromDraft(Object? value) {
    if (value is! Map) return null;
    final document = value['document'];
    final page = value['page'];
    final line = value['line'];
    final time = DateTime.tryParse(value['confirmed_at']?.toString() ?? '');
    final accepted = value['accepted'];
    if (document is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(document) ||
        page is! int ||
        page < 1 ||
        page > 20 ||
        line is! int ||
        line < 1 ||
        time == null ||
        accepted is! Map ||
        accepted.isEmpty ||
        accepted.length > 8 ||
        accepted.entries.any((e) => e.key is! String || e.value is! String)) {
      return null;
    }
    final next = value['continuation'];
    final nextDocument = next is Map ? next['document'] : null;
    final nextPage = next is Map ? next['page'] : null;
    final nextLine = next is Map ? next['line'] : null;
    return OcrSourceSelection(
      continuation:
          nextDocument is String &&
              RegExp(r'^[a-f0-9]{64}$').hasMatch(nextDocument) &&
              nextPage is int &&
              nextPage >= 1 &&
              nextPage <= 20 &&
              nextLine is int &&
              nextLine > 0
          ? {'document': nextDocument, 'page': nextPage, 'line': nextLine}
          : null,
      document: document,
      page: page,
      line: line,
      confirmedAt: time.toUtc(),
      accepted: Map<String, String>.from(accepted),
      previous: value['previous'] is String ? value['previous'] as String : '',
    );
  }

  Map<String, Object> toDraft() => {
    'document': document,
    'page': page,
    'line': line,
    'confirmed_at': confirmedAt.toUtc().toIso8601String(),
    'accepted': accepted,
    'previous': previous,
    if (continuation != null) 'continuation': continuation!,
  };
}

class OcrFieldAudit {
  OcrFieldAudit(this.field, this.source, this.saved, {this.personRow});

  static const legalDocumentFields = {
    'order_no',
    'order_date',
    'order_text',
    'summons_no',
    'summons_date',
    'summons',
    'warrant_no',
    'warrant_date',
    'warrant',
    'service_date',
  };

  static const caseColumns = {
    'case_no': 'mukadma_no',
    'crime_no': 'crime_no',
    'year': 'year',
    'cnr': 'cnr_no',
    'thana': 'thana',
    'sections': 'sections',
    'parties': 'parties',
    'officer': 'prosecution_officer',
    'chargesheet_date': 'chargesheet_date',
    'cognizance_date': 'cognizance_date',
    'charge_date': 'charge_frame_date',
    'chief_exam': 'chief_exam',
    'cross_exam': 'cross_exam',
    're_exam': 're_exam',
    'remaining_witnesses': 'remaining_witnesses',
    'next_action': 'next_action',
    'remarks': 'remarks',
    'disposal_note': 'disposal_note',
    'court': 'court_name',
    'stage': 'case_stage',
    'file_category': 'file_category',
    'next_date': 'next_date',
  };

  final String field;
  final OcrSourceSelection source;
  final Map<String, String> saved;
  final int? personRow;

  bool get corrected =>
      source.accepted.entries.any((entry) => saved[entry.key] != entry.value);

  Map<String, Object> toAudit({
    String? correctionReason,
    String? previousValue,
  }) => {
    ...source.toDraft(),
    if (previousValue != null) 'previous': previousValue,
    'field': field,
    if (personRow != null) 'person_row': personRow!,
    'saved': saved,
    if (corrected && correctionReason != null) 'reason': correctionReason,
  };
}
