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
    "android.permission.INTERNET",
    # User-initiated on-device speech recognition.
    "android.permission.RECORD_AUDIO",
    # Required for the user-initiated, SHA-256-verified GitHub APK update flow.
    "android.permission.REQUEST_INSTALL_PACKAGES",
}
FORBIDDEN_SDK_PATTERNS = (
    # Analytics, crash reporting and telemetry SDKs.
    r"firebase", r"analytics", r"crashlytics", r"sentry", r"amplitude",
    r"mixpanel", r"posthog", r"appsflyer", r"adjust_sdk", r"facebook_app_events",
    r"segment", r"datadog", r"newrelic", r"appcenter",
    # Common advertising and mediation SDK packages.
    r"google_mobile_ads", r"facebook_audience_network", r"admob",
    r"applovin", r"unity_ads", r"ironsource", r"chartboost",
    r"mopub", r"pangle", r"vungle", r"inmobi", r"startapp", r"tapjoy",
)

def direct_dependencies(pubspec: str) -> list[str]:
    """Read direct dependency keys with YAML comments and valid indentation."""
    lines = pubspec.splitlines()
    section_start = None
    for index, line in enumerate(lines):
        if re.match(r"^dependencies:\s*(?:#.*)?$", line):
            section_start = index + 1
            break
    if section_start is None:
        raise ValueError("pubspec.yaml dependencies section is missing")

    names = []
    dependency_indent = None
    for line in lines[section_start:]:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        # A non-comment, column-zero key begins the next top-level YAML section.
        if not line[0].isspace():
            break

        indent = len(line) - len(line.lstrip(" "))
        if "\t" in line[:indent]:
            raise ValueError("pubspec.yaml uses a tab for dependency indentation")
        if dependency_indent is None:
            dependency_indent = indent
        if indent != dependency_indent:
            continue

        # Package keys may be plain or quoted. Nested SDK/path/git keys have
        # deeper indentation and are intentionally not treated as packages.
        item = re.match(r"""^\s*(['"]?)([A-Za-z0-9_-]+)\1\s*:""", line)
        if item:
            names.append(item.group(2))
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
        raise ValueError(
            "Unapproved telemetry/analytics/advertising SDK dependency: "
            + ", ".join(suspicious)
        )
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
