import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/witness_edit_plan.dart';

void main() {
  test('retains explicit identities and archives only removed witnesses', () {
    expect(witnessIdsToArchive(activeIds: {1, 2, 3},
        submittedIds: [3, null, 1], expectedIds: {1, 2, 3}), {2});
  });
  test('rejects duplicate, foreign and stale identities', () {
    for (final ids in [[1, 1], [8]]) {
      expect(() => witnessIdsToArchive(activeIds: {1, 2}, submittedIds: ids),
          throwsStateError);
    }
    expect(() => witnessIdsToArchive(activeIds: {1, 2},
        submittedIds: [1], expectedIds: {1}), throwsStateError);
  });
  test('legacy row keeps its ID and remains active', () {
    final item = WitnessItem.fromMap({
      'id': 7, 'case_id': 2, 'name': 'साक्षी', 'role': 'PW',
    });
    expect(item.id, 7);
    expect(item.isArchived, isFalse);
    expect(WitnessItem.fromMap(item.toMap()).id, 7);
  });
  test('archive timestamp survives model round trip', () {
    const item = WitnessItem(id: 7, caseId: 2, name: 'साक्षी',
        role: 'PW', archivedAtUtc: '2026-12-10T00:00:00Z');
    final restored = WitnessItem.fromMap(item.toMap());
    expect(restored.isArchived, isTrue);
    expect(restored.archivedAtUtc, item.archivedAtUtc);
  });
}
