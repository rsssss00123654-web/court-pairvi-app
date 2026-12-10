#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 C03 separate, resumable case drafts."""
from pathlib import Path
import json
import re
import sqlite3

root = Path(__file__).resolve().parents[2]
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
backup = (root / "app/lib/utils/full_backup.dart").read_text(encoding="utf-8")
form = (root / "app/lib/screens/case_form_screen.dart").read_text(encoding="utf-8")
register = (root / "app/lib/screens/register_screen.dart").read_text(encoding="utf-8")
model = (root / "app/lib/models/case_draft.dart").read_text(encoding="utf-8")
activity = (root / "app/lib/models/recent_activity_item.dart").read_text(encoding="utf-8")
backup_ui = (root / "app/lib/screens/backup_screen.dart").read_text(encoding="utf-8")

version = re.search(r"static const int _dbVersion = (\d+);", database)
if version is None or int(version.group(1)) < 11:
    raise SystemExit("C03 separate drafts require an additive database version 11+ migration")
if database.count("await _createCaseDraftsTable(db);") < 2:
    raise SystemExit("Draft table creation is not wired into both fresh and upgrade paths")

method_start = database.find("Future<void> _createCaseDraftsTable(")
method_end = database.find("Future<void> _onUpgrade(", method_start)
if method_start < 0 or method_end < 0:
    raise SystemExit("Draft table migration boundaries are missing")
method = database[method_start:method_end]
schema_match = re.search(
    r"CREATE TABLE IF NOT EXISTS \$tableCaseDrafts \((.*?)\n      \)\n    '''",
    method,
    re.S,
)
if schema_match is None:
    raise SystemExit("Draft table SQLite schema could not be parsed")
schema = "CREATE TABLE case_drafts (" + schema_match.group(1) + ")"

db = sqlite3.connect(":memory:")
db.execute("CREATE TABLE cases (id INTEGER PRIMARY KEY, mukadma_no TEXT NOT NULL)")
db.execute(schema)
columns = {row[1] for row in db.execute("PRAGMA table_info(case_drafts)")}
required_columns = {"id", "title", "payload_json", "created_at_utc", "updated_at_utc"}
if not required_columns.issubset(columns):
    raise SystemExit(f"Draft table missing columns: {required_columns - columns}")

payload = json.dumps({
    "version": 1,
    "fields": {"mukadmaNo": "12/2026", "parties": "राज्य बनाम परीक्षण"},
    "accused": [{"name": "अभियुक्त 1", "custody": "ज़मानत पर"}],
    "witnesses": [],
}, ensure_ascii=False)
db.execute(
    "INSERT INTO case_drafts (title,payload_json,created_at_utc,updated_at_utc) "
    "VALUES (?,?,?,?)",
    ("राज्य बनाम परीक्षण", payload, "created", "created"),
)
draft_id = db.execute("SELECT id FROM case_drafts").fetchone()[0]
db.execute(
    "UPDATE case_drafts SET title=?, payload_json=?, updated_at_utc=? WHERE id=?",
    ("मुकदमा सं. 12/2026", payload, "updated", draft_id),
)
saved = db.execute(
    "SELECT title,payload_json,updated_at_utc FROM case_drafts WHERE id=?",
    (draft_id,),
).fetchone()
if saved[0] != "मुकदमा सं. 12/2026" or saved[2] != "updated":
    raise SystemExit("Draft update did not persist")
if json.loads(saved[1])["fields"]["mukadmaNo"] != "12/2026":
    raise SystemExit("Draft payload did not round-trip")
if db.execute("SELECT COUNT(*) FROM cases").fetchone()[0] != 0:
    raise SystemExit("Saving a draft inserted an active case record")

# Activating a draft is atomic: if the draft disappears, the case insert rolls back.
try:
    with db:
        if db.execute("SELECT 1 FROM case_drafts WHERE id=?", (999,)).fetchone() is None:
            raise RuntimeError("missing draft")
        db.execute("INSERT INTO cases (mukadma_no) VALUES ('should-not-save')")
except RuntimeError:
    pass
if db.execute("SELECT COUNT(*) FROM cases").fetchone()[0] != 0:
    raise SystemExit("A missing draft allowed a partial active-case insert")

with db:
    db.execute("INSERT INTO cases (mukadma_no) VALUES ('12/2026')")
    db.execute("DELETE FROM case_drafts WHERE id=?", (draft_id,))
if db.execute("SELECT COUNT(*) FROM cases").fetchone()[0] != 1:
    raise SystemExit("Draft activation did not create exactly one active case")
if db.execute("SELECT COUNT(*) FROM case_drafts").fetchone()[0] != 0:
    raise SystemExit("Activated draft was not removed")

# A separately deleted draft never deletes an active case.
db.execute(
    "INSERT INTO case_drafts (title,payload_json,created_at_utc,updated_at_utc) "
    "VALUES (?,?,?,?)",
    ("ड्राफ्ट", payload, "created", "created"),
)
db.execute("DELETE FROM case_drafts WHERE title='ड्राफ्ट'")
if db.execute("SELECT COUNT(*) FROM cases").fetchone()[0] != 1:
    raise SystemExit("Deleting a draft changed the active case register")

for invalid in (
    "INSERT INTO case_drafts (title,payload_json,created_at_utc,updated_at_utc) VALUES ('','{}','a','b')",
    "INSERT INTO case_drafts (title,payload_json,created_at_utc,updated_at_utc) VALUES ('empty','','a','b')",
    "INSERT INTO case_drafts (title,payload_json,created_at_utc,updated_at_utc) VALUES ('long',?,'a','b')",
):
    try:
        if "VALUES ('long'" in invalid:
            db.execute(invalid, ("x" * 131073,))
        else:
            db.execute(invalid)
    except sqlite3.IntegrityError:
        pass
    else:
        raise SystemExit("Draft table constraints accepted invalid title/payload")

for required_text in (
    "Future<int> saveCaseDraft(",
    "Future<int> getCaseDraftCount()",
    "Future<List<CaseDraft>> getCaseDrafts(",
    "Future<int> deleteCaseDraft(int id)",
    "payload['version'] != 1",
    "encoded.length > 131072",
    "int? sourceDraftId,",
    "sourceDraftId != null",
    "case_draft.activated",
    "txn.delete(tableCaseDrafts",
):
    if required_text not in database:
        raise SystemExit(f"Draft database behavior missing: {required_text}")

if "class CaseDraft" not in model or "decoded['version'] != 1" not in model:
    raise SystemExit("CaseDraft model does not validate a supported payload version")

for required_text in (
    "CaseDraft? initialDraft",
    "_restoreDraft(widget.initialDraft!)",
    "Map<String, dynamic> _buildDraftPayload()",
    "Future<void> _saveDraft()",
    "Navigator.pop(context, _currentDraftId == null ? true : 'draft_saved')",
    "Navigator.pop(context, _currentDraftId == null ? true : 'activated')",
    "sourceDraftId: _currentDraftId",
    "_pendingAttachments.isNotEmpty",
    "_recoveringCameraData",
    "if (_recoveringCameraData)",
    "onPressed: _saving || _draftRestoreError || _recoveringCameraData || (widget.existingCase != null && _loadedWitnessIds == null) ? null : _save,",
    "if (widget.existingCase != null && _loadedWitnessIds == null) return;",
    "ड्राफ्ट सक्रिय मुकदमा/डैशबोर्ड की गिनती में शामिल नहीं होगा",
):
    if required_text not in form:
        raise SystemExit(f"Draft form behavior is missing: {required_text}")
payload_builder = form.split("Map<String, dynamic> _buildDraftPayload()", 1)[1].split(
    "String _draftTitle()", 1
)[0]
if "'attachments':" in payload_builder or "'file_path':" in payload_builder:
    raise SystemExit("Draft payload must not persist staged file paths or unsaved attachments")

for required_text in (
    "_draftsMode",
    "getCaseDrafts(",
    "CaseFormScreen(initialDraft: draft)",
    "deleteCaseDraft(draft.id)",
    "getCaseDraftCount()",
    "result == 'activated'",
    "ड्राफ्ट (",
):
    if required_text not in register:
        raise SystemExit(f"Separate draft-register UI is missing: {required_text}")

if "'case_drafts'," not in backup:
    raise SystemExit("Encrypted full backup does not include case drafts")
if "table != 'case_drafts'" not in backup:
    raise SystemExit("Older encrypted backups without drafts are not compatible")
if "'case_drafts'" not in backup or "rawTables[table] == null" not in backup or "case_drafts" not in backup:
    raise SystemExit("Older backups do not default missing draft tables to an empty list")
for required_text in ("payload['version'] != 1", "encoded.length > 131072"):
    if required_text not in backup:
        raise SystemExit(f"Draft backup restore validation is missing: {required_text}")
if "अधूरे ड्राफ्ट" not in backup_ui:
    raise SystemExit("Backup UI does not disclose that saved drafts are included")

for event_type in (
    "case_draft.created",
    "case_draft.updated",
    "case_draft.deleted",
    "case_draft.activated",
):
    if event_type not in activity:
        raise SystemExit(f"Privacy-safe recent activity label missing: {event_type}")
if "event['details_json']" in activity or "event['entity_id']" in activity:
    raise SystemExit("Draft activity model must not expose raw audit payload or entity IDs")

filtered_start = database.find("Future<List<CaseModel>> getFilteredCases(")
filtered_end = database.find("Future<int> addPairviTask(", filtered_start)
if filtered_start < 0 or filtered_end < 0:
    raise SystemExit("Active register query boundaries are missing")
active_register_query = database[filtered_start:filtered_end]
if "db.query(\n      tableCases," not in active_register_query or "tableCaseDrafts" in active_register_query:
    raise SystemExit("Incomplete drafts must not leak into the active register query")

dashboard_sql = database[database.find("Future<DashboardSummary> getDashboardSummary"):]
if "FROM $tableCases" not in dashboard_sql or "FROM $tableCaseDrafts" in dashboard_sql:
    raise SystemExit("Drafts must remain excluded from dashboard case aggregates")

print("C03 draft migration, persistence, activation, deletion, backup and active-count isolation checks passed.")
