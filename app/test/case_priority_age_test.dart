import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';

CaseModel _case({
  String disposalStatus = 'लंबित',
  String priority = 'normal',
  String priorityReason = '',
  String pendingSinceDate = '',
}) =>
    CaseModel(
      mukadmaNo: '12/2026',
      crimeNo: '34/2026',
      year: 2026,
      sections: 'BNS',
      parties: 'राज्य बनाम परीक्षण',
      courtName: 'ASJ',
      caseStage: 'साक्ष्य',
      nextDate: '2026-12-10',
      fileCategory: 'General',
      disposalStatus: disposalStatus,
      priority: priority,
      priorityReason: priorityReason,
      pendingSinceDate: pendingSinceDate,
    );

void main() {
  group('Case priority persistence', () {
    test('round-trips priority, reason and pending basis date', () {
      final item = _case(
        priority: 'high',
        priorityReason: 'अगली सुनवाई निकट है',
        pendingSinceDate: '2026-12-01',
      );
      final restored = CaseModel.fromMap(item.toMap());

      expect(restored.priority, 'high');
      expect(restored.priorityLabel, 'उच्च');
      expect(restored.priorityReason, 'अगली सुनवाई निकट है');
      expect(restored.pendingSinceDate, '2026-12-01');
    });

    test('invalid legacy priority values safely fall back to normal', () {
      final restored = CaseModel.fromMap({
        ..._case().toMap(),
        'priority': 'urgent-unknown',
      });
      expect(restored.priority, 'normal');
      expect(restored.priorityLabel, 'सामान्य');
    });

    test('legacy records and CSV rows without new columns use safe defaults', () {
      final legacy = CaseModel.fromMap({
        'mukadma_no': '12/2025',
        'crime_no': '34/2025',
        'year': 2025,
        'sections': 'IPC',
        'parties': 'राज्य बनाम परीक्षण',
        'court_name': 'ASJ',
        'case_stage': 'साक्ष्य',
        'next_date': '2026-12-10',
        'file_category': 'General',
      });

      expect(legacy.priority, 'normal');
      expect(legacy.priorityReason, isEmpty);
      expect(legacy.pendingSinceDate, isEmpty);
      expect(
        legacy.pendingAgeLabel(asOf: DateTime(2026, 12, 9)),
        'आधार तारीख़ अज्ञात',
      );
    });

    test('CSV header and row remain aligned with appended optional fields', () {
      final item = _case(priority: 'low', priorityReason: 'विशेष कारण');
      expect(CaseModel.csvHeaders.length, item.toCsvRow().length);
      expect(
        CaseModel.csvHeaders.sublist(CaseModel.csvHeaders.length - 3),
        ['priority', 'priority_reason', 'pending_since_date'],
      );
      expect(item.toCsvRow().sublist(item.toCsvRow().length - 3), [
        'low',
        'विशेष कारण',
        '',
      ]);
    });

    test('copyWith keeps priority values unless explicitly replaced', () {
      final item = _case(
        priority: 'high',
        priorityReason: 'अत्यावश्यक',
        pendingSinceDate: '2026-12-01',
      );
      final updated = item.copyWith(nextDate: '2026-12-20');
      expect(updated.priority, 'high');
      expect(updated.priorityReason, 'अत्यावश्यक');
      expect(updated.pendingSinceDate, '2026-12-01');
    });
  });

  group('Pending age calculation', () {
    test('calculates whole calendar days from the explicit basis date', () {
      final item = _case(pendingSinceDate: '2026-12-01');
      expect(item.pendingAgeDays(asOf: DateTime(2026, 12, 9)), 8);
      expect(item.pendingAgeLabel(asOf: DateTime(2026, 12, 9)), '8 दिन');
    });

    test('unknown, malformed and future dates are not treated as zero days', () {
      final unknown = _case();
      final malformed = _case(pendingSinceDate: '2026-02-30');
      final future = _case(pendingSinceDate: '2026-12-10');

      expect(unknown.pendingAgeDays(asOf: DateTime(2026, 12, 9)), isNull);
      expect(malformed.pendingAgeDays(asOf: DateTime(2026, 12, 9)), isNull);
      expect(future.pendingAgeDays(asOf: DateTime(2026, 12, 9)), isNull);
      expect(unknown.pendingAgeLabel(asOf: DateTime(2026, 12, 9)), 'आधार तारीख़ अज्ञात');
    });

    test('does not calculate age for disposed cases', () {
      final disposed = _case(
        disposalStatus: 'सज़ा (Conviction)',
        pendingSinceDate: '2026-12-01',
      );

      expect(disposed.pendingAgeDays(asOf: DateTime(2026, 12, 9)), isNull);
      expect(disposed.pendingAgeLabel(asOf: DateTime(2026, 12, 9)), 'लंबित आयु लागू नहीं');
    });
  });
}
