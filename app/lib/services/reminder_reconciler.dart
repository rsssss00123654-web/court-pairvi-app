/// Stable IDs replace desired schedules in place. A transient scheduling error
/// must leave that ID's old schedule intact and must not abort the other IDs.
class ReminderReconciler {
  static Future<bool> reconcile({
    required Map<int, DateTime> desired,
    required Iterable<int> pendingIds,
    required bool enabled,
    required Future<void> Function(int, DateTime) schedule,
    required Future<void> Function(int) cancel,
    DateTime? nowUtc,
  }) async {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final future = {for (final e in desired.entries)
      if (e.value.toUtc().isAfter(now)) e.key: e.value.toUtc()};
    var successful = true;
    if (enabled) {
      for (final entry in future.entries) {
        try { await schedule(entry.key, entry.value); }
        catch (_) { successful = false; }
      }
    }
    for (final id in pendingIds.toSet()) {
      if (enabled && future.containsKey(id)) continue;
      try { await cancel(id); } catch (_) { successful = false; }
    }
    return successful;
  }
}
