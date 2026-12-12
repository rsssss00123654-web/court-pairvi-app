#!/usr/bin/env python3
"""Regression checks for direct witness detail entry actions."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[2]
screen = (root / "app/lib/screens/witness_history_screen.dart").read_text(encoding="utf-8")
events = (root / "app/lib/models/witness_event.dart").read_text(encoding="utf-8")

if "Future<void> _add(String kind) async" not in screen:
    raise SystemExit("Witness detail form must receive its kind from a direct action")
if "विवरण का प्रकार" in screen:
    raise SystemExit("The repetitive detail-kind dropdown is still present")
if "title: Text('${WitnessEvent.kindLabels[kind]} दर्ज करें')" not in screen:
    raise SystemExit("The direct form title must identify the selected detail kind")
# Four readable groups retain all seven event forms, with read-only gating.
for required in (
    "class WitnessHistoryActions", "onAdd: _add", "onPressed: enabled ? () => onAdd(kind) : null",
    "kind: 'attendance'", "kind: 'summons'", "['chief', 'cross', 'reexam']",
    "_entry(context, 'disposition')", "_entry(context, 'category')",
    "AppChoiceGroup<String>", "String? status;", "status != null &&",
):
    if required not in screen:
        raise SystemExit(f"Direct/tick witness action contract missing: {required}")
for label in ("उपस्थिति", "मुख्य परीक्षा", "जिरह", "पुनः परीक्षा", "समन", "साक्षी की स्थिति", "श्रेणी"):
    if label not in events:
        raise SystemExit(f"Missing direct witness detail action: {label}")

print("Direct witness detail entry checks passed.")

# Save-button guidance: hearing-linked records need an existing hearing; absence
# and other exceptional states require a reason before saving.
for required in (
    "final hasHearings = widget.hearings.any((h) => h.id != null);",
    "if (requiresHearing && hasHearings)",
    "इस विवरण को सुरक्षित करने से पहले मुकदमे के",
    "कारण / टिप्पणी *",
    "इस स्थिति के लिए कारण लिखना अनिवार्य है।",
    "onChanged: (value) => setDlg(() => reason = value),",
):
    if required not in screen:
        raise SystemExit(f"Missing witness save validation guidance: {required}")

reason_statuses = re.search(
    r"final\s+requiresReason\s*=\s*const\s*\[(.*?)\]\s*\.contains\(status\)",
    screen,
    re.DOTALL,
)
if reason_statuses is None or set(re.findall(r"'([^']+)'", reason_statuses.group(1))) != {
    "absent", "exempted", "failed", "returned", "cancelled"
}:
    raise SystemExit("Exceptional witness states must still require an explicit reason")
if not re.search(r"onPressed:\s*canSave\s*\?\s*\(\)", screen):
    raise SystemExit("Witness save must remain gated by required hearing and reason validation")

print("Witness save validation guidance checks passed.")
