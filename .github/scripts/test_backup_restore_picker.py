#!/usr/bin/env python3
"""Guard the Android restore picker against unbounded in-memory file reads."""

from pathlib import Path

root = Path(__file__).resolve().parents[2]
screen = (root / "app/lib/screens/backup_screen.dart").read_text(encoding="utf-8")
service = (root / "app/lib/services/backup_restore_file_service.dart").read_text(encoding="utf-8")
portable = (root / "app/lib/utils/portable_backup_service.dart").read_text(encoding="utf-8")
tests = (root / "app/test/backup_restore_file_service_test.dart").read_text(encoding="utf-8")

picker_start = screen.find("FilePicker.platform.pickFiles(")
picker_end = screen.find(");", picker_start)
picker_call = screen[picker_start:picker_end] if picker_start >= 0 else ""
if "withReadStream: true" not in picker_call:
    raise SystemExit("Restore picker must request a streaming file source")
if "withData: false" not in picker_call:
    raise SystemExit("Restore picker must not load the full file into memory")
if "withData: true" in screen:
    raise SystemExit("Unbounded picker byte materialization is not allowed")
if "BackupRestoreFileService(" not in screen:
    raise SystemExit("Restore flow does not use the bounded staging service")
if "maxBytes: PortableBackupService.maxContainerBytes" not in screen:
    raise SystemExit("Restore staging does not use the encrypted container size limit")
if "static const int maxContainerBytes = 128 * 1024 * 1024;" not in portable:
    raise SystemExit("Portable backup size limit is missing or changed unexpectedly")
if "picked.readStream" not in service or "await for (final chunk in stream)" not in service:
    raise SystemExit("Restore staging does not stream picker data in chunks")
if "receivedBytes" not in service or "maxBytes - receivedBytes" not in service:
    raise SystemExit("Restore staging does not enforce the cumulative byte limit")
if "await for (final chunk in source.openRead())" not in service:
    raise SystemExit("Filesystem fallback must also use a bounded stream")
if "delete()" not in service:
    raise SystemExit("Partial staged files are not cleaned up on failure")
if "ownedStagedRestore" not in portable or "if (ownedStagedRestore)" not in portable:
    raise SystemExit("Startup cleanup does not recognize interrupted picker restore files")
for case in (
    "oversized file before opening its stream",
    "enforces the limit while streaming",
    "uses a filesystem path",
    "rejects truncated streams",
    "rejects empty backup files",
    "startup cleanup removes interrupted staged restore files immediately",
):
    if case not in tests:
        raise SystemExit(f"Missing restore staging regression case: {case}")

print("Bounded Android restore picker contract checks passed.")
