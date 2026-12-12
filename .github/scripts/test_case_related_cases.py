#!/usr/bin/env python3
"""C07 related-case link integrity and lifecycle regression checks."""
from pathlib import Path
import re
import sqlite3

ROOT = Path(__file__).resolve().parents[2]
db_code = (ROOT / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
detail = (ROOT / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
audit = (ROOT / "app/lib/models/case_audit_timeline_item.dart").read_text(encoding="utf-8")
backup = (ROOT / "app/lib/utils/full_backup.dart").read_text(encoding="utf-8")

assert int(re.search(r"_dbVersion = (\d+)", db_code).group(1)) >= 19
assert "tableRelatedCases = 'case_related_cases'" in db_code
assert "CREATE TABLE IF NOT EXISTS $tableRelatedCases" in db_code
assert "CHECK(case_id > 0 AND related_case_id > 0 AND case_id < related_case_id)" in db_code
assert "UNIQUE(case_id, related_case_id)" in db_code
assert "Future<List<CaseModel>> getRelatedCases(int caseId)" in db_code
assert "Future<int> linkRelatedCases(int caseId, int relatedCaseId)" in db_code
assert "Future<int> unlinkRelatedCases(int caseId, int relatedCaseId)" in db_code
unlink_method = db_code.split("Future<int> unlinkRelatedCases(", 1)[1].split("Future<int> updateCase(", 1)[0]
assert unlink_method.count("_ensureCaseActive(txn,") == 2
assert "if (caseId == relatedCaseId)" in db_code
assert "final firstId = caseId < relatedCaseId ? caseId : relatedCaseId;" in db_code
assert "final secondId = caseId < relatedCaseId ? relatedCaseId : caseId;" in db_code
assert "c.deleted_at_utc IS NULL" in db_code
assert "owner.deleted_at_utc IS NULL" in db_code

# Reversible soft-delete retains the relationship; permanent purge removes links
# in either direction before removing the case row.
soft_delete = db_code.split("Future<int> deleteCase(int id", 1)[1].split("Future<int> restoreCase(", 1)[0]
assert "deleted_at_utc" in soft_delete
assert "txn.delete(tableRelatedCases" not in soft_delete
purge = db_code.split("Future<int> purgeCase(", 1)[1].split("Future<void> deleteAllCases(", 1)[0]
assert "txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?'" in purge
assert purge.index("txn.delete(tableRelatedCases") < purge.index("txn.delete(tableCases")

# Every case sees the same undirected relationship. Self-links and reverse-order
# duplicates are rejected by both application normalization and SQLite constraints.
conn = sqlite3.connect(":memory:")
conn.executescript("""
CREATE TABLE cases (
  id INTEGER PRIMARY KEY,
  mukadma_no TEXT NOT NULL,
  deleted_at_utc TEXT
);
CREATE TABLE case_related_cases (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  case_id INTEGER NOT NULL,
  related_case_id INTEGER NOT NULL,
  created_at_utc TEXT NOT NULL,
  CHECK(case_id > 0 AND related_case_id > 0 AND case_id < related_case_id),
  UNIQUE(case_id, related_case_id)
);
CREATE INDEX idx_case_related_cases_right
  ON case_related_cases(related_case_id, case_id);
INSERT INTO cases(id, mukadma_no) VALUES (1, 'A-1'), (2, 'B-2'), (3, 'C-3');
""")
conn.execute(
    "INSERT INTO case_related_cases(case_id, related_case_id, created_at_utc) VALUES(1, 2, '2026-12-09T00:00:00Z')"
)
# Link lookup is symmetric, regardless of which endpoint is opened.
for opened_id, expected in ((1, 2), (2, 1)):
    linked = conn.execute(
        "SELECT CASE WHEN case_id=? THEN related_case_id ELSE case_id END "
        "FROM case_related_cases WHERE case_id=? OR related_case_id=?",
        (opened_id, opened_id, opened_id),
    ).fetchall()
    assert linked == [(expected,)]
# Duplicate in normalized order is prevented.
try:
    conn.execute(
        "INSERT INTO case_related_cases(case_id, related_case_id, created_at_utc) VALUES(1, 2, '2026-12-09T00:01:00Z')"
    )
except sqlite3.IntegrityError:
    pass
else:
    raise AssertionError("duplicate related-case link was accepted")
# Reverse and self links are rejected by the schema constraint.
for left, right in ((2, 1), (1, 1)):
    try:
        conn.execute(
            "INSERT INTO case_related_cases(case_id, related_case_id, created_at_utc) VALUES(?, ?, '2026-12-09T00:02:00Z')",
            (left, right),
        )
    except sqlite3.IntegrityError:
        pass
    else:
        raise AssertionError(f"invalid related-case link accepted: {left}, {right}")
# Soft-deleted related case is omitted from the visible lookup but its link can
# return after restore because the relationship is not destroyed.
conn.execute("UPDATE cases SET deleted_at_utc='2026-12-09T01:00:00Z' WHERE id=2")
visible = conn.execute(
    "SELECT c.id FROM cases c JOIN case_related_cases r "
    "ON (r.case_id=1 AND r.related_case_id=c.id) OR (r.related_case_id=1 AND r.case_id=c.id) "
    "WHERE c.deleted_at_utc IS NULL"
).fetchall()
assert visible == []
conn.execute("UPDATE cases SET deleted_at_utc=NULL WHERE id=2")
visible = conn.execute(
    "SELECT c.id FROM cases c JOIN case_related_cases r "
    "ON (r.case_id=1 AND r.related_case_id=c.id) OR (r.related_case_id=1 AND r.case_id=c.id) "
    "WHERE c.deleted_at_utc IS NULL"
).fetchall()
assert visible == [(2,)]
# Permanent purge cleans links whether the purged record is on the left or right.
conn.execute("INSERT INTO case_related_cases(case_id, related_case_id, created_at_utc) VALUES(1, 3, '2026-12-09T02:00:00Z')")
conn.execute("DELETE FROM case_related_cases WHERE case_id=? OR related_case_id=?", (2, 2))
assert conn.execute("SELECT COUNT(*) FROM case_related_cases").fetchone()[0] == 1
conn.execute("DELETE FROM case_related_cases WHERE case_id=? OR related_case_id=?", (1, 1))
assert conn.execute("SELECT COUNT(*) FROM case_related_cases").fetchone()[0] == 0
conn.close()

# Screen keeps explicit symmetric link management in preparation and records read-only
# when archived/recycled. Backup includes links and validates both endpoint IDs.
assert "length: 5" in detail
assert "ValueKey('case.tab.preparation')" in detail
assert "..._relatedCaseWidgets()," in detail and "List<Widget> _relatedCaseWidgets()" in detail
assert "_addRelatedCase()" in detail and "_removeRelatedCase(" in detail
assert "db.getRelatedCases(id)" in detail
assert "_isReadOnly" in detail
assert (
    "trailing:_isReadOnly||" in "".join(detail.split())
    and "related.archivedAtUtc != null" in detail
    and "related.deletedAtUtc != null" in detail
), "Unlink action must be hidden when the related case is archived or recycled"
assert "'case_related_cases'," in backup
assert "table != 'case_related_cases'" in backup
assert "rowsByTable['case_related_cases']" in backup
assert "firstId >= secondId" in backup
assert "'case.related_linked':" in audit
assert "'case.related_unlinked':" in audit

print("C07 related-case regression checks passed.")
