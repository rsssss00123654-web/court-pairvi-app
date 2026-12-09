#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 C01 case timeline audit integration."""
from pathlib import Path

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
if "_auditTimelineUnavailable" not in screen:
    raise SystemExit("C01 audit timeline failure state is missing")
if "सुनवाई / कार्यवाही इतिहास" not in screen or "रिकॉर्ड बदलाव" not in screen:
    raise SystemExit("C01 must retain hearing history and show audit changes separately")
if "event['details_json']" in model or "event['entity_id']" in model:
    raise SystemExit("C01 presentation model must not read raw audit payload or entity IDs")
for event_type in (
    "case.created", "case.updated", "case.imported",
    "accused.replaced", "witnesses.replaced",
    "witness.created", "attachment.created",
):
    if event_type not in model:
        raise SystemExit(f"C01 safe event label missing: {event_type}")

print("C01 case timeline regression checks passed.")
