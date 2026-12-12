#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 C03 case-linked hearing checklists."""
from pathlib import Path
import re
import sqlite3

root = Path(__file__).resolve().parents[2]
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
backup = (root / "app/lib/utils/full_backup.dart").read_text(encoding="utf-8")
detail = (root / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
model = (root / "app/lib/models/case_checklist_item.dart").read_text(encoding="utf-8")
audit_model = (root / "app/lib/models/case_audit_timeline_item.dart").read_text(encoding="utf-8")

version = re.search(r"static const int _dbVersion = (\d+);", database)
if version is None or int(version.group(1)) < 10:
    raise SystemExit("C03 checklist must use an additive database version 10+ migration")
if database.count("await _createCaseChecklistTable(db);") < 2:
    raise SystemExit("Checklist table creation is not wired into create and upgrade paths")

method_start = database.find("Future<void> _createCaseChecklistTable(")
method_end = database.find("Future<void> _onUpgrade(", method_start)
if method_start < 0 or method_end < 0:
    raise SystemExit("Checklist migration method boundaries are missing")
method = database[method_start:method_end]
schema_match = re.search(r"CREATE TABLE IF NOT EXISTS \$tableCaseChecklistItems \((.*?)\n      \)\n    '''", method, re.S)
if schema_match is None:
    raise SystemExit("Checklist SQLite table definition could not be parsed")
schema = "CREATE TABLE case_checklist_items (" + schema_match.group(1) + ")"

db = sqlite3.connect(":memory:")
db.execute("CREATE TABLE cases (id INTEGER PRIMARY KEY, crime_no TEXT NOT NULL)")
db.execute("INSERT INTO cases (id, crime_no) VALUES (7, 'FIR-7')")
db.execute(schema)
columns = {row[1] for row in db.execute("PRAGMA table_info(case_checklist_items)")}
required = {"id", "case_id", "title", "is_done", "sort_order", "created_at_utc", "updated_at_utc"}
if not required.issubset(columns):
    raise SystemExit(f"Checklist schema missing columns: {required - columns}")
db.execute(
    "INSERT INTO case_checklist_items "
    "(case_id, title, is_done, sort_order, created_at_utc, updated_at_utc) "
    "VALUES (7, 'आदेश देखें', 0, 0, 'now', 'now')"
)
db.execute(
    "UPDATE case_checklist_items SET is_done=1, updated_at_utc='later' WHERE id=1"
)
if db.execute("SELECT is_done FROM case_checklist_items WHERE id=1").fetchone()[0] != 1:
    raise SystemExit("Checklist completion did not persist")
if db.execute("SELECT crime_no FROM cases WHERE id=7").fetchone()[0] != "FIR-7":
    raise SystemExit("Checklist migration changed an existing case row")

for sql in (
    "INSERT INTO case_checklist_items (case_id,title,created_at_utc,updated_at_utc) VALUES (7,'','now','now')",
    "INSERT INTO case_checklist_items (case_id,title,is_done,created_at_utc,updated_at_utc) VALUES (7,'bad',2,'now','now')",
):
    try:
        db.execute(sql)
    except sqlite3.IntegrityError:
        pass
    else:
        raise SystemExit("Checklist SQLite constraints accepted invalid data")

for required_text in (
    "getCaseChecklistItems(int caseId)",
    "addDefaultCaseChecklistItems(int caseId)",
    "addCaseChecklistItem(int caseId, String rawTitle)",
    "updateCaseChecklistItemDone(int itemId, bool isDone)",
    "deleteCaseChecklistItem(int itemId)",
    "await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);",
    "await txn.delete(tableCaseChecklistItems);",
):
    if required_text not in database:
        raise SystemExit(f"Checklist database operation missing: {required_text}")

if "'case_checklist_items'," not in backup:
    raise SystemExit("Checklist rows are not included in encrypted backup/restore")
if "table != 'case_checklist_items'" not in backup:
    raise SystemExit("Older backups are not compatible with the new optional checklist table")
if "'case_checklist_items'," not in backup[backup.find("const relatedTables"):]:
    raise SystemExit("Restore does not validate checklist-to-case relationships")

for required_text in (
    "length: 5",
    "..._relatedCaseWidgets(),",
    "ValueKey('case.tab.preparation')",
    "_buildChecklistTab()",
    "_setCaseChecklistItemDone",
    "_addCaseChecklistItem",
    "_createDefaultCaseChecklist",
    "तैयारी की व्यक्तिगत सूची",
):
    if required_text not in detail:
        raise SystemExit(f"Checklist UI element is missing: {required_text}")

for event_type in (
    "case_checklist.initialized",
    "case_checklist.item_added",
    "case_checklist.item_updated",
    "case_checklist.item_deleted",
):
    if event_type not in audit_model or event_type not in database:
        raise SystemExit(f"Checklist audit event is missing: {event_type}")

if "details_json" in model or "caseId" not in model:
    raise SystemExit("Checklist model must keep case link and avoid raw audit data")

print("C03 case checklist migration, constraints, backup, audit and UI regression checks passed.")
