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
    ])
    assert len(audit(manifest, pubspec)) == 3

    # Broad media/storage and unrelated sensitive permissions must be rejected.
    write_manifest(manifest, ["android.permission.READ_EXTERNAL_STORAGE"])
    try:
        audit(manifest, pubspec)
        raise AssertionError("broad storage permission was accepted")
    except ValueError as error:
        assert "Unexpected Android permissions" in str(error)

    # SDK-qualified declarations are also permission requests and must be audited.
    write_manifest(
        manifest,
        ["android.permission.READ_CONTACTS"],
        permission_tag="uses-permission-sdk-23",
    )
    try:
        audit(manifest, pubspec)
        raise AssertionError("SDK-qualified permission was accepted")
    except ValueError as error:
        assert "Unexpected Android permissions" in str(error)
        assert "READ_CONTACTS" in str(error)

    # Comments inside dependencies must not hide later telemetry SDK entries.
    write_manifest(manifest, ["android.permission.POST_NOTIFICATIONS"])
    pubspec.write_text(
        "dependencies:\n  flutter:\n    sdk: flutter\n"
        "# A column-zero YAML comment must not terminate this section.\n"
        "  firebase_analytics: ^1.0.0\n",
        encoding="utf-8",
    )
    try:
        audit(manifest, pubspec)
        raise AssertionError("analytics SDK after top-level comment was accepted")
    except ValueError as error:
        assert "telemetry/analytics SDK" in str(error)
        assert "firebase_analytics" in str(error)

print("S06 permission and SDK audit regression tests passed.")
