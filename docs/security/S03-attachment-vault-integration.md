# S03 — Encrypted attachment integration and portable backup

## Existing attachment vault

- New camera, gallery, and document-picker attachments are encrypted through
  Google Tink Streaming AEAD before their metadata is committed.
- Attachment rows record `storage_kind` and `vault_id`; existing legacy files
  remain readable and are not rewritten or deleted automatically.
- Vault display-name changes affect metadata only. The opaque ciphertext name
  is not exposed in the case register.
- Opening a vault attachment decrypts it into an app-private preview directory.
  Previews are cleaned during startup; external viewers may continue using a
  preview until that cleanup.
- Attachment writes and deletions use durable database journals. Recovery
  verifies vault ciphertext before completing metadata transitions.

## Portable backup format v2

- New exports use a binary, versioned `.pairvi` container with a bounded JSON
  header and a Tink Streaming AEAD ciphertext stream.
- Each backup receives its own random Tink keyset. That keyset is wrapped using
  PBKDF2-HMAC-SHA256 (600,000 iterations, random 16-byte salt) and AES-256-GCM.
  The authenticated wrapping data binds the keyset to the backup ID.
- The Tink payload uses the existing reviewed Android vault bridge and
  AES128_GCM_HKDF_1MB streaming template. The per-backup keyset is not written
  to Android Secure Storage and is not tied to the source device.
- A per-table manifest records schema version, backup ID, record count,
  canonical byte length, and SHA-256 digest for every exported table.
  Verification rejects missing/unknown entries, changed records, unsupported
  future schema versions, and mismatched backup IDs before restore.
- Database table rows are read in pages of 200. Table JSON, attachment base64,
  table hashes, and the Tink ciphertext are written through app-private files
  and chunked streams. The aggregate plaintext payload remains capped at
  64 MiB and aggregate attachment content at 40 MiB.
- The backup contains cases (including archived/recycle-bin records), related
  case links, hearing history, witnesses, accused, attachments, tasks, case
  drafts, audit history, schema metadata, and the portable retention preference.
- Legacy V1 AES-256-GCM `.pairvi` exports remain importable.

## Local copies and recovery

- Successful new backups are reopened and authenticated before publication.
  Only after successful verification is a final local `.pairvi` copy made
  available for sharing and the last-success timestamp updated.
- Local retention defaults to three copies and can be configured to 1, 2, 3, 5,
  or 10. Rotation runs only after a new backup has passed its verification.
- Failed backup attempts record a last-error timestamp without replacing the
  previous verified backups.
- Restore first authenticates the key envelope and Tink stream, checks the
  manifest and schema, and shows a case/record-count preview. The user must
  explicitly confirm. Restore remains limited to an empty register.
- V2 payloads are handed directly to the shared restore validator; legacy V1
  files continue through the legacy authenticated-envelope reader.
- Attachments are staged into the destination device's encrypted vault using
  the durable attachment write journal. Database insertion, journal consumption,
  audit event append, row-count checks, foreign-key checks, application-managed
  relationship checks, and audit-chain verification run in the same database
  transaction. A failed post-check rolls the database transaction back.
- Temporary import/decrypted files are kept in app-private locations and the
  cleanup routine removes stale files with service-owned filename prefixes.
  Cleanup never targets retained backups, arbitrary user files, or vault files.

## Explicit remaining boundaries

- Export serialization, base64 attachment encoding, table hashing, and Tink
  encryption are streamed to disk. Restore currently decrypts to an app-private
  file and materializes the bounded (maximum 64 MiB) JSON payload for schema and
  row validation. It is size-bounded, but it is not yet a fully row-streaming
  restore pipeline.
- Automatic scheduled/background backup is not enabled. A safe implementation
  still needs a background Flutter engine integration for the Tink bridge and
  an explicit secure passphrase lifecycle. The app does not persist a backup
  passphrase silently or schedule a backup without informed opt-in.
- Local backup rotation does not protect against uninstall/device loss. At least
  one verified copy must be shared to an owner-controlled off-device location.
- CI tests and APK builds do not prove process-kill, low-storage, SQLCipher
  migration, or native Tink interruption behavior on physical Android devices.
  Complete the disposable-device acceptance plan before migrating real records
  or declaring the V2.3 G2/G3 gates passed.
- No test in this PR uses real case information or modifies an installed
  register. The native Tink bridge path and device acceptance remain to be
  verified using synthetic records on a disposable test installation.
