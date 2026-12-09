#!/usr/bin/env python3
"""Validate the D04 task schema, priority order, backup wiring and reminder IDs."""
from pathlib import Path
import re
import sqlite3

root = Path(__file__).resolve().parents[2]
database_source = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
backup_source = (root / "app/lib/utils/full_backup.dart").read_text(encoding="utf-8")
notification_source = (root / "app/lib/utils/notification_helper.dart").read_text(encoding="utf-8")
home_source = (root / "app/lib/screens/home_screen.dart").read_text(encoding="utf-8")
backup_screen_source = (root / "app/lib/screens/backup_screen.dart").read_text(encoding="utf-8")

workflow_source = (root / ".github/workflows/main.yml").read_text(encoding="utf-8")
if "android.permission.RECEIVE_BOOT_COMPLETED" not in workflow_source:
    raise SystemExit("RECEIVE_BOOT_COMPLETED permission missing from generated manifest setup")
if "ScheduledNotificationReceiver" not in workflow_source:
    raise SystemExit("ScheduledNotificationReceiver missing from generated manifest setup")
if "ScheduledNotificationBootReceiver" not in workflow_source:
    raise SystemExit("ScheduledNotificationBootReceiver missing from generated manifest setup")

version_match = re.search(r"static const int _dbVersion = (\d+);", database_source)
if version_match is None or int(version_match.group(1)) < 8:
    raise SystemExit("D04 task schema is not included in a database version 8+ migration")
if "await _createPairviTasksTable(db);" not in database_source:
    raise SystemExit("Task table is not wired into create/upgrade migrations")

schema_start = database_source.find("CREATE TABLE IF NOT EXISTS $tablePairviTasks (")
if schema_start < 0:
    raise SystemExit("Pairvi task table schema was not found")
schema_end = database_source.find("\n    ''');", schema_start)
if schema_end < 0:
    raise SystemExit("Pairvi task table schema terminator was not found")
schema = database_source[schema_start:schema_end].replace("$tablePairviTasks", "pairvi_tasks")

db = sqlite3.connect(":memory:")
db.execute(schema)
insert_sql = """INSERT INTO pairvi_tasks
    (title, priority, due_date, is_done, reminder_at_utc, created_at_utc, updated_at_utc)
    VALUES (?, ?, ?, ?, ?, ?, ?)"""
db.execute(insert_sql, ("Later high priority", "high", "2026-12-20", 0, None, "now", "now"))
db.execute(insert_sql, ("Soon low priority", "low", "2026-12-10", 0, None, "now", "now"))
db.execute(insert_sql, ("Completed high priority", "high", "2026-12-08", 1, None, "now", "now"))
db.execute(insert_sql, ("Normal priority", "normal", "2026-12-11", 0, None, "now", "now"))

method_start = database_source.find("Future<List<PairviTask>> getPairviTasks")
order_start = database_source.find('orderBy: "', method_start)
if method_start < 0 or order_start < 0:
    raise SystemExit("Task ordering query was not found")
order_start += len('orderBy: "')
order_end = database_source.find('"', order_start)
order_by = database_source[order_start:order_end]
ids = [row[0] for row in db.execute(f"SELECT id FROM pairvi_tasks ORDER BY {order_by}")]
if ids != [1, 4, 2, 3]:
    raise SystemExit(f"Priority/due ordering mismatch: expected [1, 4, 2, 3], got {ids}")

try:
    db.execute(
        "INSERT INTO pairvi_tasks (title, priority, due_date, created_at_utc, updated_at_utc) "
        "VALUES ('bad', 'urgent', '2026-12-12', 'now', 'now')"
    )
except sqlite3.IntegrityError:
    pass
else:
    raise SystemExit("Invalid task priority was accepted")

try:
    db.execute("UPDATE pairvi_tasks SET is_done = 3 WHERE id = 1")
except sqlite3.IntegrityError:
    pass
else:
    raise SystemExit("Invalid task completion state was accepted")

if "'pairvi_tasks'" not in backup_source or "rawTables[table] == null" not in backup_source:
    raise SystemExit("Encrypted backup export/legacy restore compatibility is missing")

if "return 1000000000 + taskId;" not in notification_source:
    raise SystemExit("Stable task notification ID namespace is missing")
reminder_section = notification_source[notification_source.find("static Future<bool> scheduleTaskReminder"):]
cancel_position = reminder_section.find("await _plugin.cancel(id);")
permission_position = reminder_section.find("requestNotificationPermission()")
schedule_position = reminder_section.find("await _plugin.zonedSchedule(")
if cancel_position < 0 or permission_position < 0 or cancel_position > permission_position:
    raise SystemExit("Task reminder must cancel the stale schedule before permission checks")
if schedule_position < 0 or permission_position > schedule_position:
    raise SystemExit("Task reminder should schedule only after permission is granted")
if "await NotificationHelper.cancelTaskReminder(task.id!);" not in home_source:
    raise SystemExit("Completing/deleting a task does not cancel its reminder")
if "task?.isDone == true || draft.reminderAtUtc == null" not in home_source:
    raise SystemExit("Editing a completed task must not re-create its reminder")
if "offset: safeOffset" not in database_source:
    raise SystemExit("Task query does not support offset pagination")
if "_loadMoreTasks()" not in home_source or "और कार्य देखें" not in home_source:
    raise SystemExit("Dashboard does not expose pagination for tasks beyond the first page")
if "offset: _tasks.length" not in home_source:
    raise SystemExit("Dashboard task pagination does not use the loaded offset")
if "await NotificationHelper.scheduleTaskReminder(" not in backup_screen_source:
    raise SystemExit("Restored task reminders are not re-scheduled")
restore_helper_start = backup_screen_source.find(
    "Future<List<PairviTask>> _getPendingReminderTasksForRestore()"
)
restore_helper_end = backup_screen_source.find(
    "Future<void> _fullBackup(bool restore)", restore_helper_start
)
if restore_helper_start < 0 or restore_helper_end < 0:
    raise SystemExit("Paginated restore reminder helper is missing")
restore_helper = backup_screen_source[restore_helper_start:restore_helper_end]
for required in (
    "const pageSize = 500;",
    "limit: pageSize",
    "offset: offset",
    "offset += page.length;",
    "if (page.length < pageSize) break;",
    "task.id != null && !task.isDone && task.reminderAtUtc != null",
):
    if required not in restore_helper:
        raise SystemExit(f"Restore reminder pagination/filter is incomplete: {required}")
if "getPairviTasks(limit: 500)" in backup_screen_source:
    raise SystemExit("Restore reminder sync still truncates the task list at 500")
permission_guard = backup_screen_source.find("if (reminderTasks.isNotEmpty)")
permission_request = backup_screen_source.find(
    "NotificationHelper.requestNotificationPermission()", permission_guard
)
if permission_guard < 0 or permission_request < permission_guard:
    raise SystemExit("Restore must find eligible reminders before asking for notification permission")
if "reminderTasks.isEmpty" not in backup_screen_source:
    raise SystemExit("Restore should report when there are no eligible reminders")

print("D04 task schema/order/backup/reminder regression tests passed:", ids)
