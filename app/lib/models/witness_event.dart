import 'dart:convert';

/// Structured witness observations. A legacy summary is not proof of any
/// individual hearing or examination; absent structured evidence stays unknown.
class WitnessEvent {
  final String kind;
  final String status;
  final String date;
  final int? hearingId;
  final int? documentId;
  final String reason;

  const WitnessEvent({
    required this.kind,
    required this.status,
    required this.date,
    this.hearingId,
    this.documentId,
    this.reason = '',
  });

  static const options = <String, List<String>>{
    'attendance': ['present', 'absent', 'exempted', 'not_recorded'],
    'chief': ['not_started', 'partial', 'complete', 'not_applicable'],
    'cross': ['not_started', 'partial', 'complete', 'not_applicable'],
    'reexam': ['not_started', 'partial', 'complete', 'not_applicable'],
    'summons': ['issued', 'service_pending', 'served', 'failed', 'returned'],
    'disposition': ['active', 'cancelled', 'exempted'],
    'category': ['government', 'private', 'expert', 'other', 'unknown'],
  };

  static const kindLabels = <String, String>{
    'attendance': 'उपस्थिति', 'chief': 'मुख्य परीक्षा', 'cross': 'जिरह',
    'reexam': 'पुनः परीक्षा', 'summons': 'समन', 'disposition': 'साक्षी की स्थिति',
    'category': 'श्रेणी',
  };

  static const statusLabels = <String, String>{
    'present': 'उपस्थित', 'absent': 'अनुपस्थित', 'exempted': 'छूट',
    'not_recorded': 'दर्ज नहीं', 'not_started': 'शुरू नहीं', 'partial': 'आंशिक',
    'complete': 'पूर्ण', 'not_applicable': 'लागू नहीं', 'issued': 'जारी',
    'service_pending': 'तामील लंबित', 'served': 'तामील', 'failed': 'विफल',
    'returned': 'वापस', 'active': 'सक्रिय', 'cancelled': 'निरस्त',
    'government': 'सरकारी', 'private': 'निजी', 'expert': 'विशेषज्ञ',
    'other': 'अन्य', 'unknown': 'अज्ञात',
  };

  static bool requiresHearing(String kind) =>
      const ['attendance', 'chief', 'cross', 'reexam'].contains(kind);

  static const Map<String, List<String>> summonsTransitions = {
    'issued': ['service_pending', 'served', 'failed', 'returned'],
    'service_pending': ['served', 'failed', 'returned'],
    'served': ['returned', 'issued'],
    'failed': ['returned', 'issued'],
    'returned': ['issued'],
  };

  static bool canTransitionSummons(String? previous, String next) {
    if (!(options['summons']?.contains(next) ?? false)) return false;
    if (previous == null) return next == 'issued';
    return summonsTransitions[previous]?.contains(next) ?? false;
  }

  static bool validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && parsed.toIso8601String().substring(0, 10) == value;
  }

  void validate() {
    if (!(options[kind]?.contains(status) ?? false) ||
        !validDate(date) || reason.length > 2000 ||
        (hearingId != null && hearingId! <= 0) ||
        (documentId != null && documentId! <= 0) ||
        (requiresHearing(kind) != (hearingId != null)) ||
        (documentId != null && kind != 'summons') ||
        ((status == 'absent' || status == 'exempted' ||
            status == 'failed' || status == 'returned' || status == 'cancelled') &&
            reason.trim().isEmpty)) {
      throw const FormatException('अमान्य साक्षी विवरण या कारण अनुपलब्ध।');
    }
  }

  Map<String, Object?> toMap() => {
    'kind': kind, 'status': status, 'date': date, 'hearing_id': hearingId,
    'document_id': documentId, 'reason': reason,
  };

  factory WitnessEvent.fromMap(Map<String, dynamic> row) {
    if (row['kind'] is! String || row['status'] is! String ||
        row['date'] is! String || row['reason'] is! String ||
        (row['hearing_id'] != null && row['hearing_id'] is! int) ||
        (row['document_id'] != null && row['document_id'] is! int)) {
      throw const FormatException('साक्षी इतिहास अमान्य है।');
    }
    final event = WitnessEvent(kind: row['kind'] as String,
        status: row['status'] as String, date: row['date'] as String,
        hearingId: row['hearing_id'] as int?, documentId: row['document_id'] as int?,
        reason: row['reason'] as String);
    event.validate();
    return event;
  }

  static List<WitnessEvent> decode(Object? raw) {
    if (raw == null) return [];
    if (raw is! String || raw.length > 2000000) {
      throw const FormatException('साक्षी इतिहास अमान्य है।');
    }
    final value = jsonDecode(raw);
    if (value is! List) throw const FormatException('साक्षी इतिहास अमान्य है।');
    return value.map((row) {
      if (row is! Map) throw const FormatException('साक्षी इतिहास अमान्य है।');
      return WitnessEvent.fromMap(Map<String, dynamic>.from(row));
    }).toList();
  }

  static String encode(List<WitnessEvent> events) {
    for (final event in events) {
      event.validate();
    }
    final encoded = jsonEncode(events.map((e) => e.toMap()).toList());
    if (encoded.length > 2000000) {
      throw const FormatException('साक्षी इतिहास की आकार सीमा पूरी हो गई।');
    }
    return encoded;
  }

  static WitnessEvent? latest(List<WitnessEvent> events, String kind) {
    for (final event in events.reversed) {
      if (event.kind == kind) return event;
    }
    return null;
  }

  static String pendingState(List<WitnessEvent> events, {bool archived = false}) {
    if (archived) return 'excluded';
    final disposition = latest(events, 'disposition')?.status;
    if (disposition == 'cancelled' || disposition == 'exempted') return 'excluded';
    final states = ['chief', 'cross', 'reexam']
        .map((kind) => latest(events, kind)?.status).toList();
    if (states.any((s) => s == 'partial' || s == 'not_started')) return 'pending';
    if (states.any((s) => s == null)) return 'unknown';
    return 'complete';
  }

  /// Validate links without guessing or deriving hearing identity from dates.
  static void validateLinks(List<WitnessEvent> events, int caseId,
      Map<int, int> hearings, Map<int, int> documents) {
    for (final event in events) {
      if ((event.hearingId != null && hearings[event.hearingId] != caseId) ||
          (event.documentId != null && documents[event.documentId] != caseId)) {
        throw const FormatException('साक्षी इतिहास का मुकदमा लिंक अमान्य है।');
      }
    }
  }
}
