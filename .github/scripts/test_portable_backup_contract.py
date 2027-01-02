#!/usr/bin/env python3
"""Static contract regression checks for the portable backup/recovery path."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


full_backup = read("app/lib/utils/full_backup.dart")
portable = read("app/lib/utils/portable_backup_service.dart")
manifest = read("app/lib/utils/backup_manifest.dart")
crypto = read("app/lib/utils/backup_stream_crypto.dart")
screen = read("app/lib/screens/backup_screen.dart")
main = read("app/lib/main.dart")
workflow = read(".github/workflows/main.yml")

checks = {
    "paged DB snapshot": "limit: 200" in full_backup and "offset: offset" in full_backup,
    "attachment base64 streaming": "_writeBase64ToJson" in full_backup and "file.openRead()" in full_backup,
    "empty attachments rejected during export": "fileLength == 0" in full_backup and "previewLength == 0" in full_backup,
    "empty attachment bytes rejected during restore": "if (content.isEmpty)" in full_backup,
    "manifest rejects empty or malformed attachments": "attachmentRows" in manifest and "attachmentBytes.isEmpty" in manifest and "base64Decode(attachment['content'] as String)" in manifest,
    "manifest enforces cumulative attachment limit during preview": "totalAttachmentBytes += attachmentBytes.length" in manifest and "totalAttachmentBytes > maximumAttachmentBytes" in manifest,
    "all backup paths share the 40 MiB attachment limit": "static const int maxAttachmentBytes = 40 * 1024 * 1024" in manifest and "BackupManifest.maxAttachmentBytes" in full_backup and "BackupManifest.maxAttachmentBytes" in portable,
    "export ciphertext sink closes after I/O failure": "var outputClosed = false" in portable and "if (!outputClosed)" in portable,
    "import ciphertext sink closes after I/O failure": "var sinkClosed = false" in portable and "if (sink != null && !sinkClosed)" in portable,
    "streaming SHA-256": "newHashSink()" in full_backup and "newHashSink()" in manifest,
    "Tink streaming backup bridge": "encryptFile" in crypto and "decryptFile" in crypto,
    "passphrase key wrapping": "Pbkdf2(" in portable and "AesGcm.with256bits()" in portable,
    "per-backup unique ID and salt": "_newId()" in portable and "_randomBytes(16)" in portable,
    "authenticated preflight before local publish": "await inspect(stagedContainer, password)" in portable and "await stagedContainer.rename(finalFile.path)" in portable,
    "default three local copies": "parsed ?? 3" in portable,
    "configurable retention": "setRetentionCount" in portable and "_rotateBackups(finalFile)" in portable,
    "temporary plaintext cleanup": "pairvi_payload_" in portable and "pairvi_tables_" in portable and "restore_" in portable,
    "startup stale-backup cleanup": "PortableBackupService.instance.cleanupTemporaryFiles()" in main,
    "old v1 backup restore compatibility": "FullBackup.restore(file, password)" in portable,
    "legacy preview validates attachment bytes before showing verified": "_validateLegacyAttachments(payload)" in portable and "BackupInspection _legacyInspection" in portable,
    "legacy preview rejects empty, malformed and oversized attachment data": "content.isEmpty" in portable and "totalBytes > _maxAttachmentBytes" in portable,
    "streamed restore uses shared validator": "FullBackup.restorePayload(payload)" in portable,
    "manifest counts and hashes": "record_count" in manifest and "sha256" in manifest and "schemaVersion" in manifest,
    "restore transaction row count verification": "Restore के बाद $table रिकॉर्ड संख्या सत्यापित नहीं हुई।" in full_backup,
    "restore relationship verification": "PRAGMA foreign_key_check" in full_backup and "related_case_id" in full_backup,
    "restore audit verification": "AuditTrailService.verifyRows" in full_backup,
    "read-only empty-register restore preflight": "FullBackup.isRegisterEmpty()" in screen and "static Future<bool> isRegisterEmpty()" in full_backup,
    "restore preview before explicit confirmation": "PortableBackupService.instance.inspect" in screen and "Restore की पुष्टि करें" in screen,
    "backup screen uses portable v2 service": "PortableBackupService.instance.export(password)" in screen,
    "retained verified backups can be shared off-device": "_shareExistingBackup" in screen and "PortableBackupService.instance.localBackups()" in screen,
    "CI runs flutter tests and release build": "flutter test" in workflow and "flutter build apk --release" in workflow,
}

failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f"{'PASS' if passed else 'FAIL'}: {name}")

if failed:
    raise SystemExit(f"{len(failed)} portable backup contract check(s) failed")
print(f"Portable backup/recovery contract checks passed ({len(checks)}).")
