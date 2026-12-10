#!/usr/bin/env python3
"""Regression checks: recent activity is intentionally hidden from the dashboard."""
from pathlib import Path

root = Path(__file__).resolve().parents[2]
home = (root / "app/lib/screens/home_screen.dart").read_text(encoding="utf-8")
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
audit = (root / "app/lib/services/audit_trail_service.dart").read_text(encoding="utf-8")

for removed in (
    "RecentActivityItem",
    "_recentActivity",
    "_loadRecentActivity",
    "_recentActivitySection",
    "हाल की गतिविधियाँ",
):
    if removed in home:
        raise SystemExit(f"Dashboard still contains the removed recent-activity UI: {removed}")

if "getAuditEvents(" in home:
    raise SystemExit("Dashboard still loads audit events for the removed activity panel")

# Hiding the dashboard panel must not delete or disable the durable audit history.
if "getAuditEvents({int limit = 100})" not in database:
    raise SystemExit("The existing audit-event read API was removed")
if "append(" not in audit or "verifyDatabase" not in audit:
    raise SystemExit("Audit recording or verification capability is missing")

print("Dashboard recent-activity removal checks passed; audit history remains available.")
