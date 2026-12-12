import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_reminder_service.dart';
import 'package:court_pairvi_register/utils/notification_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 8);
  DakRecord record(
    int id, {
    DakStatus status = DakStatus.pending,
    DateTime? reminder,
  }) => DakRecord(
    id: id,
    receivedDate: '2026-12-12',
    status: status,
    reminderAtUtc: reminder,
  );

  test(
    'only saved, open, explicitly opted-in future reminders are scheduled',
    () {
      final future = now.add(const Duration(hours: 1));
      final desired = DakReminderService.desired([
        record(1, reminder: future),
        record(2),
        record(3, status: DakStatus.disposed, reminder: future),
        record(4, status: DakStatus.actionCompleted, reminder: future),
        record(5, reminder: now),
        record(6, reminder: now.subtract(const Duration(seconds: 1))),
        DakRecord(receivedDate: '2026-12-12', reminderAtUtc: future),
      ], nowUtc: now);
      expect(desired, {700000001: future});
    },
  );

  test('edit replaces schedule and completion removes it', () {
    final item = record(7, reminder: now.add(const Duration(hours: 1)));
    final edited = item.copyWith(
      reminderAtUtc: now.add(const Duration(days: 1)),
    );
    expect(DakReminderService.desired([edited], nowUtc: now), {
      700000007: now.add(const Duration(days: 1)),
    });
    expect(
      DakReminderService.desired([
        edited.copyWith(status: DakStatus.actionCompleted),
      ], nowUtc: now),
      isEmpty,
    );
    expect(
      DakReminderService.desired([
        edited.copyWith(clearReminder: true),
      ], nowUtc: now),
      isEmpty,
    );
  });

  test('notification IDs do not overlap witness and task namespaces', () {
    expect(NotificationHelper.dakReminderId(1), greaterThan(600010002));
    expect(NotificationHelper.dakReminderId(100000000), lessThan(1000000001));
    expect(() => NotificationHelper.dakReminderId(0), throwsRangeError);
    expect(() => NotificationHelper.dakReminderId(100000001), throwsRangeError);
  });
}
