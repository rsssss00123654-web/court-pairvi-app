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
    """Read direct dependency keys without letting YAML comments end the section."""
    lines = pubspec.splitlines()
    section_start = None
    for index, line in enumerate(lines):
        if re.match(r"^dependencies:\s*(?:#.*)?$", line):
            section_start = index + 1
            break
    if section_start is None:
        raise ValueError("pubspec.yaml dependencies section is missing")

    names = []
    for line in lines[section_start:]:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        # A non-comment, column-zero key begins the next top-level YAML section.
        if not line[0].isspace():
            break
        item = re.match(r"^  ([A-Za-z0-9_-]+):(?:\s|$)", line)
        if item:
            names.append(item.group(1))
    return names

def audit(manifest_path: Path, pubspec_path: Path) -> list[str]:
    root = ET.parse(manifest_path).getroot()
    declared_permissions = set()
    # Both elements request permissions; SDK-qualified declarations must not
    # bypass the same allowlist as ordinary uses-permission entries.
    for tag in ("uses-permission", "uses-permission-sdk-23"):
        declared_permissions.update(
            item.get(ANDROID + "name", "") for item in root.findall(tag)
        )
    declared = sorted(declared_permissions)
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
