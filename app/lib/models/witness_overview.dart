import 'witness_event.dart';

class WitnessOverview {
  final int id;
  final int caseId;
  final String name;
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
      required this.offsets, required this.testimonyDate});

  String get state => WitnessEvent.pendingState(events,
      archived: archived || !activeCase);

  factory WitnessOverview.fromMap(Map<String, Object?> row) {
    return WitnessOverview(id: row['id'] as int, caseId: row['case_id'] as int,
        name: row['name'] as String, caseNumber: row['mukadma_no'] as String,
        caseDate: (row['next_date'] ?? '').toString(),
        activeCase: row['case_archived'] == null && row['case_deleted'] == null &&
            row['disposal_status'] == 'लंबित',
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

  static String report(List<WitnessOverview> rows) {
    final lines = <List<Object?>>[
      ['मुकदमा', 'साक्षी ID', 'साक्षी', 'स्थिति', 'उपस्थित', 'अनुपस्थित',
        'मुख्य परीक्षा', 'जिरह', 'पुनः परीक्षा', 'समन', 'गवाही तारीख'],
      for (final row in rows)
        [row.caseNumber, row.id, row.name, row.state,
          row.attendanceByHearing.values.where((e) => e.status == 'present').length,
          row.attendanceByHearing.values.where((e) => e.status == 'absent').length,
          WitnessEvent.latest(row.events, 'chief')?.status ?? 'unknown',
          WitnessEvent.latest(row.events, 'cross')?.status ?? 'unknown',
          WitnessEvent.latest(row.events, 'reexam')?.status ?? 'unknown',
          WitnessEvent.latest(row.events, 'summons')?.status ?? 'unknown',
          row.testimonyDate],
    ];
    return lines.map((line) => line.map(csvCell).join(',')).join('\r\n');
  }
}
