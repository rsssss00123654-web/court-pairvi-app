#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 C02 priority and pending-age behavior."""
from pathlib import Path
import re
import sqlite3

root = Path(__file__).resolve().parents[2]
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
model = (root / "app/lib/models/case_model.dart").read_text(encoding="utf-8")
form = (root / "app/lib/screens/case_form_screen.dart").read_text(encoding="utf-8")
register = (root / "app/lib/screens/register_screen.dart").read_text(encoding="utf-8")
backup = (root / "app/lib/screens/backup_screen.dart").read_text(encoding="utf-8")
spreadsheet = (root / "app/lib/services/case_spreadsheet_import.dart").read_text(encoding="utf-8")

version_match = re.search(r"static const int _dbVersion = (\d+);", database)
if version_match is None or int(version_match.group(1)) < 9:
    raise SystemExit("C02 schema migration is missing from database version 9+")
for column in ("priority", "priority_reason", "pending_since_date"):
    if f"'{column}':" not in database:
        raise SystemExit(f"C02 upgrade migration is missing {column}")
if "priority TEXT NOT NULL DEFAULT 'normal'" not in database:
    raise SystemExit("C02 fresh schema is missing the priority default")
if "'priority': priority" not in model or "'priority_reason': priorityReason" not in model:
    raise SystemExit("C02 case map does not persist priority and reason")
if "'pending_since_date': pendingSinceDate" not in model:
    raise SystemExit("C02 case map does not persist the age basis date")
if "pendingAgeDays({DateTime? asOf})" not in model:
    raise SystemExit("C02 pending age calculation is missing")
if "if (disposalStatus != 'लंबित')" not in model:
    raise SystemExit("C02 must calculate age only for pending cases")
if "आधार तारीख़ अज्ञात" not in model:
    raise SystemExit("C02 must distinguish an unknown basis date from zero days")
if "लंबित अवधि की आधार तारीख़" not in form or "_pickPendingSinceDate" not in form:
    raise SystemExit("C02 form does not capture an explicit pending-age basis date")
if (
    "selectedDate.isBefore(firstAllowedDate)" not in form
    or "selectedDate.isAfter(today)" not in form
    or "firstDate: firstAllowedDate" not in form
    or "initialDate: initialDate" not in form
):
    raise SystemExit("C02 date picker does not clamp imported dates to both allowed bounds")
if "प्राथमिकता का कारण" not in form or "_priority != 'normal'" not in form:
    raise SystemExit("C02 priority reason validation is missing")
if "priority: _priority" not in form or "pendingSinceDate:" not in form:
    raise SystemExit("C02 case form does not save priority and basis date")
if "c.priorityLabel" not in register or "c.pendingAgeLabel()" not in register:
    raise SystemExit("C02 priority and pending age are not visible in the register")
for header in ("'priority'", "'priority_reason'", "'pending_since_date'"):
    if header not in model:
        raise SystemExit(f"C02 CSV compatibility header missing: {header}")
# The header mapping and CaseModel conversion now live in the shared
# spreadsheet service rather than in the backup screen. Verify the complete
# read-to-import path; executable Dart tests exercise the actual field values.
for required in (
    "CaseModel.csvHeaders.where",
    "_header(name): name",
    "static String? detectColumn(String label) => _keys[_header(label)]",
    "detectColumn(labels[c])",
    "data[key]=value",
    "CaseModel.fromMap(data)",
    "'pending_since_date',",
):
    if required not in spreadsheet:
        raise SystemExit(f"C02 spreadsheet importer missing header-mapped optional fields: {required}")
for required in (
    "CaseSpreadsheetImport.decode",
    "CaseImportReviewScreen(",
    "DatabaseHelper.instance.importReviewedSpreadsheet(",
    "reviewed, source: extension",
):
    if required not in backup:
        raise SystemExit(f"C02 spreadsheet import screen wiring is incomplete: {required}")

# Confirm the reviewed import does not silently drop the existing optional
# fields or bypass the writer's merge safeguards.
review = (root / "app/lib/screens/case_import_review_screen.dart").read_text(encoding="utf-8")
merge = (root / "app/lib/services/case_import_merge.dart").read_text(encoding="utf-8")
for required in ("CaseModel.csvHeaders.contains(e.key)", "r.sourceFields", "fields.retainAll(", "r.withReview("):
    if required not in review:
        raise SystemExit(f"C02 reviewed import loses field selection: {required}")
for required in ("CaseImportMerge.casePatch(old, item, fields", "approvedPrevious: row.approvedPrevious"):
    if required not in database:
        raise SystemExit(f"C02 transactional import merge missing: {required}")
if "'priority':" not in spreadsheet or "'priority_reason':" not in spreadsheet or "प्राथमिकता का कारण" not in merge:
    raise SystemExit("C02 reviewed priority handling is missing")

# Existing fields remain present in both fresh creation and additive upgrade paths.
create_start = database.find("CREATE TABLE $tableCases")
upgrade_start = database.find("const caseColumns")
if create_start < 0 or upgrade_start < 0:
    raise SystemExit("C02 could not locate the case creation / upgrade blocks")
if database.find("pending_since_date TEXT DEFAULT ''", create_start, upgrade_start) < 0:
    raise SystemExit("C02 fresh cases table does not include the pending-age date")

# Execute the exact three upgrade definitions on a representative v8 SQLite table.
upgrade_block = database.split("const caseColumns = <String, String>{", 1)[1].split("};", 1)[0]
definitions = {}
for column in ("priority", "priority_reason", "pending_since_date"):
    match = re.search(r"^\s*'" + re.escape(column) + r"':\s*\"([^\"]+)\"", upgrade_block, re.MULTILINE)
    if match is None:
        raise SystemExit(f"C02 migration definition for {column} could not be parsed")
    definitions[column] = match.group(1)

migration_db = sqlite3.connect(":memory:")
migration_db.execute("CREATE TABLE cases (id INTEGER PRIMARY KEY, mukadma_no TEXT NOT NULL)")
migration_db.execute("INSERT INTO cases (id, mukadma_no) VALUES (7, '12/2024')")
for column, definition in definitions.items():
    migration_db.execute(f"ALTER TABLE cases ADD COLUMN {column} {definition}")
migrated = migration_db.execute(
    "SELECT id, mukadma_no, priority, priority_reason, pending_since_date FROM cases WHERE id = 7"
).fetchone()
if migrated != (7, "12/2024", "normal", "", ""):
    raise SystemExit(f"C02 migration changed legacy row data/defaults: {migrated}")
try:
    migration_db.execute(
        "INSERT INTO cases (mukadma_no, priority) VALUES ('13/2024', 'urgent')"
    )
except sqlite3.IntegrityError:
    pass
else:
    raise SystemExit("C02 priority CHECK constraint accepted an invalid value")
migration_db.close()

print("C02 priority and pending-age regression checks passed.")
