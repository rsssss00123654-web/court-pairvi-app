import 'witness_event.dart';

/// One row per witness, never a case-wide summons flag.
class PendingSummonsRow {
  final int witnessId;
  final int caseId;
  final String thana;
  final String crimeNo;
  final String sections;
  final String parties;
  final String courtName;
  final String witnessName;
  final String phone;
  final String fileCategory;
  final String nextDate;
  final bool legacy;

  const PendingSummonsRow({required this.witnessId, required this.caseId,
      required this.thana, required this.crimeNo, required this.sections,
      required this.parties, required this.courtName, required this.witnessName,
      required this.fileCategory, required this.nextDate, required this.legacy, this.phone = ''});

  static const headers = ['क्रम संख्या', 'अपराध संख्या', 'धारा', 'बनाम',
    'न्यायालय का नाम', 'साक्षी का नाम', 'फाइल श्रेणी', 'अग्रिम तिथि'];

  /// IST calendar date, independent of device-local time zone.
  static String istDate(DateTime now, {int days = 0}) =>
      now.toUtc().add(Duration(hours: 5, minutes: 30, days: days))
          .toIso8601String().substring(0, 10);

  static bool isPending(List<WitnessEvent> events, String legacyStatus,
      String legacyExam, String today) {
    final state = WitnessEvent.pendingState(events);
    if (state == 'excluded' || state == 'complete') return false;
    final latest = WitnessEvent.latest(events, 'summons');
    if (latest != null) {
      // A failed service attempt is still outstanding until returned or served.
      return latest.date.compareTo(today) <= 0 &&
          const ['issued', 'service_pending', 'failed'].contains(latest.status);
    }
    // Explicit old witness-level "issued" is accepted, not generic "pending",
    // a warrant or a case-level summons status. No synthetic history is made.
    return legacyStatus == 'समन जारी' && legacyExam != 'परीक्षित';
  }

  static PendingSummonsRow? fromMap(Map<String, Object?> row, String today) {
    final events = WitnessEvent.decode(row['event_history_json']);
    if (!isPending(events, (row['summon_status'] ?? '').toString(),
        (row['exam_status'] ?? '').toString(), today)) {
      return null;
    }
    String text(String key) => (row[key] ?? '').toString().trim();
    return PendingSummonsRow(witnessId: row['witness_id'] as int,
        caseId: row['case_id'] as int, thana: text('thana'), crimeNo: text('crime_no'),
        sections: text('sections'), parties: text('parties'), courtName: text('court_name'),
        witnessName: text('witness_name'), phone: text('phone'), fileCategory: text('file_category'),
        nextDate: text('next_date'), legacy: WitnessEvent.latest(events, 'summons') == null);
  }

  List<String> cells(int serial) => [
    '$serial', crimeNo, sections, parties, courtName, witnessName, fileCategory,
    WitnessEvent.validDate(nextDate) ? '${nextDate.substring(8,10)}-${nextDate.substring(5,7)}-${nextDate.substring(0,4)}' : nextDate,
  ];
}
