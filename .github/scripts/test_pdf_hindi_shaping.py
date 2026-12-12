#!/usr/bin/env python3
"""Regression checks that every case-report PDF uses HarfBuzz-shaped Hindi."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[2]
typography = (root / "app/lib/utils/pdf_typography.dart").read_text(encoding="utf-8")
officer = (root / "app/lib/utils/officer_report_pdf.dart").read_text(encoding="utf-8")
officer_screen = (root / "app/lib/screens/officer_report_screen.dart").read_text(encoding="utf-8")
if "OfficerReportPdf.build(" not in officer_screen:
    raise SystemExit("Officer report screen must use the shared custom PDF builder")
report = (root / "app/lib/utils/pdf_report_helper.dart").read_text(encoding="utf-8")
pubspec = (root / "app/pubspec.yaml").read_text(encoding="utf-8")
workflow = (root / ".github/workflows/main.yml").read_text(encoding="utf-8")
test = (root / "app/test/pdf_hindi_shaping_test.dart").read_text(encoding="utf-8")

for token in (
    "package:pdf_text_shaper/pdf_text_shaper.dart",
    "ShapedFont.fromBytes",
    "ShapedText(",
    "ShapedTextStyle(",
    "preserveUnicodeText: true",
    "regularFont.dispose()",
    "boldFont.dispose()",
    "pw.Table(",
):
    if token not in typography:
        raise SystemExit(f"Shared PDF typography is missing required shaping behavior: {token}")

for path, source in (
    ("officer_report_pdf.dart", officer),
    ("pdf_report_helper.dart", report),
    ("pending_summons_pdf.dart", (root / "app/lib/utils/pending_summons_pdf.dart").read_text(encoding="utf-8")),
):
    if "PdfTypography.load()" not in source or "typography.table(" not in source:
        raise SystemExit(f"{path} is not using the shared shaped-text PDF renderer")
    if "TableHelper.fromTextArray" in source or "rootBundle.load('assets/fonts/Hind-" in source:
        raise SystemExit(f"{path} still uses the unshaped PDF text path")

if "pdf_text_shaper: ^1.1.1" not in pubspec or "pdf: ^3.13.1" not in pubspec:
    raise SystemExit("HarfBuzz PDF dependencies are missing")
sdk_range = re.search(r"(?m)^  sdk: '>=([0-9]+\.[0-9]+\.[0-9]+) <4\.0\.0'$", pubspec)
if not sdk_range or not (3, 13, 0) <= tuple(map(int, sdk_range[1].split("."))) < (4, 0, 0):
    raise SystemExit("Dart SDK constraint does not satisfy pdf_text_shaper")
if "flutter-version: '3.50.2'" not in workflow:
    raise SystemExit("CI Flutter SDK does not include the required Dart SDK")
for sample in ("क्षत्रिय", "नियुक्ति", "प्राधिकारी", "गवाही", "तामील"):
    if sample not in test:
        raise SystemExit(f"PDF shaping test is missing difficult Devanagari sample: {sample}")

print("Hindi PDF shaping integration checks passed.")
