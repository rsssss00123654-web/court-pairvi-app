#!/usr/bin/env python3
"""Execute the dashboard aggregate SQL against SQLite edge-case fixtures."""
from pathlib import Path
import re
import sqlite3

source = Path("app/lib/database/database_helper.dart").read_text(encoding="utf-8")
match = re.search(
    r"final aggregate = await db\.rawQuery\('''(.*?)'''\s*,\s*\[today, today, today, weekEnd\]\);",
    source,
    re.DOTALL,
)
if not match:
    raise SystemExit("Dashboard aggregate SQL block was not found")
sql = match.group(1).replace("$tableCases", "cases")

db = sqlite3.connect(":memory:")
db.execute("""
    CREATE TABLE cases (
      id INTEGER PRIMARY KEY,
      disposal_status TEXT,
      next_date TEXT,
      pairvi_done_date TEXT
    )
""")
db.executemany(
    "INSERT INTO cases VALUES (?, ?, ?, ?)",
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
    ],
)
row = db.execute(sql, ("2026-12-09", "2026-12-09", "2026-12-09", "2026-12-16")).fetchone()
actual = dict(zip([column[0] for column in db.execute(sql, ("2026-12-09", "2026-12-09", "2026-12-09", "2026-12-16")).description], row))
expected = {
    "total_count": 12,
    "overdue_count": 1,
    "unknown_status_count": 1,
    "unknown_date_count": 3,
    "today_count": 1,
    "next7_count": 2,
}
for key, value in expected.items():
    if actual.get(key) != value:
        raise SystemExit(f"{key}: expected {value}, got {actual.get(key)}")
print("Dashboard SQL regression tests passed:", actual)
