import 'witness_event.dart';
import 'case_register_tools.dart';

class WitnessOverview {
  final int id;
  final int caseId;
  final String name;
  final String phone;
  final String caseNumber;
  final String caseDate;
  final bool activeCase;
  final bool archived;
  final List<WitnessEvent> events;
  final List<int> offsets;
  final String testimonyDate;

  const WitnessOverview({required this.id, required this.caseId,
      required this.name, required this.caseNumber, required this.caseDate,
      required this.activeCase, required this.archived, required this.events,
      required this.offsets, required this.testimonyDate, this.phone = ''});

  bool get missingPhone => phone.trim().isEmpty;

  String get state => WitnessEvent.pendingState(events,
      archived: archived || !activeCase);

  bool matchesQuery(String query) {
    final normalized = query.trim().toLowerCase();
    return normalized.isEmpty ||
        '$name $caseNumber'.toLowerCase().contains(normalized);
  }

  factory WitnessOverview.fromMap(Map<String, Object?> row) {
    return WitnessOverview(id: row['id'] as int, caseId: row['case_id'] as int,
        name: row['name'] as String, phone: (row['phone'] ?? '').toString(),
        caseNumber: row['mukadma_no'] as String,
        caseDate: (row['next_date'] ?? '').toString(),
        activeCase: row['case_archived'] == null && row['case_deleted'] == null &&
            CaseRegisterTools.needsHearingReview(row['disposal_status']),
        archived: row['archived_at_utc'] != null,
        events: WitnessEvent.decode(row['event_history_json']),
        offsets: parseOffsets((row['reminder_offsets'] ?? '').toString()),
        testimonyDate: (row['testimony_date'] ?? '').toString());
  }

  static List<int> parseOffsets(String value) {
    if (value.isEmpty) return [];
    final offsets = value.split(',').map(int.parse).toList();
    if (offsets.length > 3 || offsets.toSet().length != offsets.length ||
        offsets.any((n) => n < 0 || n > 365)) {
      throw const FormatException('Invalid reminder offsets');
    }
    return offsets..sort((a, b) => b.compareTo(a));
  }

  /// Dedicated testimony date: the ordinary next case date is not evidence
  /// that a particular witness is scheduled to testify.
  bool get reminderEligible => (state == 'pending' || state == 'unknown') &&
      WitnessEvent.validDate(testimonyDate);

  static List<DateTime> reminderTimes(String date, List<int> offsets) {
    if (!WitnessEvent.validDate(date)) throw const FormatException('Invalid testimony date');
    final d = DateTime.parse(date);
    // 09:00 IST = 03:30 UTC, independent of device time zone.
    final base = DateTime.utc(d.year, d.month, d.day, 3, 30);
    return offsets.map((n) => base.subtract(Duration(days: n))).toList();
  }

  Map<int, WitnessEvent> get attendanceByHearing => {
    for (final event in events)
      if (event.kind == 'attendance') event.hearingId!: event,
  };

  static String csvCell(Object? value) {
    var text = (value ?? '').toString();
    // Prevent spreadsheet formula execution on user-controlled strings.
    if (RegExp(r'^\s*[=+\-@]').hasMatch(text) ||
        text.startsWith('\t') || text.startsWith('\r') || text.startsWith('\n')) {
      text = "'$text";
    }
    return '"${text.replaceAll('"', '""')}"';
  }

  static String _reportState(String value) => const {
    'pending': 'लंबित',
    'unknown': 'अज्ञात',
    'complete': 'पूर्ण',
    'excluded': 'गणना से बाहर',
  }[value] ?? 'अज्ञात';

  static String _reportStatus(String kind, String? value) {
    if (value == null) return 'दर्ज नहीं';
    if (kind == 'category' && value == 'unknown') return 'अज्ञात';
    return WitnessEvent.statusLabels[value] ?? 'अज्ञात';
  }

  static String _summonsHistory(List<WitnessEvent> events) {
    final entries = events.where((event) => event.kind == 'summons');
    if (entries.isEmpty) return 'दर्ज नहीं';
    return entries.map((event) {
      final status = _reportStatus('summons', event.status);
      final reason = event.reason.trim();
      return '${event.date}: $status${reason.isEmpty ? '' : ' - $reason'}';
    }).join(' | ');
  }

  static String report(List<WitnessOverview> rows) {
    final lines = <List<Object?>>[
      ['मुकदमा', 'साक्षी ID', 'साक्षी', 'श्रेणी', 'समग्र स्थिति',
        'उपस्थित सुनवाई', 'अनुपस्थित सुनवाई', 'छूट वाली सुनवाई',
        'उपस्थिति दर्ज नहीं', 'मुख्य परीक्षा', 'जिरह', 'पुनः परीक्षा',
        'समन की वर्तमान स्थिति', 'समन का पूरा इतिहास', 'गवाही तारीख'],
      for (final row in rows)
        [
          row.caseNumber,
          row.id,
          row.name,
          _reportStatus('category', WitnessEvent.latest(row.events, 'category')?.status),
          _reportState(row.state),
          row.attendanceByHearing.values.where((event) => event.status == 'present').length,
          row.attendanceByHearing.values.where((event) => event.status == 'absent').length,
          row.attendanceByHearing.values.where((event) => event.status == 'exempted').length,
          row.attendanceByHearing.values.where((event) => event.status == 'not_recorded').length,
          _reportStatus('chief', WitnessEvent.latest(row.events, 'chief')?.status),
          _reportStatus('cross', WitnessEvent.latest(row.events, 'cross')?.status),
          _reportStatus('reexam', WitnessEvent.latest(row.events, 'reexam')?.status),
          _reportStatus('summons', WitnessEvent.latest(row.events, 'summons')?.status),
          _summonsHistory(row.events),
          row.testimonyDate,
        ],
    ];
    return lines.map((line) => line.map(csvCell).join(',')).join('\r\n');
  }
}
