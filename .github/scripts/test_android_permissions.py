#!/usr/bin/env python3
"""Regression tests for S06 Android permission and SDK policy."""
from pathlib import Path
import sys
import tempfile
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
from audit_android_permissions import audit

ANDROID = "http://schemas.android.com/apk/res/android"

def write_manifest(path: Path, permissions: list[str], permission_tag: str = "uses-permission") -> None:
    root = ET.Element("manifest")
    for permission in permissions:
        ET.SubElement(root, permission_tag, {f"{{{ANDROID}}}name": permission})
    ET.SubElement(root, "application")
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)

def assert_audit_rejects(manifest: Path, pubspec: Path, expected_message: str, expected_name: str) -> None:
    try:
        audit(manifest, pubspec)
        raise AssertionError(f"expected audit to reject {expected_name}")
    except ValueError as error:
        assert expected_message in str(error), str(error)
        assert expected_name in str(error), str(error)

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    manifest = root / "AndroidManifest.xml"
    pubspec = root / "pubspec.yaml"
    pubspec.write_text(
        "dependencies:\n  flutter:\n    sdk: flutter\n"
        "  image_picker: ^1.1.2\n  file_picker: ^8.1.2\n"
        "  flutter_local_notifications: ^17.2.2\n",
        encoding="utf-8",
    )
    write_manifest(manifest, [
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.RECEIVE_BOOT_COMPLETED",
        "android.permission.USE_BIOMETRIC",
        "android.permission.INTERNET",
        "android.permission.RECORD_AUDIO",
        "android.permission.REQUEST_INSTALL_PACKAGES",
    ])
    assert len(audit(manifest, pubspec)) == 6

    # Foreground dictation does not authorize a background recording service.
    write_manifest(manifest, ["android.permission.FOREGROUND_SERVICE_MICROPHONE"])
    assert_audit_rejects(
        manifest, pubspec, "Unexpected Android permissions", "FOREGROUND_SERVICE_MICROPHONE"
    )

    # Broad media/storage and unrelated sensitive permissions must be rejected.
    write_manifest(manifest, ["android.permission.READ_EXTERNAL_STORAGE"])
    assert_audit_rejects(
        manifest, pubspec, "Unexpected Android permissions", "READ_EXTERNAL_STORAGE"
    )

    # SDK-qualified declarations are also permission requests and must be audited.
    write_manifest(
        manifest,
        ["android.permission.READ_CONTACTS"],
        permission_tag="uses-permission-sdk-23",
    )
    assert_audit_rejects(
        manifest, pubspec, "Unexpected Android permissions", "READ_CONTACTS"
    )

    write_manifest(manifest, ["android.permission.POST_NOTIFICATIONS"])

    # Top-level comments must not hide dependencies; four-space YAML indentation
    # is valid and must be handled just like the usual two-space formatting.
    pubspec.write_text(
        "dependencies:\n    flutter:\n      sdk: flutter\n"
        "# This comment must not terminate the dependencies section.\n"
        "    firebase_analytics: ^1.0.0\n",
        encoding="utf-8",
    )
    assert_audit_rejects(
        manifest, pubspec, "telemetry/analytics/advertising SDK", "firebase_analytics"
    )

    # Common ad SDKs, including Google Mobile Ads, must not bypass the SDK audit.
    pubspec.write_text(
        "dependencies:\n  flutter:\n    sdk: flutter\n"
        "  google_mobile_ads: ^5.0.0\n",
        encoding="utf-8",
    )
    assert_audit_rejects(
        manifest, pubspec, "telemetry/analytics/advertising SDK", "google_mobile_ads"
    )

print("S06 permission and SDK audit regression tests passed.")
