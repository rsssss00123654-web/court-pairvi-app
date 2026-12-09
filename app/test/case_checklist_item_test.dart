import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_checklist_item.dart';

void main() {
  group('CaseChecklistItem', () {
    test('maps a pending item without losing case link or order', () {
      final item = CaseChecklistItem.fromMap({
        'id': 4,
        'case_id': 21,
        'title': 'दस्तावेज़ सत्यापित करें',
        'is_done': 0,
        'sort_order': 3,
        'created_at_utc': '2026-12-09T05:00:00.000Z',
        'updated_at_utc': '2026-12-09T05:00:00.000Z',
      });

      expect(item.id, 4);
      expect(item.caseId, 21);
      expect(item.title, 'दस्तावेज़ सत्यापित करें');
      expect(item.isDone, isFalse);
      expect(item.sortOrder, 3);
      expect(item.toMap()['is_done'], 0);
    });

    test('round-trips completion state and defaults remain suggestions', () {
      const original = CaseChecklistItem(
        id: 5,
        caseId: 21,
        title: 'गवाह की स्थिति जाँचें',
        isDone: true,
        sortOrder: 1,
        createdAtUtc: 'created',
        updatedAtUtc: 'updated',
      );

      final restored = CaseChecklistItem.fromMap(original.toMap());
      expect(restored.isDone, isTrue);
      expect(restored.title, original.title);
      expect(restored.caseId, original.caseId);
      expect(CaseChecklistItem.defaultTitles, hasLength(5));
    });
  });
}
