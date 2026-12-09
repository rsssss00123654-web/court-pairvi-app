#!/usr/bin/env python3
"""Static privacy contract checks for S09 diagnostics."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


service = read("app/lib/utils/diagnostics_service.dart")
main = read("app/lib/main.dart")
health = read("app/lib/utils/health_check_service.dart")
database = read("app/lib/database/database_helper.dart")
pubspec = read("app/pubspec.yaml")
workflow = read(".github/workflows/main.yml")

for required in (
    "enum DiagnosticErrorCode",
    "enum DiagnosticComponent",
    "PlatformDispatcher.instance.onError",
    "FlutterError.onError",
    "PackageInfo.fromPlatform()",
    "DatabaseHelper.schemaVersion",
    "developer.log(",
    "'error_code': event.code.value",
    "'app_version': metadata.appVersion",
    "'build_number': metadata.buildNumber",
    "'schema_version': metadata.schemaVersion",
    "'platform': metadata.platform.name",
):
    assert required in service, f"diagnostics service is missing {required}"

for forbidden in (
    "error.toString()",
    "stackTrace.toString()",
    "details.exceptionAsString()",
    "FirebaseCrashlytics",
    "Sentry.capture",
    "FirebaseAnalytics",
):
    assert forbidden not in service, f"unsafe diagnostic sink reference: {forbidden}"

assert "DiagnosticsService.instance.installGlobalHandlers();" in main
assert "DiagnosticErrorCode.startupRecoveryFailed" in main
assert "DiagnosticErrorCode.startupRecoveryRetryFailed" in main
assert "DiagnosticErrorCode.healthCheckFailed" in health
assert "static int get schemaVersion => _dbVersion;" in database
assert "package_info_plus: ^9.0.1" in pubspec
assert "Test S09 diagnostics privacy contract" in workflow
assert "'feat/s08-crash-recovery'" in workflow

print("S09 privacy-safe diagnostics static contract checks passed.")
