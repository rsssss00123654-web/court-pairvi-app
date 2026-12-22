#!/usr/bin/env python3
"""Detect stale production imports and report large identical Dart code blocks."""
from pathlib import Path
from collections import defaultdict
import re

root = Path(__file__).resolve().parents[2] / "app/lib"
sources = sorted(root.rglob("*.dart"))
windows = defaultdict(list)
for path in sources:
    content = path.read_text(encoding="utf-8")
    for target in re.findall(r"(?m)^\s*(?:import|export|part)\s+['\"]([^'\"]+)['\"]", content):
        if target.startswith("package:court_pairvi_register/"):
            target_path = root / target.removeprefix("package:court_pairvi_register/")
        elif target.startswith(("dart:", "package:")):
            continue
        else:
            target_path = path.parent / target
        if not target_path.is_file():
            raise SystemExit(f"Unresolved source import: {path.relative_to(root)}: {target}")
    lines = [(i, re.sub(r"\s+", " ", line.strip()))
             for i, line in enumerate(content.splitlines(), 1)
             if line.strip() and not line.strip().startswith(("//", "import ", "export "))]
    for i in range(len(lines) - 11):
        chunk = tuple(text for _, text in lines[i:i + 12])
        if len(set(chunk)) >= 7 and sum(map(len, chunk)) >= 200:
            windows[chunk].append((path.relative_to(root), lines[i][0]))
duplicates = [locations for locations in windows.values() if len(locations) > 1]
print(f"Examined {len(sources)} Dart sources; {len(duplicates)} repeated 12-line windows (advisory).")
for locations in duplicates[:15]:
    print("Repeated:", ", ".join(f"{p}:{line}" for p, line in locations[:4]))
