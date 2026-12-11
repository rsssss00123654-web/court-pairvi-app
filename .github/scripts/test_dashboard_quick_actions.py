#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 D05 dashboard quick actions."""
from pathlib import Path
import sqlite3
import re

root = Path(__file__).resolve().parents[2]
home = (root / "app/lib/screens/home_screen.dart").read_text(encoding="utf-8")
main = (root / "app/lib/main.dart").read_text(encoding="utf-8")
detail = (root / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
actions = (root / "app/lib/ui/app_actions.dart").read_text(encoding="utf-8")
compact_main = re.sub(r"\s+", "", main)

# Dashboard IDs must be rendered through the shared readable action vocabulary.
for action_id in (
    "case.create", "witness.add", "hearing.add", "case.search", "report.open", "backup.open",
):
    if action_id not in home or action_id not in actions:
        raise SystemExit(f"D05 dashboard quick action is missing: {action_id}")
if "AppActionRegistry.byId(id)!" not in home:
    raise SystemExit("Dashboard lost its shared human/AI action labels")

# Each dashboard action must be wired to a working MainShell callback.
for callback in (
    "onAddCase: () => _openCaseForm()",
    "onAddWitness: () => _openCaseQuickAction(CaseDetailQuickAction.addWitness)",
    "onAddHearingEntry: () => _openCaseQuickAction(CaseDetailQuickAction.addHearingEntry)",
    "onSearch: _openSearch",
    "onOpenReports: _openReports",
    "onOpenBackup: _openBackup",
):
    if re.sub(r"\s+", "", callback) not in compact_main:
        raise SystemExit(f"D05 action callback is not wired: {callback}")

if "RegisterFilter(search: selection.query.trim())" not in main or "_AppSearchSelection.cases(_controller.text.trim())" not in main:
    raise SystemExit("Quick search does not open the register with the entered query")
if "DatabaseHelper.instance.getAllCases()" not in main:
    raise SystemExit("Witness/hearing quick actions do not load existing cases")
if "if (cases.isEmpty)" not in main:
    raise SystemExit("Quick action case picker does not handle an empty register")
if not re.search(r"DatabaseHelper\.instance\.getFilteredCases\(\s*query:\s*query,?\s*\)", main):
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

for method, screen in (("_openReports", "OfficerReportScreen"), ("_openBackup", "BackupScreen")):
    routed = re.search(r"Future<void> " + method + r"\(\).*?(?=\n  (?:Future|void|Widget))", main, re.S)
    if routed is None or screen not in routed.group(0) or "_openUtilityPage(" not in routed.group(0):
        raise SystemExit(f"{method} is not routed to {screen}")

print("D05 dashboard quick-action wiring regression tests passed.")
