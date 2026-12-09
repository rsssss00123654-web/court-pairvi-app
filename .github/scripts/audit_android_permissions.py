#!/usr/bin/env python3
"""S06 audit: keep Android runtime permissions minimal and review direct SDKs."""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

ANDROID = "{http://schemas.android.com/apk/res/android}"
ALLOWED_PERMISSIONS = {
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.RECEIVE_BOOT_COMPLETED",
    "android.permission.USE_BIOMETRIC",
    "android.permission.CAMERA",
}
FORBIDDEN_SDK_PATTERNS = (
    r"firebase", r"analytics", r"crashlytics", r"sentry", r"amplitude",
    r"mixpanel", r"posthog", r"appsflyer", r"adjust_sdk", r"facebook_app_events",
    r"segment", r"datadog", r"newrelic", r"appcenter",
)

def direct_dependencies(pubspec: str) -> list[str]:
    match = re.search(r"(?ms)^dependencies:\s*\n(.*?)(?=^\S|\Z)", pubspec)
    if not match:
        raise ValueError("pubspec.yaml dependencies section is missing")
    names = []
    for line in match.group(1).splitlines():
        item = re.match(r"^  ([A-Za-z0-9_]+):", line)
        if item and item.group(1) != "flutter":
            names.append(item.group(1))
    return names

def audit(manifest_path: Path, pubspec_path: Path) -> list[str]:
    root = ET.parse(manifest_path).getroot()
    declared = sorted({
        item.get(ANDROID + "name", "")
        for item in root.findall("uses-permission")
    })
    unexpected = sorted(set(declared) - ALLOWED_PERMISSIONS)
    if unexpected:
        raise ValueError("Unexpected Android permissions: " + ", ".join(unexpected))

    dependencies = direct_dependencies(pubspec_path.read_text(encoding="utf-8"))
    suspicious = [
        name for name in dependencies
        if any(re.search(pattern, name, re.IGNORECASE) for pattern in FORBIDDEN_SDK_PATTERNS)
    ]
    if suspicious:
        raise ValueError("Unapproved telemetry/analytics SDK dependency: " + ", ".join(suspicious))
    return declared

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: audit_android_permissions.py <AndroidManifest.xml> <pubspec.yaml>")
    try:
        permissions = audit(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ET.ParseError, ValueError) as error:
        raise SystemExit(f"S06 permission/SDK audit failed: {error}") from error
    print("S06 Android permission audit passed.")
    print("Declared permissions: " + (", ".join(permissions) if permissions else "none"))
    print("Direct SDK/dependency inventory reviewed; no known analytics/ads/crash telemetry SDK detected.")
