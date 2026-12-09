# S03 - Encrypted attachment integration

## Implemented in this change

- New camera, gallery, and document-picker attachments are encrypted through the
  existing Google Tink Streaming AEAD vault before they are written to case metadata.
- Android minimum supported version is API 23 (Android 6.0). This matches the
  native Tink bridge runtime requirement; Android 5.0/5.1 devices (API 21–22)
  are no longer supported by builds produced from this workflow.
- Attachment rows record `storage_kind` and `vault_id`; schema v6 defaults old
  rows to `legacy`, so existing plaintext attachments remain readable and are
  not silently moved or deleted.
- Vault attachment display names are metadata only. Rename operations do not
  rename opaque ciphertext files.
- Opening a vault attachment decrypts it into the app-private preview directory.
  The preview is not deleted immediately after `OpenFilex` returns because an
  external viewer may still be using it; stale previews are removed at startup.
- Attachment deletion, case deletion, and delete-all first record a durable
  file-deletion journal entry in the same database transaction as metadata
  removal. File cleanup is retried on launch and only removes vault-owned paths
  or legacy files within the guarded private attachments directory.
- Full backup reads plaintext from either legacy files or decrypted vault
  previews into the existing password-protected backup envelope. Restore
  encrypts restored attachment bytes into the destination device's vault and
  stores the new local vault reference.

## Compatibility and safety boundaries

- Existing legacy attachment files are preserved; this change does not run a
  bulk plaintext migration or delete old copies.
- The current portable backup format still has the existing 64 MiB serialized
  payload and 40 MiB aggregate attachment limits. Export checks each source
  file's remaining size budget before reading bytes into memory; vault decrypt
  writes to a private preview first and checks its length before buffering.
  Streaming backup and staged restore/recovery are separate S04/S05 work.
- A process death after an encrypted file is finalized but before a new
  attachment's database row is committed can leave an unreferenced encrypted
  vault file. It remains app-private ciphertext; automated orphan reconciliation
  must be completed before claiming full S08 recovery coverage.
- CSV export continues to contain case rows only and does not export attachments.

## Verification boundary

Automated coverage includes vault byte staging cleanup and attachment metadata
round-tripping/backward compatibility. CI performs Flutter analyze, tests, and
Android release APK build. Real-device acceptance is still required for camera
capture, Android picker, opening with external viewers, interrupted deletion,
backup/restore with vault attachments, and old-install upgrade preservation.
No plaintext legacy migration or public-release approval is included.
