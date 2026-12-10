#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 C01 case timeline audit integration."""
from pathlib import Path
import re
import sqlite3

root = Path(__file__).resolve().parents[2]
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
screen = (root / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
model = (root / "app/lib/models/case_audit_timeline_item.dart").read_text(encoding="utf-8")

if "getCaseAuditEvents(" not in database or "getCaseAuditEvents(id)" not in screen:
    raise SystemExit("C01 case-linked audit query is not wired to the detail screen")
if "limit: safeLimit" not in database or "limit = 100" not in database:
    raise SystemExit("C01 audit query must be bounded")
if "entity_id = ?" not in database or "details_json = ?" not in database:
    raise SystemExit("C01 query must scope direct and case-linked audit records")
if "event_type IN ('case.created', 'case.updated', 'case.imported'," not in database:
    raise SystemExit("C01/C03 case records must be restricted to allow-listed event types")
if "event_type = 'accused.replaced'" not in database or "event_type = 'witnesses.replaced'" not in database:
    raise SystemExit("C01 group records must be restricted to their matching event types")
if "details_json = ? AND event_type IN ('witness.created', 'attachment.created')" not in database:
    raise SystemExit("C01 case_id matching must exclude hearing and unrelated audit events")
if "whereArgs: [caseIdText, caseIdText, caseIdText, caseDetails, caseDetails]" not in database:
    raise SystemExit("C01 case query arguments must match the isolated predicates")
if "details_json = ? AND event_type IN ('witness.archived', 'witness.restored', 'witness.purged')" not in database:
    raise SystemExit("Witness lifecycle audit events must be case-scoped")

# Execute the production predicate to verify that the additional argument
# does not expose lifecycle events from other cases or unrelated hearings.
query = database.split("Future<List<Map<String, Object?>>> getCaseAuditEvents(", 1)[1]
predicate_source = query.split("where:", 1)[1].split("whereArgs:", 1)[0]
predicate = "".join(re.findall(r'"([^"]*)"', predicate_source))
with sqlite3.connect(":memory:") as conn:
    conn.execute("CREATE TABLE audit(id INTEGER, entity_type TEXT, entity_id TEXT, event_type TEXT, details_json TEXT)")
    conn.executemany("INSERT INTO audit VALUES (?, ?, ?, ?, ?)", [
        (1, "witness", "11", "witness.restored", '{"case_id":7}'),
        (2, "witness", "12", "witness.purged", '{"case_id":8}'),
        (3, "hearing", "13", "hearing.created", '{"case_id":7}'),
        (4, "witness", "14", "witness.archived", '{"case_id":7}'),
        (5, "case", "7", "case.created", "{}"),
    ])
    assert conn.execute("SELECT id FROM audit WHERE " + predicate + " ORDER BY id",
        ("7", "7", "7", '{"case_id":7}', '{"case_id":7}')).fetchall() == [(1,), (4,), (5,)]
if "_auditTimelineUnavailable" not in screen:
    raise SystemExit("C01 audit timeline failure state is missing")
if "सुनवाई / कार्यवाही इतिहास" not in screen or "रिकॉर्ड बदलाव" not in screen:
    raise SystemExit("C01 must retain hearing history and show audit changes separately")
if "event['entity_id']" in model:
    raise SystemExit("C01 presentation model must not read audit entity IDs")
details_guard = "if (safeEventType == 'case.transferred' ||"
details_read = "event['details_json']"
if details_guard not in model or details_read not in model or model.index(details_guard) > model.index(details_read):
    raise SystemExit("Audit details may only be read inside the C04 transfer/reopen allowlist")
if "safeEventType == 'case.reopened'" not in model:
    raise SystemExit("C04 audit detail allowlist must include both transfer and reopen events")
for event_type in (
    "case.created", "case.updated", "case.imported",
    "accused.replaced", "witnesses.replaced",
    "witness.created", "attachment.created",
    "case_checklist.initialized", "case_checklist.item_added",
    "case_checklist.item_updated", "case_checklist.item_deleted",
):
    if event_type not in model:
        raise SystemExit(f"C01 safe event label missing: {event_type}")

# Hearing entries also use canonical {"case_id": ...} details and must not be
# surfaced as generic record-change events.
hearing_writer = database.split("Future<int> addHearingEntry(", 1)[-1].split(
    "Future<List<HearingHistoryItem>> getHearingHistory", 1
)[0]
if "eventType: 'hearing.created'" not in hearing_writer:
    raise SystemExit("C01 regression fixture could not locate the hearing audit writer")

print("C01 case timeline regression checks passed.")
