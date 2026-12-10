#!/usr/bin/env python3
"""Regression checks for Blueprint V2.4 D06 recent dashboard activity."""
from pathlib import Path

root = Path(__file__).resolve().parents[2]
home = (root / "app/lib/screens/home_screen.dart").read_text(encoding="utf-8")
model = (root / "app/lib/models/recent_activity_item.dart").read_text(encoding="utf-8")
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
lock = (root / "app/lib/main.dart").read_text(encoding="utf-8")

if "DatabaseHelper.instance.getAuditEvents(" not in home:
    raise SystemExit("D06 dashboard does not read the existing audit history")
if "limit: _recentActivityLimit" not in home or "_recentActivityLimit = 8" not in home:
    raise SystemExit("D06 recent activity is not bounded to the expected latest entries")
if "RecentActivityItem.fromAuditEvent" not in home:
    raise SystemExit("D06 dashboard does not use the safe audit-event presentation model")
if "generation != _recentActivityLoadGeneration" not in home:
    raise SystemExit("D06 audit loads do not guard against stale asynchronous results")
if "_recentActivityUnavailable" not in home or "अभी तक कोई गतिविधि दर्ज नहीं है।" not in home:
    raise SystemExit("D06 activity error/empty states are missing")
if "हाल की गतिविधियाँ" not in home:
    raise SystemExit("D06 dashboard recent activity section is missing")

# UI presentation must use an allow-list of labels and intentionally omit
# entity IDs and raw details, which may contain case names and personal data.
for sensitive_field in ("event['entity_id']", "event['details_json']"):
    if sensitive_field in model:
        raise SystemExit(f"Recent activity model exposes a sensitive field: {sensitive_field}")
for event_type in (
    "case.created",
    "case.updated",
    "case_draft.created",
    "case_draft.updated",
    "case_draft.deleted",
    "case_draft.activated",
    "hearing.created",
    "witness.created",
    "attachment.created",
    "task.completed",
    "backup.export",
    "backup.restored",
    "report.exported",
):
    if event_type not in model:
        raise SystemExit(f"Recent activity label mapping is missing {event_type}")

if "getAuditEvents({int limit = 100})" not in database:
    raise SystemExit("D06 changed or removed the existing bounded audit-event API")
if "AppLockScreen" in lock or "DeviceAuthenticationService" in lock or "_isLocked" in lock:
    raise SystemExit("The removed mandatory app lock is still wired into the app")

print("D06 recent activity regression checks passed.")
