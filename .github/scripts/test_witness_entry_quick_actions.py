#!/usr/bin/env python3
"""Regression checks for direct witness detail entry actions."""
from pathlib import Path

root = Path(__file__).resolve().parents[2]
screen = (root / "app/lib/screens/witness_history_screen.dart").read_text(encoding="utf-8")
events = (root / "app/lib/models/witness_event.dart").read_text(encoding="utf-8")

if "Future<void> _add(String kind) async" not in screen:
    raise SystemExit("Witness detail form must receive its kind from a direct action")
if "विवरण का प्रकार" in screen:
    raise SystemExit("The repetitive detail-kind dropdown is still present")
if "title: Text('${WitnessEvent.kindLabels[kind]} दर्ज करें')" not in screen:
    raise SystemExit("The direct form title must identify the selected detail kind")
if "WitnessEvent.kindLabels.entries.map((entry) => ActionChip(" not in screen:
    raise SystemExit("Direct witness detail actions are missing")
if "onPressed: _busy ? null : () => _add(entry.key)" not in screen:
    raise SystemExit("Direct actions are not wired to the detail form")
for label in ("उपस्थिति", "मुख्य परीक्षा", "जिरह", "पुनः परीक्षा", "समन", "साक्षी की स्थिति", "श्रेणी"):
    if label not in events:
        raise SystemExit(f"Missing direct witness detail action: {label}")

print("Direct witness detail entry checks passed.")
