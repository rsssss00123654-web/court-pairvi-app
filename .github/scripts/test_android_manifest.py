#!/usr/bin/env python3
"""Regression tests for Flutter Android embedding and notification manifest setup."""
from pathlib import Path
import sys
import tempfile
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
from configure_android_manifest import configure_manifest

ANDROID = "{http://schemas.android.com/apk/res/android}"

def check(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(message)

with tempfile.TemporaryDirectory() as temp:
    manifest = Path(temp) / "AndroidManifest.xml"
    manifest.write_text(
        """<manifest xmlns:android="http://schemas.android.com/apk/res/android"
        package="com.example.test">
          <application android:name="io.flutter.app.FlutterApplication">
            <meta-data android:name="flutterEmbedding" android:value="1" />
            <receiver android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver" />
          </application>
        </manifest>""",
        encoding="utf-8",
    )

    # Running twice must remain safe: no duplicate permissions, metadata or receivers.
    configure_manifest(manifest)
    configure_manifest(manifest)
    root = ET.parse(manifest).getroot()
    app = root.find("application")
    check(app is not None, "application element missing")
    check(app.get(ANDROID + "name") != "io.flutter.app.FlutterApplication",
          "legacy FlutterApplication remains configured")
    embeddings = [item for item in app.findall("meta-data")
                  if item.get(ANDROID + "name") == "flutterEmbedding"]
    check(len(embeddings) == 1 and embeddings[0].get(ANDROID + "value") == "2",
          "Flutter v2 embedding marker was not set exactly once")

    permissions = [item.get(ANDROID + "name") for item in root.findall("uses-permission")]
    child_tags = [child.tag for child in list(root)]
    application_index = child_tags.index("application")
    for permission in (
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.RECEIVE_BOOT_COMPLETED",
        "android.permission.USE_BIOMETRIC",
        "android.permission.INTERNET",
        "android.permission.REQUEST_INSTALL_PACKAGES",
    ):
        check(permissions.count(permission) == 1,
              f"permission must exist exactly once: {permission}")
        permission_indices = [
            index for index, child in enumerate(list(root))
            if child.tag == "uses-permission"
            and child.get(ANDROID + "name") == permission
        ]
        check(permission_indices[0] < application_index,
              f"permission must precede application: {permission}")

    receivers = {
        item.get(ANDROID + "name"): item for item in app.findall("receiver")
    }
    scheduled = "com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver"
    boot = "com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver"
    check(scheduled in receivers and boot in receivers,
          "scheduled notification receivers are missing")
    check(receivers[scheduled].get(ANDROID + "exported") == "false",
          "scheduled receiver must not be exported")
    check(receivers[boot].get(ANDROID + "exported") == "false",
          "boot receiver must not be exported")
    actions = {
        action.get(ANDROID + "name")
        for intent_filter in receivers[boot].findall("intent-filter")
        for action in intent_filter.findall("action")
    }
    check({
        "android.intent.action.BOOT_COMPLETED",
        "android.intent.action.MY_PACKAGE_REPLACED",
    }.issubset(actions), "boot recovery actions are incomplete")

print("Android manifest embedding/receiver regression tests passed.")
