import '../database/database_helper.dart';
import '../models/witness_overview.dart';
import '../utils/notification_helper.dart';

class WitnessReminderService {
  static Future<void> _queue = Future<void>.value();

  static Future<void> reconcile() {
    final next = _queue.then((_) async {
      final rows = await DatabaseHelper.instance.getWitnessOverview();
      final desired = <int, DateTime>{};
      for (final row in rows.where((r) => r.reminderEligible)) {
        final times = WitnessOverview.reminderTimes(row.testimonyDate, row.offsets);
        for (var i = 0; i < times.length; i++) {
          desired[NotificationHelper.witnessReminderId(row.id, i)] = times[i];
        }
      }
      await NotificationHelper.reconcileWitnessReminders(desired);
    });
    _queue = next.catchError((Object _) {});
    return next;
  }
}
