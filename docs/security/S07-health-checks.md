# S07 - Health checks

The Health Checks panel is available from **Reports & Backup** and runs only when the user taps **Run checks**.

It reports five read-only checks from the V1.1 blueprint:

1. SQLCipher SQLite integrity via `PRAGMA integrity_check`.
2. Declared SQLite foreign-key violations plus orphan checks for the app-managed case links in hearing history, witnesses, accused, attachments, checklists and both sides of related-case links. The current schema uses application-managed `case_id` links, so `PRAGMA foreign_key_check` alone would not detect all orphan records.
3. Missing or invalid encrypted-vault attachment files. Tink authenticates the complete encrypted stream through a bounded in-memory buffer; the health check does not stage decrypted plaintext in cache. Paths and case/document names are never shown in the panel or logged.
4. Age of the last successfully generated full encrypted backup. The default warning age is 30 days. This records generation time on this device; it does not prove that the user saved a second copy outside the device or that a later restore was tested.
5. Available bytes on the app's private Android data filesystem. A warning is shown below 100 MiB; the threshold is a conservative default, not a blueprint-specified value.
6. Legacy attachment inventory. Counts database rows still marked `legacy` and shows a warning when any remain. It reports only the count; it does not open the files, verify their contents, migrate them, or delete them.

Checks do not repair, delete, migrate, reconcile journals, or silently fall back to another data source. The legacy inventory is informational only and does not prove that each legacy file is present or readable. Problems remain visible as actionable guidance. Journal recovery and retry semantics belong to S08 and are not included. S04 remains deferred.
