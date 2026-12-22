#!/usr/bin/env python3
"""C05 archive/recycle-bin migration and lifecycle regression checks."""
from pathlib import Path
import re
import sqlite3

ROOT = Path(__file__).resolve().parents[2]
db_code = (ROOT / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
model = (ROOT / "app/lib/models/case_model.dart").read_text(encoding="utf-8")
register = (ROOT / "app/lib/screens/register_screen.dart").read_text(encoding="utf-8")
detail = (ROOT / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
backup = (ROOT / "app/lib/utils/full_backup.dart").read_text(encoding="utf-8")
timeline = (ROOT / "app/lib/models/case_audit_timeline_item.dart").read_text(encoding="utf-8")

assert int(re.search(r"_dbVersion = (\d+)", db_code).group(1)) >= 19
assert "'archived_at_utc': 'TEXT'" in db_code and "'deleted_at_utc': 'TEXT'" in db_code
assert "idx_cases_archive_delete" in db_code
for method in ("archiveCase(", "unarchiveCase(", "restoreCase(", "purgeCase("):
    assert method in db_code, f"missing database lifecycle method: {method}"
assert "confirmationPhrase != 'PERMANENTLY DELETE'" in db_code
assert "await _rejectDuplicate(txn, item);" in db_code
assert "getArchivedCases(" in db_code and "getDeletedCases(" in db_code
assert "getArchivedCaseCount()" in db_code and "getDeletedCaseCount()" in db_code
assert "archivedAtUtc" in model and "deletedAtUtc" in model
assert "'archived_at_utc': archivedAtUtc" in model and "'deleted_at_utc': deletedAtUtc" in model
assert "_showArchived()" in register and "_showRecycleBin()" in register
assert "restoreCase(c.id!" in "".join(register.split()) and "purgeCase(c.id!" in "".join(register.split())
assert "PERMANENTLY DELETE" in register
assert "bool get _isReadOnly" in detail and "if (!_isReadOnly)" in detail
for event in ("case.archived", "case.unarchived", "case.deleted", "case.restored", "case.purged"):
    assert event in timeline, f"missing allow-listed timeline label: {event}"
assert "static const _tables" in backup and "'cases'," in backup and "'hearing_history'," in backup

# Soft-delete is reversible and must retain related rows and attachment files.
soft_delete = db_code.split("Future<int> deleteCase(int id", 1)[1].split("Future<int> restoreCase(", 1)[0]
assert "deleted_at_utc" in soft_delete and "case.deleted" in soft_delete
for destructive in ("txn.delete(tableHistory", "txn.delete(tableWitnesses", "txn.delete(tableAccused",
                   "txn.delete(tableAttachments", "_queueAttachmentFileDeletions"):
    assert destructive not in soft_delete, f"soft-delete performed destructive work: {destructive}"

# Restore checks for an existing matching live/archived identity before clearing deleted_at_utc.
restore = db_code.split("Future<int> restoreCase(", 1)[1].split("Future<int> purgeCase(", 1)[0]
assert restore.index("_rejectDuplicate(txn, item)") < restore.index("txn.update(tableCases")
assert "'deleted_at_utc': null" in restore
duplicate_lookup = db_code.split("Future<List<CaseModel>> _findDuplicateCases(", 1)[1].split(
    "Future<List<CaseModel>> findDuplicateCases(", 1
)[0]
assert "deleted_at_utc IS NULL" in duplicate_lookup

# Permanent purge is recycle-bin-only, audited first, and cascades related records.
purge = db_code.split("Future<int> purgeCase(", 1)[1].split("Future<void> deleteAllCases(", 1)[0]
assert "deleted_at_utc IS NOT NULL" in purge
assert purge.index("eventType: 'case.purged'") < purge.index("txn.delete(tableHistory")
for table in ("tableHistory", "tableCaseChecklistItems", "tableWitnesses", "tableAccused", "tableAttachments"):
    assert f"txn.delete({table}" in purge
assert "_queueAttachmentFileDeletions(txn, attachments)" in purge
assert "processPendingAttachmentFileDeletions()" in purge

# Ordinary register and dashboard queries exclude archived and recycle-bin entries.
filtered = db_code.split("Future<List<CaseModel>> getFilteredCases(", 1)[1].split("Future<int> addPairviTask(", 1)[0]
assert "archived_at_utc IS NULL" in filtered and "deleted_at_utc IS NULL" in filtered
report_source = (ROOT / "app/lib/database/case_report_queries.dart").read_text(encoding="utf-8")
dashboard = report_source.split("Future<DashboardSummary> getDashboardSummary(", 1)[1].split("Future<List<StatItem>> getGroupedCounts(", 1)[0]
assert "WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL" in dashboard

# SQLite lifecycle fixture: old ID/children survive soft-delete/restore; conflicts block restore;
# an archived case returns to Archive after recycle-bin restore; purge retains audit.
conn = sqlite3.connect(":memory:")
conn.executescript("""
CREATE TABLE cases(id INTEGER PRIMARY KEY, identity_key TEXT NOT NULL,
 disposal_status TEXT NOT NULL, archived_at_utc TEXT, deleted_at_utc TEXT);
CREATE TABLE hearing_history(id INTEGER PRIMARY KEY, case_id INTEGER);
CREATE TABLE witnesses(id INTEGER PRIMARY KEY, case_id INTEGER);
CREATE TABLE accused(id INTEGER PRIMARY KEY, case_id INTEGER);
CREATE TABLE case_attachments(id INTEGER PRIMARY KEY, case_id INTEGER, file_path TEXT);
CREATE TABLE case_checklist_items(id INTEGER PRIMARY KEY, case_id INTEGER);
CREATE TABLE audit_events(id INTEGER PRIMARY KEY, event_type TEXT, entity_id TEXT);
""")
conn.execute("INSERT INTO cases VALUES(1, 'cnr-1', 'लंबित', NULL, NULL)")
for table, item_id in (("hearing_history", 10), ("witnesses", 11), ("accused", 12),
                       ("case_attachments", 13), ("case_checklist_items", 14)):
    if table == "case_attachments":
        conn.execute(f"INSERT INTO {table} VALUES(?, 1, 'vault/file')", (item_id,))
    else:
        conn.execute(f"INSERT INTO {table} VALUES(?, 1)", (item_id,))
conn.execute("UPDATE cases SET deleted_at_utc='2026-12-09T10:00:00Z' WHERE id=1")
conn.execute("INSERT INTO audit_events VALUES(1, 'case.deleted', '1')")
assert conn.execute("SELECT COUNT(*) FROM cases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL").fetchone()[0] == 0
for table in ("hearing_history", "witnesses", "accused", "case_attachments", "case_checklist_items"):
    assert conn.execute(f"SELECT COUNT(*) FROM {table} WHERE case_id=1").fetchone()[0] == 1

# A live duplicate identity blocks restore without changing the recycled record.
conn.execute("INSERT INTO cases VALUES(2, 'cnr-1', 'लंबित', NULL, NULL)")
collision = conn.execute("SELECT 1 FROM cases WHERE identity_key=? AND id<>? AND deleted_at_utc IS NULL",
                         ("cnr-1", 1)).fetchone()
assert collision is not None
assert conn.execute("SELECT deleted_at_utc FROM cases WHERE id=1").fetchone()[0] is not None
conn.execute("DELETE FROM cases WHERE id=2")
conn.execute("UPDATE cases SET deleted_at_utc=NULL WHERE id=1")
assert conn.execute("SELECT id FROM cases WHERE id=1").fetchone()[0] == 1
assert conn.execute("SELECT COUNT(*) FROM hearing_history WHERE case_id=1").fetchone()[0] == 1

# If it was archived before deletion, restoring returns it to Archive, not the active register.
conn.execute("UPDATE cases SET archived_at_utc='2026-12-01T00:00:00Z', deleted_at_utc='2026-12-09T10:00:00Z' WHERE id=1")
conn.execute("UPDATE cases SET deleted_at_utc=NULL WHERE id=1")
assert conn.execute("SELECT archived_at_utc FROM cases WHERE id=1").fetchone()[0] is not None
assert conn.execute("SELECT COUNT(*) FROM cases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL").fetchone()[0] == 0

# Purge is a distinct explicit operation: child records go, but append-only audit remains.
conn.execute("UPDATE cases SET deleted_at_utc='2026-12-09T11:00:00Z' WHERE id=1")
conn.execute("INSERT INTO audit_events VALUES(2, 'case.purged', '1')")
for table in ("hearing_history", "witnesses", "accused", "case_attachments", "case_checklist_items"):
    conn.execute(f"DELETE FROM {table} WHERE case_id=1")
conn.execute("DELETE FROM cases WHERE id=1 AND deleted_at_utc IS NOT NULL")
assert conn.execute("SELECT COUNT(*) FROM cases WHERE id=1").fetchone()[0] == 0
assert conn.execute("SELECT COUNT(*) FROM audit_events WHERE entity_id='1'").fetchone()[0] == 2
conn.close()

# Bulk soft-delete uses the reviewed snapshots and one transaction.
# Exercise its actual shipped update guard and rollback of earlier writes.
bulk = db_code.split("Future<int> bulkDeleteCases(", 1)[1].split("Future<int> addPairviTask(", 1)[0]
assert "db.transaction((txn) async" in bulk
assert "matchesBulkDeleteSnapshot" in bulk and "CaseRegisterTools.maxBulk" in bulk
assert bulk.index("matchesBulkDeleteSnapshot") < bulk.index("txn.update(tableCases")
assert "eventType: 'case.deleted'" in bulk and "if (changed != 1) throw" in bulk
assert "txn.delete(" not in bulk and "_queueAttachmentFileDeletions" not in bulk
assert "expectedCases: selected, reason: reason" in register
guard = re.search(r"where: '([^']*archived_at_utc IS NULL AND deleted_at_utc IS NULL)'", bulk).group(1)
with sqlite3.connect(":memory:") as batch_db:
    batch_db.executescript("""
        CREATE TABLE cases(id INTEGER PRIMARY KEY, archived_at_utc TEXT, deleted_at_utc TEXT);
        CREATE TABLE witnesses(id INTEGER PRIMARY KEY, case_id INTEGER);
        CREATE TABLE audit_events(entity_id INTEGER, event_type TEXT);
        INSERT INTO cases VALUES(1,NULL,NULL),(2,NULL,NULL),(3,'archived',NULL),(4,NULL,NULL);
        INSERT INTO witnesses VALUES(7,1),(8,2);
    """)
    def move_batch(ids):
        with batch_db:
            for case_id in ids:
                changed = batch_db.execute("UPDATE cases SET deleted_at_utc=? WHERE " + guard,
                                           ("2026-12-09T12:00:00Z",case_id)).rowcount
                if changed != 1:
                    raise RuntimeError("stale selection")
                batch_db.execute("INSERT INTO audit_events VALUES(?, 'case.deleted')",(case_id,))
    try:
        move_batch([1,3])
    except RuntimeError:
        pass
    else:
        raise AssertionError("archived case must reject the whole batch")
    assert batch_db.execute("SELECT deleted_at_utc FROM cases WHERE id=1").fetchone()[0] is None
    assert batch_db.execute("SELECT COUNT(*) FROM audit_events").fetchone()[0] == 0
    move_batch([1,2])
    assert batch_db.execute("SELECT id FROM cases WHERE deleted_at_utc IS NOT NULL ORDER BY id").fetchall() == [(1,),(2,)]
    assert batch_db.execute("SELECT COUNT(*) FROM witnesses").fetchone()[0] == 2
    assert batch_db.execute("SELECT COUNT(*) FROM audit_events").fetchone()[0] == 2
    assert batch_db.execute("SELECT deleted_at_utc FROM cases WHERE id=4").fetchone()[0] is None

print("C05 archive/recycle-bin regression checks passed.")

# Witness lifecycle: archive-only restore/purge, scoped to its original case.
save_witness = db_code.split("Future<void> _saveWitnessEdits(", 1)[1].split("Future<void> replaceWitnessesForCase(", 1)[0]
assert "eventType: 'witness.created'" in save_witness
assert "eventType: 'witness.archived'" in save_witness
assert "details: {'case_id': caseId}" in save_witness
assert "changed != 1" in save_witness
restore_witness = db_code.split("Future<int> restoreWitness(", 1)[1].split("Future<int> purgeWitness(", 1)[0]
purge_witness = db_code.split("Future<int> purgeWitness(", 1)[1].split("Future<List<WitnessItem>> getWitnesses(", 1)[0]
for source, event in ((restore_witness, "witness.restored"), (purge_witness, "witness.purged")):
    assert "db.transaction(" in source and "_ensureCaseActive(txn, caseId)" in source
    assert "id = ? AND case_id = ? AND archived_at_utc IS NOT NULL" in source
    assert "changed != 1" in source and event in source and event in timeline
assert "{'archived_at_utc': null}" in restore_witness
assert "confirmationPhrase != 'PERMANENTLY DELETE'" in purge_witness
assert "txn.delete(tableWitnesses," in purge_witness
assert "txn.delete(tableCases" not in purge_witness and "txn.delete(tableHistory" not in purge_witness
assert "db.restoreWitness(" in detail and "db.purgeWitness(" in detail
assert "phrase != 'PERMANENTLY DELETE'" in detail
with sqlite3.connect(":memory:") as witness_db:
    witness_db.executescript("""
        CREATE TABLE witnesses(id INTEGER PRIMARY KEY AUTOINCREMENT, case_id INTEGER,
            archived_at_utc TEXT, event_history_json TEXT);
        INSERT INTO witnesses VALUES(1,7,'archived','history'),(2,7,NULL,'active'),(3,8,'archived','other');
    """)
    guard = "id = ? AND case_id = ? AND archived_at_utc IS NOT NULL"
    assert witness_db.execute("UPDATE witnesses SET archived_at_utc = NULL WHERE " + guard, (1,7)).rowcount == 1
    assert witness_db.execute("SELECT event_history_json FROM witnesses WHERE id=1").fetchone() == ("history",)
    assert witness_db.execute("DELETE FROM witnesses WHERE " + guard, (1,7)).rowcount == 0
    assert witness_db.execute("DELETE FROM witnesses WHERE " + guard, (3,7)).rowcount == 0
    assert witness_db.execute("DELETE FROM witnesses WHERE " + guard, (3,8)).rowcount == 1
    assert witness_db.execute("SELECT id FROM witnesses ORDER BY id").fetchall() == [(1,), (2,)]
print("Witness archive restore/purge regression checks passed.")

# V2.5 witness schema migration is additive and must preserve populated v16 rows.
upgrade = db_code.split("Future<void> _onUpgrade(Database db", 1)[1].split(
    "/// Returns all existing records", 1
)[0]
witness_columns = {
    "archived_at_utc": "TEXT",
    "event_history_json": "TEXT NOT NULL DEFAULT '[]'",
    "testimony_date": "TEXT NOT NULL DEFAULT ''",
    "reminder_offsets": "TEXT NOT NULL DEFAULT ''",
}
for column in witness_columns:
    assert f"tableWitnesses, '{column}'" in upgrade, (
        f"schema upgrade is missing witness column {column}"
    )
schema_source = (ROOT / "app/lib/database/related_record_schema.dart").read_text(encoding="utf-8")
create_witness_table = schema_source.split("CREATE TABLE $ifMissing${DatabaseHelper.tableWitnesses}", 1)[1].split(
    "''');", 1
)[0]
for column in witness_columns:
    assert column in create_witness_table, (
        f"fresh witness schema is missing {column}"
    )

with sqlite3.connect(":memory:") as migration_db:
    migration_db.execute("""
        CREATE TABLE witnesses (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            case_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            role TEXT NOT NULL,
            phone TEXT DEFAULT '',
            summon_status TEXT DEFAULT 'लंबित',
            exam_status TEXT DEFAULT 'अपरीक्षित'
        )
    """)
    migration_db.execute(
        "INSERT INTO witnesses (id, case_id, name, role, phone) VALUES (41, 7, 'राम', 'PW', '9999999999')"
    )

    def ensure_column(name, definition):
        columns = {row[1] for row in migration_db.execute("PRAGMA table_info(witnesses)")}
        if name not in columns:
            migration_db.execute(
                f"ALTER TABLE witnesses ADD COLUMN {name} {definition}"
            )

    for column, definition in witness_columns.items():
        ensure_column(column, definition)
    # Re-running the same migration must be idempotent.
    for column, definition in witness_columns.items():
        ensure_column(column, definition)

    migrated = migration_db.execute(
        "SELECT id, case_id, name, role, phone, archived_at_utc, "
        "event_history_json, testimony_date, reminder_offsets FROM witnesses WHERE id=41"
    ).fetchone()
    assert migrated == (
        41, 7, "राम", "PW", "9999999999", None, "[]", "", ""
    )
    assert len(migration_db.execute("PRAGMA table_info(witnesses)").fetchall()) == 11

print("Witness v16-to-v17 additive migration regression checks passed.")
