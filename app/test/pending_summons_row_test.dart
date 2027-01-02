import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/pending_summons_row.dart';
import 'package:court_pairvi_register/models/witness_event.dart';

void main() {
  const issued = WitnessEvent(kind: 'summons', status: 'issued', date: '2026-12-09');
  const served = WitnessEvent(kind: 'summons', status: 'served', date: '2026-12-10');
  const returned = WitnessEvent(kind: 'summons', status: 'returned', date: '2026-12-10', reason: 'वापस');
  const failed = WitnessEvent(kind: 'summons', status: 'failed', date: '2026-12-10', reason: 'नहीं मिला');
  bool pending(List<WitnessEvent> events, [String legacy = 'लंबित', String exam = 'अपरीक्षित']) =>
      PendingSummonsRow.isPending(events, legacy, exam, '2026-12-10');

  test('requires explicit issuance and excludes served and returned', () {
    expect(pending([]), isFalse);
    expect(pending([issued]), isTrue);
    expect(pending([issued, served], 'समन जारी'), isFalse);
    expect(pending([issued, returned]), isFalse);
    expect(pending([issued, failed]), isTrue);
    expect(pending([issued, served, issued]), isTrue);
  });
  test('old explicit issued status accepted but not warrants or vague pending', () {
    expect(pending([], 'समन जारी'), isTrue);
    expect(pending([], 'NBW जारी'), isFalse);
    expect(pending([], 'समन जारी', 'परीक्षित'), isFalse);
    expect(pending([issued, const WitnessEvent(kind: 'disposition',
        status: 'cancelled', date: '2026-12-10', reason: 'निरस्त')]), isFalse);
  });
  test('future issuance is not treated as outstanding today', () {
    expect(pending([const WitnessEvent(kind: 'summons', status: 'issued',
        date: '2026-12-11')]), isFalse);
  });
  test('does not format malformed hearing date into a false date', () {
    const row = PendingSummonsRow(witnessId: 1, caseId: 2, thana: '',
        crimeNo: '', sections: '', parties: '', courtName: '',
        witnessName: '', fileCategory: '', nextDate: '2026-02-30', legacy: true);
    expect(row.cells(1).last, '2026-02-30');
  });
  test('uses IST day and exact column order', () {
    expect(PendingSummonsRow.istDate(DateTime.utc(2026,12,10,19)), '2026-12-11');
    const row = PendingSummonsRow(witnessId: 1, caseId: 2, thana: 'थाना',
        crimeNo: '7/2025', sections: '323', parties: 'बनाम राम', courtName: 'CJM',
        witnessName: 'श्याम', fileCategory: 'General', nextDate: '2026-12-11', legacy: false);
    expect(row.cells(1), ['1','7/2025','323','बनाम राम','CJM','श्याम','General','11-12-2026']);
    expect(PendingSummonsRow.headers.length, row.cells(1).length);
  });
}
