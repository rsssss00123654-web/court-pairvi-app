import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/witness_overview.dart';
import 'package:court_pairvi_register/models/witness_event.dart';

void main() {
  test('reminder offsets are bounded, unique and sorted', () {
    expect(WitnessOverview.parseOffsets('1,7,3'), [7,3,1]);
    expect(() => WitnessOverview.parseOffsets('1,1'), throwsFormatException);
    expect(() => WitnessOverview.parseOffsets('366'), throwsFormatException);
  });
  test('testimony reminder dates recalculate in IST', () {
    expect(WitnessOverview.reminderTimes('2026-12-20', [7,3,1]),
        [DateTime.utc(2026,12,13,3,30), DateTime.utc(2026,12,17,3,30),
         DateTime.utc(2026,12,19,3,30)]);
    expect(WitnessOverview.reminderTimes('2026-12-21', [1]).single,
        DateTime.utc(2026,12,20,3,30));
  });
  test('Hindi search matches witness name and case number', () {
    const row = WitnessOverview(
      id: 8,
      caseId: 3,
      name: 'सीमा देवी',
      caseNumber: '142/2026',
      caseDate: '2026-12-20',
      activeCase: true,
      archived: false,
      events: [],
      offsets: [],
      testimonyDate: '',
    );
    expect(row.matchesQuery('सीमा'), isTrue);
    expect(row.matchesQuery('142/2026'), isTrue);
    expect(row.matchesQuery('अज्ञात'), isFalse);
    expect(row.matchesQuery('   '), isTrue);
  });

  test('report exports Hindi statuses and the full dated summons history', () {
    const row = WitnessOverview(
      id: 5,
      caseId: 9,
      name: 'राम कुमार',
      caseNumber: '142/2026',
      caseDate: '2026-12-20',
      activeCase: true,
      archived: false,
      events: [
        WitnessEvent(kind: 'category', status: 'government', date: '2026-12-01'),
        WitnessEvent(kind: 'attendance', status: 'present', date: '2026-12-10', hearingId: 11),
        WitnessEvent(kind: 'chief', status: 'partial', date: '2026-12-10', hearingId: 11),
        WitnessEvent(kind: 'cross', status: 'not_started', date: '2026-12-10', hearingId: 11),
        WitnessEvent(kind: 'reexam', status: 'not_started', date: '2026-12-10', hearingId: 11),
        WitnessEvent(kind: 'summons', status: 'issued', date: '2026-12-01'),
        WitnessEvent(kind: 'summons', status: 'served', date: '2026-12-05'),
      ],
      offsets: [7, 3, 1],
      testimonyDate: '2026-12-20',
    );
    final report = WitnessOverview.report([row]);
    expect(report, contains('समन का पूरा इतिहास'));
    expect(report, contains('सरकारी'));
    expect(report, contains('आंशिक'));
    expect(report, contains('जारी'));
    expect(report, contains('तामील'));
    expect(report, contains('2026-12-01'));
    expect(report, contains('2026-12-05'));
    expect(report, contains('\r\n'));
    expect(report, isNot(contains('not_started')));
    expect(report, isNot(contains('pending')));
  });

  test('reminder eligibility follows examination and disposition history', () {
    const pending = WitnessOverview(
      id: 21,
      caseId: 3,
      name: 'साक्षी',
      caseNumber: '55/2026',
      caseDate: '2026-12-20',
      activeCase: true,
      archived: false,
      events: [
        WitnessEvent(kind: 'chief', status: 'partial', date: '2026-12-10', hearingId: 7),
        WitnessEvent(kind: 'cross', status: 'not_started', date: '2026-12-10', hearingId: 7),
        WitnessEvent(kind: 'reexam', status: 'not_started', date: '2026-12-10', hearingId: 7),
      ],
      offsets: [7, 3, 1],
      testimonyDate: '2026-12-20',
    );
    const completed = WitnessOverview(
      id: 21,
      caseId: 3,
      name: 'साक्षी',
      caseNumber: '55/2026',
      caseDate: '2026-12-20',
      activeCase: true,
      archived: false,
      events: [
        WitnessEvent(kind: 'chief', status: 'complete', date: '2026-12-10', hearingId: 7),
        WitnessEvent(kind: 'cross', status: 'complete', date: '2026-12-10', hearingId: 7),
        WitnessEvent(kind: 'reexam', status: 'not_applicable', date: '2026-12-10', hearingId: 7),
      ],
      offsets: [7, 3, 1],
      testimonyDate: '2026-12-20',
    );
    const excluded = WitnessOverview(
      id: 21,
      caseId: 3,
      name: 'साक्षी',
      caseNumber: '55/2026',
      caseDate: '2026-12-20',
      activeCase: true,
      archived: false,
      events: [
        WitnessEvent(kind: 'disposition', status: 'exempted', date: '2026-12-10', reason: 'न्यायालय से छूट'),
      ],
      offsets: [7, 3, 1],
      testimonyDate: '2026-12-20',
    );
    expect(pending.reminderEligible, isTrue);
    expect(completed.reminderEligible, isFalse);
    expect(excluded.reminderEligible, isFalse);
  });

  test('CSV escapes formula injection and quotes', () {
    expect(WitnessOverview.csvCell('=1+1'), '"\'=1+1"');
    expect(WitnessOverview.csvCell('\u0001=1+1'), '"\'\u0001=1+1"');
    expect(WitnessOverview.csvCell('\ufeff@SUM(A1)'), '"\'\ufeff@SUM(A1)"');
    expect(WitnessOverview.csvCell('राम,"कुमार"'), '"राम,""कुमार"""');
  });
}
