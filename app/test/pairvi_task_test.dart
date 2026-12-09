import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/pairvi_task.dart';

void main() {
  group('PairviTask persistence mapping', () {
    test('reads a pending task and stores reminder in UTC', () {
      final task = PairviTask.fromMap({
        'id': 9,
        'title': 'सुनवाई की तैयारी',
        'priority': 'high',
        'due_date': '2026-12-15',
        'is_done': 0,
        'reminder_at_utc': '2026-12-14T03:30:00.000Z',
        'created_at_utc': '2026-12-09T03:00:00.000Z',
        'updated_at_utc': '2026-12-09T03:00:00.000Z',
      });

      expect(task.id, 9);
      expect(task.title, 'सुनवाई की तैयारी');
      expect(task.priority, 'high');
      expect(task.isDone, isFalse);
      expect(DateTime.parse(task.reminderAtUtc!).isUtc, isTrue);
      expect(task.toMap()['due_date'], '2026-12-15');
    });

    test('round-trips completed state and supports task without reminder', () {
      const original = PairviTask(
        id: 12,
        title: 'दस्तावेज सत्यापन',
        priority: 'normal',
        dueDate: '2026-12-16',
        isDone: true,
      );
      final restored = PairviTask.fromMap(original.toMap());

      expect(restored.isDone, isTrue);
      expect(restored.reminderAtUtc, isNull);
      expect(restored.title, original.title);
      expect(restored.dueDate, original.dueDate);
    });

    test('draft keeps reminder optional and does not imply completion', () {
      const draft = PairviTaskDraft(
        title: 'अगली तारीख़ दर्ज करें',
        priority: 'low',
        dueDate: '2026-12-18',
      );

      expect(draft.reminderAtUtc, isNull);
      expect(draft.priority, 'low');
    });
  });
}
