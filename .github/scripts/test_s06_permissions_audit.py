#!/usr/bin/env python3
"""S06: audit effective Android permissions and app-side network/SDK access."""
from __future__ import annotations

import argparse
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[2]
ANDROID_NS = "{http://schemas.android.com/apk/res/android}"

REQUIRED_PERMISSIONS = {
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.RECEIVE_BOOT_COMPLETED",
    "android.permission.USE_BIOMETRIC",
}
# Optional only where a reviewed feature/plugin actually needs them.
OPTIONAL_PERMISSIONS = {
    "android.permission.CAMERA",
    "android.permission.VIBRATE",
    "android.permission.USE_FINGERPRINT",
}
ALLOWED_PERMISSIONS = REQUIRED_PERMISSIONS | OPTIONAL_PERMISSIONS

ALLOWED_EXTERNAL_HOSTS = {
    "services.ecourts.gov.in",  # user-opened public court-services page
    "wa.me",                    # user-confirmed WhatsApp handoff
}
FORBIDDEN_DEPENDENCIES = {
    "http", "dio", "firebase_core", "firebase_analytics",
    "firebase_crashlytics", "sentry_flutter", "google_mobile_ads",
    "facebook_app_events", "amplitude_flutter", "mixpanel_flutter",
    "appsflyer_sdk", "adjust_sdk",
}
FORBIDDEN_IMPORT = re.compile(
    r"package:(?:http|dio|firebase_core|firebase_analytics|firebase_crashlytics|"
    r"sentry_flutter|google_mobile_ads|facebook_app_events|amplitude_flutter|"
    r"mixpanel_flutter|appsflyer_sdk|adjust_sdk)(?:/|:)",
    re.IGNORECASE,
)
FORBIDDEN_API = re.compile(
    r"\b(?:HttpClient|Dio|FirebaseAnalytics|FirebaseCrashlytics|Sentry|"
    r"Amplitude|Mixpanel|MobileAds)\b|Socket\.connect|WebSocket\.connect|"
    r"\bhttp\.(?:get|post|put|delete)\s*\(",
    re.IGNORECASE,
)
URL_PATTERN = re.compile(r"https?://[A-Za-z0-9.-]+(?::\d+)?(?:/[^\s\"'<>)]*)?", re.IGNORECASE)


def check(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def permission_names(manifest_path: Path) -> list[str]:
    root = ET.parse(manifest_path).getroot()
    names: list[str] = []
    for tag in ("uses-permission", "uses-permission-sdk-23", "uses-permission-sdk-m"):
        for node in root.findall(tag):
            name = node.get(ANDROID_NS + "name")
            if name:
                names.append(name)
    return names


def audit_manifest(manifest_path: Path) -> list[str]:
    check(manifest_path.is_file(), f"Android manifest not found: {manifest_path}")
    names = permission_names(manifest_path)
    duplicates = sorted({name for name in names if names.count(name) > 1})
    check(not duplicates, f"Duplicate permission declarations: {', '.join(duplicates)}")
    actual = set(names)
    missing = sorted(REQUIRED_PERMISSIONS - actual)
    unexpected = sorted(actual - ALLOWED_PERMISSIONS)
    check(not missing, f"Required S06 permissions missing: {', '.join(missing)}")
    check(
        not unexpected,
        "Unapproved Android permissions (review dependency manifest): "
        + ", ".join(unexpected),
    )
    return sorted(actual)


def audit_network_and_sdks() -> None:
    pubspec = ROOT / "app" / "pubspec.yaml"
    workflow = ROOT / ".github" / "workflows" / "main.yml"
    lib = ROOT / "app" / "lib"
    check(pubspec.is_file() and workflow.is_file() and lib.is_dir(),
          "S06 audit inputs are missing")
    pubspec_text = pubspec.read_text(encoding="utf-8")
    workflow_text = workflow.read_text(encoding="utf-8")

    declared = {
        match.group(1)
        for match in re.finditer(r"(?m)^\s{2}([a-zA-Z0-9_]+)\s*:", pubspec_text)
    }
    forbidden_declared = sorted(declared & FORBIDDEN_DEPENDENCIES)
    check(
        not forbidden_declared,
        "Unapproved network/analytics SDK dependency: " + ", ".join(forbidden_declared),
    )

    # The app uses the bundled ML Kit model, not the Play-services unbundled
    # artifact that downloads its recognition model separately.
    check(
        'implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")'
        in workflow_text,
        "Bundled Devanagari ML Kit model dependency is missing or changed; re-audit offline behavior",
    )
    check(
        "play-services-mlkit-text-recognition-devanagari" not in workflow_text,
        "Unbundled Play-services Devanagari model dependency is not approved by S06",
    )

    dart_files = sorted(lib.rglob("*.dart"))
    check(bool(dart_files), "No app Dart source files found for network/SDK audit")
    external_hosts: set[str] = set()
    for source in dart_files:
        content = source.read_text(encoding="utf-8")
        for match in FORBIDDEN_IMPORT.finditer(content):
            raise ValueError(f"Unapproved network/SDK import in {source}: {match.group(0)}")
        for match in FORBIDDEN_API.finditer(content):
            raise ValueError(f"Unapproved network API/SDK use in {source}: {match.group(0)}")
        for match in URL_PATTERN.finditer(content):
            host = (urlsplit(match.group(0)).hostname or "").lower()
            if host:
                external_hosts.add(host)

    unexpected_hosts = sorted(external_hosts - ALLOWED_EXTERNAL_HOSTS)
    check(
        not unexpected_hosts,
        "New external endpoint requires S06 review: " + ", ".join(unexpected_hosts),
    )

    main_source = (lib / "main.dart").read_text(encoding="utf-8")
    check(
        "requestNotificationPermission" not in main_source
        and "requestNotificationsPermission" not in main_source,
        "Notification permission must not be requested during app startup",
    )

    home_source = (lib / "screens" / "home_screen.dart").read_text(encoding="utf-8")
    edit_start = home_source.find("Future<void> _editTask")
    edit_end = home_source.find("Future<void> _toggleTask", edit_start)
    check(edit_start >= 0 and edit_end > edit_start,
          "Could not verify task-save/notification ordering")
    edit_task = home_source[edit_start:edit_end]
    schedule_at = edit_task.find("NotificationHelper.scheduleTaskReminder")
    add_at = edit_task.find("DatabaseHelper.instance.addPairviTask")
    update_at = edit_task.find("DatabaseHelper.instance.updatePairviTask")
    check(
        schedule_at >= 0 and add_at >= 0 and update_at >= 0
        and add_at < schedule_at and update_at < schedule_at
        and "कार्य सहेज दिया गया, लेकिन रिमाइंडर सेट नहीं हुआ" in edit_task,
        "Task persistence must complete before optional notification permission/scheduling",
    )

    picker_source = (lib / "screens" / "case_form_screen.dart").read_text(encoding="utf-8")
    check(
        "img == null) return;" in picker_source
        and "res == null || res.files.isEmpty) return;" in picker_source,
        "Camera/file-picker cancellation must leave the pending case unchanged",
    )

    detail_source = (lib / "screens" / "case_detail_screen.dart").read_text(encoding="utf-8")
    method_start = detail_source.find("Future<void> _openWhatsApp")
    method_end = detail_source.find("@override", method_start)
    check(method_start >= 0 and method_end > method_start,
          "Could not verify WhatsApp disclosure flow")
    whatsapp_method = detail_source[method_start:method_end]
    dialog_at = whatsapp_method.find("showDialog<bool>")
    confirmation_guard_at = whatsapp_method.find("if (!mounted || confirmed != true) return;")
    launch_at = whatsapp_method.find("launchUrl")
    check(
        dialog_at >= 0 and confirmation_guard_at > dialog_at and launch_at > confirmation_guard_at,
        "Case-related WhatsApp handoff must show a disclosure and require confirmation",
    )


def self_test_policy() -> None:
    """Ensure the permission checker itself rejects excess permissions."""
    import tempfile

    valid = (
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
        '<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>'
        '<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>'
        '<uses-permission android:name="android.permission.USE_BIOMETRIC"/>'
        '</manifest>'
    )
    invalid = valid.replace(
        "</manifest>",
        '<uses-permission android:name="android.permission.INTERNET"/></manifest>',
    )
    with tempfile.TemporaryDirectory() as temp:
        manifest = Path(temp) / "AndroidManifest.xml"
        manifest.write_text(valid, encoding="utf-8")
        check(
            set(audit_manifest(manifest)) == REQUIRED_PERMISSIONS,
            "S06 permission allowlist self-test failed for a valid manifest",
        )
        manifest.write_text(invalid, encoding="utf-8")
        try:
            audit_manifest(manifest)
        except ValueError:
            pass
        else:
            raise ValueError("S06 permission allowlist did not reject INTERNET")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True, type=Path,
                        help="Effective merged release AndroidManifest.xml")
    args = parser.parse_args()
    try:
        self_test_policy()
        permissions = audit_manifest(args.manifest)
        audit_network_and_sdks()
    except (OSError, ET.ParseError, ValueError) as error:
        print(f"S06 audit FAILED: {error}", file=sys.stderr)
        return 1

    print("S06 audit PASSED")
    print("Effective Android permissions: " + ", ".join(permissions))
    print("App-side network/SDK check: no unapproved client, analytics, crash or ad SDK")
    print("External handoff hosts: " + ", ".join(sorted(ALLOWED_EXTERNAL_HOSTS)))
    print("Reminder denial/cancellation: core task and case entry remain independent")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
