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
if "(details_json = ? OR details_json LIKE ?) AND event_type = 'attachment.created'" not in database:
    raise SystemExit("C01 attachment events must remain case-scoped")
if "entity_type = 'witness' AND entity_id IN (" not in database:
    raise SystemExit("Witness events must be scoped through stable witness IDs")
for event_type in ("witness.created", "witness.updated", "witness.archived",
                   "witness.restored", "witness.purged",
                   "witness.observation_recorded", "witness.reminder_updated"):
    if event_type not in database:
        raise SystemExit(f"Witness audit query is missing {event_type}")
if "whereArgs: [caseIdText, caseIdText, caseIdText, caseIdText, caseDetails, caseOperatorDetails, caseDetails, caseOperatorDetails]" not in database:
    raise SystemExit("C01 case query arguments must match the scoped predicates")
# Dart builds this SQL predicate from adjacent quoted string fragments.
# Join the literals inside the production query before checking its semantics.
query_source_for_purge = database.split("Future<List<Map<String, Object?>>> getCaseAuditEvents(", 1)[1].split(
    "Future<Database> _openEncrypted", 1
)[0]
query_sql_for_purge = "".join(re.findall(r'"([^"]*)"', query_source_for_purge))
if "SELECT entity_id FROM audit_events WHERE (details_json = ? OR details_json LIKE ?) AND event_type = 'witness.purged'" not in query_sql_for_purge:
    raise SystemExit("Purged witness history must remain linked through its case-scoped purge event")

# Execute the production predicate to verify that the additional argument
# does not expose lifecycle events from other cases or unrelated hearings.
query = database.split("Future<List<Map<String, Object?>>> getCaseAuditEvents(", 1)[1]
predicate_source = query.split("where:", 1)[1].split("whereArgs:", 1)[0]
predicate = "".join(re.findall(r'"([^"]*)"', predicate_source))
with sqlite3.connect(":memory:") as conn:
    conn.execute("CREATE TABLE audit_events(id INTEGER, entity_type TEXT, entity_id TEXT, event_type TEXT, details_json TEXT)")
    conn.execute("CREATE TABLE witnesses(id INTEGER, case_id INTEGER)")
    conn.executemany("INSERT INTO witnesses VALUES (?, ?)", [(11, 7), (12, 8), (14, 7), (15, 7)])
    conn.executemany("INSERT INTO audit_events VALUES (?, ?, ?, ?, ?)", [
        (1, "witness", "11", "witness.observation_recorded", '{"case_id":7,"kind":"attendance"}'),
        (2, "witness", "12", "witness.purged", '{"case_id":8}'),
        (3, "hearing", "13", "hearing.created", '{"case_id":7}'),
        (4, "witness", "14", "witness.archived", '{"case_id":7}'),
        (5, "case", "7", "case.created", "{}"),
        (6, "witness", "15", "witness.reminder_updated", '{"case_id":7}'),
        (7, "witness", "16", "witness.created", '{"case_id":7}'),
        (8, "witness", "16", "witness.purged", '{"case_id":7}'),
        (9, "witness", "16", "witness.observation_recorded", '{"case_id":7,"kind":"cross"}'),
        (10, "witness", "17", "witness.purged", '{"case_id":8}'),
        (11, "witness", "18", "witness.purged", '{"case_id":7,"operator_label":"test"}'),
        (12, "attachment", "19", "attachment.created", '{"case_id":7,"operator_label":"test"}'),
        (13, "attachment", "20", "attachment.created", '{"case_id":70,"operator_label":"test"}'),
    ])
    predicate = predicate.replace("$tableWitnesses", "witnesses")
    assert conn.execute("SELECT id FROM audit_events WHERE " + predicate + " ORDER BY id",
        ("7", "7", "7", "7", '{"case_id":7}', '{"case_id":7,"operator_label":%', '{"case_id":7}', '{"case_id":7,"operator_label":%')).fetchall() == [
            (1,), (4,), (5,), (6,), (7,), (8,), (9,), (11,), (12,)
        ]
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
    "witness.created", "witness.updated", "witness.observation_recorded",
    "witness.reminder_updated", "attachment.created",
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
