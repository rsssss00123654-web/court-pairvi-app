import '../database/dak_repository.dart';
import '../models/dak_record.dart';
import '../utils/notification_helper.dart';

/// All entry points serialize reconciliation so an older snapshot cannot
/// overwrite a newer cancellation after edit, completion, deletion or restore.
class DakReminderService {
  static Future<void> _queue = Future<void>.value();

  static Map<int, DateTime> desired(
    Iterable<DakRecord> records, {
    DateTime? nowUtc,
  }) {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    return {
      for (final record in records)
        if (record.id != null &&
            record.status.isOpen &&
            record.reminderAtUtc != null &&
            record.reminderAtUtc!.isAfter(now))
          NotificationHelper.dakReminderId(record.id!): record.reminderAtUtc!
              .toUtc(),
    };
  }

  static Future<void> reconcile() {
    final next = _queue.then((_) async {
      final records = await DakRepository.instance.pendingReminders();
      await NotificationHelper.reconcileDakReminders(desired(records));
    });
    _queue = next.catchError((Object _) {});
    return next;
  }
}
