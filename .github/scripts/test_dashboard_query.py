#!/usr/bin/env python3
"""Execute dashboard and linked-register SQL predicates against SQLite fixtures."""
from pathlib import Path
import sqlite3
import re

root = Path(__file__).resolve().parents[2]
database_source = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
register_source = (root / "app/lib/screens/register_screen.dart").read_text(encoding="utf-8")
tools_source = (root / "app/lib/models/case_register_tools.dart").read_text(encoding="utf-8")

# Resolve the actual shared Dart SQL literal rather than executing a Dart
# interpolation as SQLite or duplicating a possibly stale predicate.
helper = re.search(r'static String hearingReviewSql\([^\n]*\)\s*=>\s*"([^"]+)";', tools_source)
if helper is None:
    raise SystemExit("Shared hearing-review SQL predicate is missing")
hearing_predicate = helper.group(1).replace("${prefix}", "")
def resolve_sql(sql):
    return sql.replace("$tableCases", "cases").replace("${CaseRegisterTools.hearingReviewSql()}", hearing_predicate)

aggregate_marker = "final aggregate = await db.rawQuery('''"
report_source = (root / "app/lib/database/case_report_queries.dart").read_text(encoding="utf-8")
aggregate_start = report_source.find(aggregate_marker)
if aggregate_start < 0:
    raise SystemExit("Dashboard aggregate SQL block was not found")
sql_start = aggregate_start + len(aggregate_marker)
aggregate_end_marker = "''', [today, today, today, weekEnd]);"
aggregate_end = report_source.find(aggregate_end_marker, sql_start)
if aggregate_end < 0:
    raise SystemExit("Dashboard aggregate SQL terminator was not found")
aggregate_sql = resolve_sql(report_source[sql_start:aggregate_end])

overdue_start = database_source.find("if (overdueOnly) {")
if overdue_start < 0:
    raise SystemExit("Overdue register branch was not found")
predicate_marker = 'where.add("'
predicate_start = database_source.find(predicate_marker, overdue_start)
if predicate_start < 0:
    raise SystemExit("Overdue register predicate was not found")
predicate_start += len(predicate_marker)
predicate_end = database_source.find('");', predicate_start)
if predicate_end < 0:
    raise SystemExit("Overdue register predicate terminator was not found")
overdue_predicate = resolve_sql(database_source[predicate_start:predicate_end])
if "if (hearingReviewOnly" not in database_source or "where.add(CaseRegisterTools.hearingReviewSql());" not in database_source:
    raise SystemExit("Date-preset register query is not wired to shared hearing-review filter")
if "hearingReviewOnly: const {'today', 'week', 'days15'}.contains(filter.preset)" not in register_source:
    raise SystemExit("Register date presets must use the shared hearing-review filter")
active_scope = "final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];"
if active_scope not in database_source:
    raise SystemExit("Register queries must exclude archived and recycle-bin cases")

expected_week_branch = (
    "else if (filter.preset == 'week') { "
    "from = AppConstants.addDaysYmd(1); "
    "to = AppConstants.addDaysYmd(7); }"
)
if re.sub(r"\s+", "", expected_week_branch) not in re.sub(r"\s+", "", register_source):
    raise SystemExit("Register week preset does not match tomorrow through day 7")

db = sqlite3.connect(":memory:")
db.execute("""
    CREATE TABLE cases (
      id INTEGER PRIMARY KEY,
      disposal_status TEXT,
      next_date TEXT,
      pairvi_done_date TEXT,
      archived_at_utc TEXT,
      deleted_at_utc TEXT
    )
""")
db.executemany(
    "INSERT INTO cases (id, disposal_status, next_date, pairvi_done_date) VALUES (?, ?, ?, ?)",
    [
        (1, "लंबित", "2026-12-09", ""),                 # today
        (2, "लंबित", "2026-12-10", ""),                 # tomorrow
        (3, "लंबित", "2026-12-16", ""),                 # day 7
        (4, "लंबित", "2026-12-17", ""),                 # day 8
        (5, "लंबित", "2026-12-08", ""),                 # overdue, not completed
        (6, "लंबित", "2026-12-07", "2026-12-07"),       # completed on hearing date
        (7, "लंबित", "2026-12-06", "2026-12-09"),       # completed later
        (8, "सज़ा (Conviction)", "2026-12-09", ""),     # disposed
        (9, "अज्ञात स्थिति", "2026-12-09", ""),          # unknown status
        (10, "लंबित", "", ""),                           # missing date
        (11, "लंबित", "not-a-date", ""),                 # malformed date
        (12, "लंबित", "2026-02-30", ""),                # impossible date
        (15, "", "2026-12-11", ""),                       # unknown upcoming
        (16, None, "2026-12-08", ""),                     # unknown overdue
        (17, "दोषमुक्ति (Acquittal)", "2026-12-10", ""),   # disposed upcoming
        (18, "अन्य निस्तारण", "2026-12-08", ""),          # disposed overdue
    ],
)
db.execute("INSERT INTO cases (id, disposal_status, next_date, pairvi_done_date, archived_at_utc) VALUES (13, 'लंबित', '2026-12-08', '', '2026-12-01T00:00:00Z')")
db.execute("INSERT INTO cases (id, disposal_status, next_date, pairvi_done_date, deleted_at_utc) VALUES (14, 'लंबित', '2026-12-10', '', '2026-12-09T10:00:00Z')")

today = "2026-12-09"
week_end = "2026-12-16"

aggregate_cursor = db.execute(aggregate_sql, (today, today, today, week_end))
aggregate_row = aggregate_cursor.fetchone()
actual = dict(zip([column[0] for column in aggregate_cursor.description], aggregate_row))
expected = {
    "total_count": 16,
    "overdue_count": 2,
    "unknown_status_count": 3,
    "unknown_date_count": 3,
    "today_count": 2,
    "next7_count": 3,
}
for key, value in expected.items():
    if actual.get(key) != value:
        raise SystemExit(f"{key}: expected {value}, got {actual.get(key)}")

overdue_rows = db.execute(
    f"SELECT id FROM cases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL AND {overdue_predicate}",
    (today,),
).fetchall()
overdue_ids = [row[0] for row in overdue_rows]
if sorted(overdue_ids) != [5, 16]:
    raise SystemExit(f"overdue register mismatch: expected [5, 16], got {overdue_ids}")

# The week preset is tomorrow through day 7 and must match the dashboard KPI.
week_rows = db.execute(
    f"""SELECT id FROM cases
       WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
         AND date(next_date, '+0 days') = next_date
         AND next_date >= ? AND next_date <= ?
         AND {hearing_predicate}
       ORDER BY next_date ASC, id DESC""",
    ("2026-12-10", week_end),
).fetchall()
week_ids = [row[0] for row in week_rows]
if week_ids != [2, 15, 3]:
    raise SystemExit(f"week register mismatch: expected [2, 15, 3], got {week_ids}")

print(
    "Dashboard/register SQL regression tests passed:",
    {"dashboard": actual, "overdue_ids": overdue_ids, "week_ids": week_ids},
)

# Grouped statistics and drilldown must agree for blank, padded and
# non-empty values, and must never include archived or deleted rows.
db.execute("ALTER TABLE cases ADD COLUMN prosecution_officer TEXT")
db.execute("UPDATE cases SET prosecution_officer = ' Officer A ' WHERE id = 1")
db.execute("UPDATE cases SET prosecution_officer = 'Officer A' WHERE id = 2")
db.execute("UPDATE cases SET prosecution_officer = 'Officer AB' WHERE id = 3")
db.execute("UPDATE cases SET prosecution_officer = ' ' WHERE id = 4")
db.execute("UPDATE cases SET prosecution_officer = 'Officer A' WHERE id IN (13,14)")
group_expr = re.search(r"COALESCE\(NULLIF\(TRIM\(\$column\), ''\), 'अनिर्दिष्ट'\)", report_source)
filter_expr = re.search(r"COALESCE\(NULLIF\(TRIM\(\$\{entry.key\}\), ''\), 'अनिर्दिष्ट'\) = \?", database_source)
if group_expr is None or filter_expr is None:
    raise SystemExit("Statistics/drilldown SQL expressions missing")
group_sql = group_expr.group().replace('$column', 'prosecution_officer')
filter_sql = filter_expr.group().replace('${entry.key}', 'prosecution_officer')
scope = 'archived_at_utc IS NULL AND deleted_at_utc IS NULL'
counts = dict(db.execute(f'SELECT {group_sql}, COUNT(*) FROM cases WHERE {scope} GROUP BY {group_sql}'))
assert counts == {'Officer A': 2, 'Officer AB': 1, 'अनिर्दिष्ट': 13}, counts
for label, count in counts.items():
    ids = db.execute(f'SELECT id FROM cases WHERE {scope} AND {filter_sql}', (label,)).fetchall()
    assert len(ids) == count, (label, ids, count)
print("Statistics group-to-register drilldown regression passed.")
