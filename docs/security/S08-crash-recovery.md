# S08 — Crash recovery and durable attachment journals

## Scope

S08 closes the failure window between an encrypted attachment file operation and its SQLite metadata operation. It covers new camera/picker attachments, case-detail attachments, full-backup attachment restore, and queued attachment deletion. S04 Screen Privacy remains deferred. S09 diagnostics are not part of this change.

## Write state machine

1. Generate a random 128-bit opaque vault ID.
2. Commit a SQLCipher attachment_write_journal row in pending state before writing ciphertext. Store only the opaque ID and app-private, ID-derived staging/final paths with the attachment metadata required for recovery.
3. Encrypt with Tink Streaming AEAD to .staging/<id>.pending; atomically rename to v_<id>.cpv.
4. Verify the complete authenticated ciphertext stream without writing a plaintext preview. Move the journal to ready.
5. Insert the attachment metadata and consume the matching ready journal in the same SQLite transaction. The journal's opaque ID is the idempotency key.

The write journal is schema version 14. Its table and index are created by both fresh database creation and the existing transactional upgrade callback. No existing attachment rows or plaintext files are migrated or rewritten.

## Restart reconciliation

On startup, vault initialization removes stale plaintext preview files first, then validates the keyset while preserving encrypted staging artifacts. Once SQLite is open, the reconciler processes journal rows in creation order:

- pending with a staged ciphertext: atomically promote, authenticate, then finish the attachment metadata transaction when its case ID is known.
- pending with only a final ciphertext: authenticate it and complete the same operation.
- pending with no ciphertext and no metadata row: remove only the empty write intent; no file was committed.
- ready with an already-linked metadata row: verify the exact metadata/file match, then consume the duplicate journal row.
- ready with no case assignment: preserve it as an unassigned, recoverable attachment. The case form asks the owner before attaching it to the currently open case.
- If a recorded target case has since been archived, recycled or purged, preserve the verified file as unassigned and require the owner to choose a destination; recovery does not reopen or recreate that case.
- discard_pending: remove only the two exact app-private paths derived from the opaque ID, then consume the journal.
- Renaming a staged attachment updates its durable journal before the form UI changes, so mutable display names cannot make Save fail.

Duplicate rows, unknown status, mismatched metadata, invalid opaque IDs, unsafe paths, missing key material, or failed Tink authentication stop startup recovery. No ciphertext is overwritten, no corrupted file is silently deleted, and no plaintext/legacy fallback is attempted. The app displays a recovery-blocked screen with a retry action instead of opening the register.

## Delete retry

The existing attachment_file_journal remains the delete-intent journal. It is processed idempotently: an already-missing file allows its journal row to be consumed; a successful deletion is followed by journal removal. Unsafe legacy paths or filesystem failures remain journaled and are surfaced to the recovery gate rather than silently ignored.

## Backup restore

Restored attachment bytes are written using the same durable pending journal before encryption. The restore transaction inserts metadata and consumes each corresponding ready journal row in the same transaction. If restore is interrupted before that transaction, the encrypted files remain recoverable as unassigned items rather than untracked ciphertext.

## Verification

CI adds a static contract audit for schema creation/upgrade, write-ahead ordering, startup fail-closed wiring, case-form/detail use, and backup restore. Flutter tests cover preserving staging files, idempotent promotion, conflict refusal, exact-path deletion, and authenticated vault availability. The normal workflow continues to run flutter analyze, flutter test, and the Android release APK build.

Real-device acceptance is still needed for process termination at each filesystem/database boundary, low-storage interruption, damaged keyset, corrupt/truncated ciphertext, and repeated restore/delete attempts. This PR does not claim emulator-level process-kill verification.
