import '../database/database_helper.dart';
import '../utils/notification_helper.dart';
import 'dak_reminder_service.dart';
import 'witness_reminder_service.dart';

/// Startup/resume reconcile every namespace, without permission prompts.
/// Serialized snapshots prevent an older resume pass replacing a newer pass.
class ReminderLifecycleService {
  static Future<void> _queue = Future<void>.value();
  static Future<void> reconcile() {
    final next = _queue.then((_) async {
      try { await NotificationHelper.init().timeout(const Duration(seconds: 5)); }
      catch (_) { return; }
      for (final reconcile in <Future<void> Function()>[
        _tasks, WitnessReminderService.reconcile, DakReminderService.reconcile,
      ]) {
        try { await reconcile(); } catch (_) { /* Retry on next resume/edit. */ }
      }
    });
    _queue = next.catchError((Object _) {});
    return _queue;
  }
  /// Task edits and startup/resume use the same queue and read the current
  /// committed register after acquiring it; a stale resume cannot overwrite
  /// a reminder that was edited or deleted during its earlier snapshot.
  static Future<void> reconcileTasks() {
    final next = _queue.then((_) => _tasks());
    _queue = next.catchError((Object _) {});
    return next;
  }

  static Future<void> _tasks() async {
    final db = await DatabaseHelper.instance.database;
    final desired = <int, ({DateTime time, String title})>{};
    var lastId = 0;
    while (true) {
      final rows = await db.query(DatabaseHelper.tablePairviTasks,
          columns: ['id', 'title', 'reminder_at_utc'],
          where: 'id > ? AND is_done = 0 AND reminder_at_utc IS NOT NULL',
          whereArgs: [lastId], orderBy: 'id ASC', limit: 128);
      if (rows.isEmpty) break;
      for (final row in rows) {
        final time = DateTime.tryParse(row['reminder_at_utc'].toString());
        if (time != null) desired[row['id'] as int] = (time: time.toUtc(), title: row['title'].toString());
      }
      lastId = rows.last['id'] as int;
    }
    await NotificationHelper.reconcileTaskReminders(desired);
  }
}
