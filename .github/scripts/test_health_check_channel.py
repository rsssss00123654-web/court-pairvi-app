#!/usr/bin/env python3
"""Smoke-test S07's generated Android health and vault verification channels."""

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

print("S07 generated Android health and no-plaintext vault verification smoke tests passed.")
