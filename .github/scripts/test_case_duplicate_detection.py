#!/usr/bin/env python3
"""C06 duplicate-case identity and UI regression checks."""
from pathlib import Path
import sqlite3

ROOT = Path(__file__).resolve().parents[2]
identity = (ROOT / "app/lib/utils/case_identity.dart").read_text(encoding="utf-8")
db = (ROOT / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
form = (ROOT / "app/lib/screens/case_form_screen.dart").read_text(encoding="utf-8")
workflow = (ROOT / ".github/workflows/main.yml").read_text(encoding="utf-8")

# The same identity rules must be used by both the user-facing preflight and
# the transaction-level guard that protects against races.
assert "SmartParserCore.cnr(x('cnr_no')) != null && same('cnr_no')" in identity
assert "if (x('cnr_no').isNotEmpty && y('cnr_no').isNotEmpty) return false;" in identity
for field in ("year", "court_name", "thana"):
    assert f"same('{field}')" in identity

assert "_number(a['mukadma_no']) == _number(b['mukadma_no'])" in identity
assert "_crime(a) == _crime(b)" in identity
assert "SmartParserCore.canonicalNumber" in identity
lookup = db.split("Future<List<CaseModel>> _findDuplicateCases(", 1)[1].split(
    "Future<void> _ensureCaseActive", 1
)[0]
assert "deleted_at_utc IS NULL" in lookup
assert "id != ?" in lookup
assert "CaseIdentity.matches(candidate, row)" in lookup
assert "Future<List<CaseModel>> findDuplicateCases(CaseModel item)" in lookup
guard = db.split("Future<void> _rejectDuplicate(", 1)[1].split(
    "Future<void> _ensureCaseActive", 1
)[0]
assert "_findDuplicateCases(db, item)" in guard

save = form.split("Future<void> _save() async {", 1)[1].split(
    "DateTime? _parsePendingSinceDate", 1
)[0]
assert "findDuplicateCases(model)" in save
assert "_showDuplicateCasesDialog(duplicates)" in save
assert "सुरक्षा के लिए सेव रोक दिया गया" in form
assert "रिकॉर्ड अपने-आप merge नहीं होंगे" in form
assert "रिकॉर्ड ID:" in form
assert "python3 .github/scripts/test_case_duplicate_detection.py" in workflow

# SQLite fixture exercises the identity rules against a persisted row.
conn = sqlite3.connect(":memory:")
conn.execute("""CREATE TABLE cases(
    id INTEGER PRIMARY KEY, cnr_no TEXT, year INTEGER, court_name TEXT,
    mukadma_no TEXT, thana TEXT, crime_no TEXT, deleted_at_utc TEXT
)""")
base = ("UPAB 123456789012", 2026, "ASJ", "12/2026", "Hazratganj", "34/2026")
conn.execute(
    "INSERT INTO cases VALUES(1, ?, ?, ?, ?, ?, ?, NULL)",
    base,
)

def normalized(value):
    return "".join(str(value or "").lower().split())

def duplicate(candidate):
    row = conn.execute(
        "SELECT cnr_no, year, court_name, mukadma_no, thana, crime_no "
        "FROM cases WHERE id=1 AND deleted_at_utc IS NULL"
    ).fetchone()
    if row is None:
        return False
    left_cnr, right_cnr = normalized(candidate[0]), normalized(row[0])
    if left_cnr and right_cnr:
        return left_cnr == right_cnr
    return all(
        normalized(candidate[i]) and normalized(candidate[i]) == normalized(row[i])
        for i in range(1, 6)
    )

assert duplicate(("upab123456789012", *base[1:])) is True
assert duplicate(("", *base[1:])) is True
assert duplicate(("OTHER-CNR", *base[1:])) is False
assert duplicate(("", 2026, "ASJ", "13/2026", "Hazratganj", "34/2026")) is False

conn.execute("UPDATE cases SET deleted_at_utc='2026-12-09T00:00:00Z' WHERE id=1")
assert conn.execute("SELECT COUNT(*) FROM cases WHERE deleted_at_utc IS NULL").fetchone()[0] == 0
conn.close()

print("C06 duplicate-case detection regression checks passed.")
