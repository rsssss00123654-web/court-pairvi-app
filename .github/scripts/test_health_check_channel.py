#!/usr/bin/env python3
"""Check native bridge generation, privacy contracts and repeatable setup."""

from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
CONFIGURE = ROOT / ".github/scripts/configure_vault_crypto.py"

with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    activity = work / "MainActivity.kt"
    activity.write_text(
        "package com.example.pairvi\n"
        "import io.flutter.embedding.android.FlutterFragmentActivity\n"
        "class MainActivity : FlutterFragmentActivity()\n",
        encoding="utf-8",
    )
    subprocess.run(["python3", str(CONFIGURE), str(activity)], check=True)
    activity_source = activity.read_text(encoding="utf-8")
    generated_sources = {
        path.name: path.read_text(encoding="utf-8")
        for path in work.glob("*.kt")
    }
    subprocess.run(["python3", str(CONFIGURE), str(activity)], check=True)
    assert generated_sources == {
        path.name: path.read_text(encoding="utf-8")
        for path in work.glob("*.kt")
    }, "Repeated native setup changed or duplicated the generated host"
    assert activity_source.count("override fun configureFlutterEngine") == 1
    channel_path = work / "HealthCheckChannel.kt"
    if "HealthCheckChannel.register(this, flutterEngine)" not in activity_source:
        raise SystemExit("S07 health channel is not registered")
    if not channel_path.is_file():
        raise SystemExit("S07 health channel source was not generated")
    channel_source = channel_path.read_text(encoding="utf-8")
    for required in ("MethodChannel", "StatFs", "availableStorageBytes", "availableBytes"):
        if required not in channel_source:
            raise SystemExit(f"Missing S07 native storage capability: {required}")

    vault_channel = work / "DocumentVaultChannel.kt"
    vault_source = vault_channel.read_text(encoding="utf-8")
    for required in ("verifyFile", "newDecryptingChannel", "private fun drain", "allocateDirect"):
        if required not in vault_source:
            raise SystemExit(f"Missing no-plaintext vault verification capability: {required}")
    if "FileOutputStream" in vault_source[vault_source.index("private fun verifyFile"):vault_source.index("private fun transform")]:
        raise SystemExit("Vault verification must not write decrypted plaintext to disk")

    voice_source = (work / "PairviVoiceChannel.kt").read_text(encoding="utf-8")
    assert "PairviVoiceChannel.register(this, flutterEngine)" in activity_source
    assert "PairviVoiceChannel.onPermissionResult(this, requestCode, grantResults)" in activity_source
    for lifecycle in ("onStop", "onDestroy"):
        start = activity_source.index(f"override fun {lifecycle}()")
        end = activity_source.index("\n    }", start)
        assert "PairviVoiceChannel.cancel(this)" in activity_source[start:end], (
            f"{lifecycle} must end foreground dictation"
        )
    assert "SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)" in voice_source
    assert "SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)" in voice_source
    assert "Build.VERSION.SDK_INT < 31" in voice_source
    assert "SpeechRecognizer.createSpeechRecognizer(" not in voice_source, (
        "An unavailable local recognizer must not fall back to a network service"
    )
    assert "requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION)" in voice_source
    assert 'result.error("BUSY"' in voice_source
    assert "owner !== activity" in voice_source
    assert "if (generation != token) return" in voice_source
    assert "handler.postDelayed(it, 45000L)" in voice_source
    assert "handler.removeCallbacks(it)" in voice_source
    assert "text.length > 12000" in voice_source
    assert "recognizer?.cancel()" in voice_source
    assert "recognizer?.destroy()" in voice_source

    # A setup rerun must fail closed instead of erasing custom host logic.
    custom_source = (
        "package com.example.pairvi\n"
        "import io.flutter.embedding.android.FlutterFragmentActivity\n"
        "class MainActivity : FlutterFragmentActivity() {\n"
        "    fun customNativeOperation() = 1\n"
        "}\n"
    )
    activity.write_text(custom_source, encoding="utf-8")
    rejected = subprocess.run(
        ["python3", str(CONFIGURE), str(activity)], capture_output=True, text=True
    )
    assert rejected.returncode != 0
    assert "unexpected body" in rejected.stderr
    assert activity.read_text(encoding="utf-8") == custom_source

print("Generated Android health, vault, foreground voice and repeatable setup checks passed.")
