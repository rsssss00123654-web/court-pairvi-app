#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 D05 dashboard quick actions."""
from pathlib import Path
import sqlite3

root = Path(__file__).resolve().parents[2]
home = (root / "app/lib/screens/home_screen.dart").read_text(encoding="utf-8")
main = (root / "app/lib/main.dart").read_text(encoding="utf-8")
detail = (root / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")

# Dashboard must expose every action listed in Blueprint V1.1 D05.
for label in (
    "नया मुकदमा",
    "गवाह जोड़ें",
    "सुनवाई दर्ज करें",
    "खोजें",
    "रिपोर्ट",
    "बैकअप",
):
    if label not in home:
        raise SystemExit(f"D05 dashboard quick action is missing: {label}")

# Each dashboard action must be wired to a working MainShell callback.
for callback in (
    "onAddCase: () => _openCaseForm()",
    "onAddWitness: () => _openCaseQuickAction(CaseDetailQuickAction.addWitness)",
    "onAddHearingEntry: () => _openCaseQuickAction(CaseDetailQuickAction.addHearingEntry)",
    "onSearch: _openSearch",
    "onOpenReports: _openReports",
    "onOpenBackup: _openBackup",
):
    if callback not in main:
        raise SystemExit(f"D05 action callback is not wired: {callback}")

if "RegisterFilter(search: query.trim())" not in main:
    raise SystemExit("Quick search does not open the register with the entered query")
if "DatabaseHelper.instance.getAllCases()" not in main:
    raise SystemExit("Witness/hearing quick actions do not load existing cases")
if "if (cases.isEmpty)" not in main:
    raise SystemExit("Quick action case picker does not handle an empty register")
if "DatabaseHelper.instance.getFilteredCases(query: query)" not in main:
    raise SystemExit("Quick action picker does not reuse the database search for witness names")
if "request != _searchGeneration" not in main:
    raise SystemExit("Quick action picker does not guard against stale asynchronous search results")
if "_filteredCases = [];" not in main:
    raise SystemExit("Quick action picker keeps stale case results selectable during a new search")
if "item.year.toString()" not in main or "item.courtName" not in main:
    raise SystemExit("Quick action picker lost its year or court-name search")
witness_search = "EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.archived_at_utc IS NULL AND w.name LIKE ?)"
if database.count(witness_search) != 2:
    raise SystemExit("Both database case searches must include active witness names and exclude archived witnesses")

# Exercise the same SQL predicate extracted from the production source.
with sqlite3.connect(":memory:") as conn:
    conn.executescript("""
        CREATE TABLE cases (id INTEGER PRIMARY KEY);
        CREATE TABLE witnesses (id INTEGER PRIMARY KEY, case_id INTEGER,
            name TEXT NOT NULL, archived_at_utc TEXT);
        INSERT INTO cases VALUES (1), (2), (3);
        INSERT INTO witnesses VALUES (1, 1, 'राम कुमार', NULL),
            (2, 2, 'राम कुमार', '2026-12-10T00:00:00Z'),
            (3, 3, 'श्याम कुमार', NULL);
    """)
    predicate = witness_search.replace("$tableWitnesses", "witnesses").replace("$tableCases", "cases")
    assert conn.execute("SELECT id FROM cases WHERE " + predicate, ("%राम%",)).fetchall() == [(1,)]
    assert conn.execute("SELECT id FROM cases WHERE " + predicate, ("%श्याम%",)).fetchall() == [(3,)]
if "initialQuickAction: action" not in main:
    raise SystemExit("Selected case does not receive the requested quick action")

if "enum CaseDetailQuickAction { addWitness, addHearingEntry }" not in detail:
    raise SystemExit("Case detail quick-action types are missing")
if "_initialQuickActionLaunched" not in detail:
    raise SystemExit("Initial quick action does not have a one-shot launch guard")
if "case CaseDetailQuickAction.addWitness:" not in detail or "_addWitness();" not in detail:
    raise SystemExit("Witness quick action is not connected to the witness editor")
if "case CaseDetailQuickAction.addHearingEntry:" not in detail or "_addHearingEntry();" not in detail:
    raise SystemExit("Hearing quick action is not connected to the hearing editor")

if "_openReports() => setState(() => _tabIndex = 2)" not in main:
    raise SystemExit("Report quick action is not routed to the officer report screen")
if "_openBackup() => setState(() => _tabIndex = 4)" not in main:
    raise SystemExit("Backup quick action is not routed to backup/restore")

print("D05 dashboard quick-action wiring regression tests passed.")
