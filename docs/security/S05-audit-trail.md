# V2.3 S05 - Audit trail

## Scope
- Adds an append-only `audit_events` table with a monotonically increasing sequence.
- Each record includes a UTC timestamp, event/entity type, optional internal entity ID, minimal non-sensitive details, previous digest and HMAC-SHA256 digest.
- The 256-bit HMAC key is generated once and stored with the existing Android-protected `SecureSettings` store. Missing or malformed keys are not silently replaced when records exist.
- SQLite triggers reject normal SQL UPDATE and DELETE operations against the audit table.
- Case, hearing, witness, accused, attachment, CSV import, backup export/restore and report export paths append events in the same DB transaction as the related mutation where applicable.
- Full encrypted backups include the audit history and HMAC key inside the existing password-encrypted/authenticated payload. Older v1 backups remain restorable and start a new local audit chain.
- Audit details deliberately avoid storing case names, CNR, phone numbers, document contents, raw before/after values or plaintext keys.

## Integrity boundary
This is tamper-evident, not tamper-proof. HMAC verification detects altered retained records and missing sequence links inside the retained history while the local key remains protected. Because there is no external trusted checkpoint or monotonic counter, deleting only the trailing events may not be detectable: the remaining prefix can still verify. SQLite triggers stop ordinary in-app UPDATE/DELETE statements, but a person controlling the device/OS or extracting both the database and key may remove triggers, alter records or recreate a local chain. There is no external trusted timestamp, server anchor or legal non-repudiation guarantee.

## Migration and historical coverage
Schema v7 creates an empty audit table on upgrade. Events are recorded from the first S05-enabled app launch onward; past operations are not reconstructed or represented as audited. Existing case, witness, hearing and attachment rows are not rewritten.

## Verification
- Unit tests cover valid HMAC chain verification, changed payload, broken previous link, skipped sequence and invalid backup key handling.
- CI analysis, complete Flutter tests and release APK build are required before merge.
- Real-device Android Keystore backup/restore and process-interruption acceptance remain separate checks.
