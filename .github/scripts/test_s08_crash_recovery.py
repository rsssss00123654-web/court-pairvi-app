#!/usr/bin/env python3
"""Static contract checks for S08 crash-recovery wiring."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]

def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")

db = read("app/lib/database/database_helper.dart")
vault = read("app/lib/services/document_vault_storage.dart")
main = read("app/lib/main.dart")
form = read("app/lib/screens/case_form_screen.dart")
detail = read("app/lib/screens/case_detail_screen.dart")
backup = read("app/lib/utils/full_backup.dart")
tests = read("app/test/document_vault_storage_test.dart")

assert int(re.search(r"_dbVersion = (\d+)", db).group(1)) >= 19
assert "CREATE TABLE IF NOT EXISTS $tableAttachmentWriteJournal" in db
assert db.count("await _createAttachmentWriteJournal(db);") >= 2

stage = db[db.index("Future<AttachmentItem> stageVaultAttachment"):db.index("Future<AttachmentItem> stageVaultBytes")]
assert stage.index("txn.insert(tableAttachmentWriteJournal") < stage.index("vault.storeFile(sourcePath")
assert "status': 'pending'" in stage and "'ready'" in stage

reconcile = db[db.index("Future<void> reconcilePendingAttachmentFileOperations"):db.index("Future<int> archiveCase")]
for required in ("promoteStagedFile", "isAvailableVaultFile", "tableAttachmentWriteJournal", "discard_pending", "tableAttachments", "caseUnavailable"):
    assert required in reconcile, f"missing reconciliation step: {required}"

assert "_consumePendingVaultAttachment(txn, item, item.caseId)" in db
assert "_consumePendingVaultAttachment(txn, attachment, caseId)" in db
assert "commitStagedAttachmentJournal(" in db

for source, label in ((form, "case form"), (detail, "case detail")):
    assert "stageVaultAttachment(" in source, f"{label} bypasses durable attachment staging"
assert "caseId: widget.existingCase?.id" not in form, "form draft attachments must stay unassigned until Save"
assert "renameStagedVaultAttachment(vaultId, newName)" in form, "staged rename must update its durable journal"
assert "stageVaultBytes(" in backup and "commitStagedAttachmentJournal(" in backup
assert "final pendingWrites = await txn.query(" in backup and backup.count("await _verifySnapshotWrites(txn);") == 2, "both backups must recheck pending writes inside their snapshot transactions"

assert "reconcilePendingAttachmentFileOperations()" in main
assert "StartupRecoveryBlockedApp" in main
assert "await _runStartupRecovery();" in main
assert "promoteStagedFile" in vault and "deleteVaultArtifacts" in vault
assert "promotes an interrupted authenticated staging file idempotently" in tests
assert "refuses to overwrite when both staged and final vault files exist" in tests
assert "startup preserves interrupted staging for database reconciliation" in tests

print("S08 crash-recovery static contract checks passed.")
