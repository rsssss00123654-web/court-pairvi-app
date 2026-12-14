#!/usr/bin/env python3
"""Regression contract for bounded on-device OCR and unchanged release signing."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as directory:
    activity = Path(directory) / "MainActivity.kt"
    activity.write_text(
        "package com.example.pairvi\n"
        "import io.flutter.embedding.android.FlutterFragmentActivity\n"
        "class MainActivity : FlutterFragmentActivity()\n", encoding="utf-8"
    )
    command = ["python3", str(ROOT / ".github/scripts/configure_vault_crypto.py"), str(activity)]
    subprocess.run(command, check=True)
    channel = activity.parent / "PairviLocalOcrChannel.kt"
    first = channel.read_text(encoding="utf-8")
    first_activity = activity.read_text(encoding="utf-8")
    subprocess.run(command, check=True)
    assert first == channel.read_text(encoding="utf-8")
    assert first_activity == activity.read_text(encoding="utf-8")
    assert first_activity.count("PairviLocalOcrChannel.register(this, flutterEngine)") == 1
    assert first.startswith("package com.example.pairvi\n")
    for required in (
        "DevanagariTextRecognizerOptions", '"status" -> finish(true)',
        '"selfTest" -> selfTest(recognizer, ::finish)',
        "Bitmap.createBitmap(1100, 270", 'canvas.drawText("अपराध संख्या 125/2026"',
        'canvas.drawText("CJM-18"', "recognizeBitmap(sample, recognizer, finish)",
        "recognizeBitmap(image, recognizer, finish)",
        "InputImage.fromBitmap(image, 0)", "MAX_BYTES", "MAX_SIDE",
        "MAX_BOXES", "recognizer.close()", "bitmap?.recycle()",
    ):
        assert required in first, required
    for forbidden in ("HttpURLConnection", "FileOutputStream", "android.util.Log",
                      "vision.googleapis.com", "ModuleInstall", "areModulesAvailable",
                      "installModules", '"download"'):
        assert forbidden not in first, forbidden

workflow = (ROOT / ".github/workflows/main.yml").read_text(encoding="utf-8")
assert workflow.count('              implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")') == 1
assert "test_local_ocr_channel.py" in workflow
assert 'implementation("com.google.android.gms:play-services-mlkit-text-recognition' not in workflow
print("Local OCR bridge generation and dependency contract passed.")
