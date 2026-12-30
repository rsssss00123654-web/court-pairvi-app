# Court Pairvi comprehensive audit fixes

Branch: `feat/comprehensive-audit-fixes-v1` • baseline `55d50e6` • 2026-12-30.

## Batch 1 — source changes complete; native verification pending

CP-001/011: Added a shared recovery screen reachable during blocked startup and nonempty-register restore. Restores validate in a separate generation with separate DB/vault/protected keys; atomic selection occurs only after restore and integrity/audit verification. Original DB, vault, key material and audit rows remain retained. Legacy paths/keys are unchanged. Interrupted unpublished candidates are retained, not automatically purged.

CP-013: Saved and pending legacy attachment rename now changes display metadata without moving bytes.

CP-014: Restore reserves IDs before staging; caught failures unwind only this attempt’s unreferenced journals/files and restore the empty destination’s audit key. UI restores use isolated generations, so process interruption cannot contaminate the original destination or prevent a new attempt.

CP-017/018: Manifest uses the learner’s 64K bound; duplicate legacy learning fields use the same portable allowlist on export and restore. Existing case records and local rules remain unchanged; unsafe aliases from older backups are filtered during migration.

CP-019: Vault checks include intake sources and read bounded pages. CP-020: Retention settings no longer prune immediately; pruning follows a verified export.

Validation: all 28 existing Python test scripts PASS, including release-signing fixture tests; four new source-contract tests PASS; source hygiene PASS (duplicate windows advisory). Added Dart generation/key isolation, pointer publication/corrupt-pointer, >16K safe rules, unsafe alias and manifest-bound regressions — NOT RUN (Flutter/Dart absent). SQLCipher/Tink/native restore, storage interruption and restart activation require a device.

No columns added, no SDK/dependency downloads, no provider calls, no push or merge. Self-Learning remains always ON.

## Batch 2 — CP-016

Extracted `CaseExtractionIdentity` shared by provider fusion and OCR evidence recovery. A shared FIR or partial court docket cannot authorize scalar merging. Complete identity matching and known-field conflict checks preserve separate proceedings. Added executable Dart identity regressions (not run here) and a passing Python wiring contract. Batch 1 commit: `ef186ba`.

## Batch 3 — CP-002/004/005/015

Bounded optional secure preference reads (one second each); reminders now run after recovery without delaying the first app frame. Added one serialized startup/resume lifecycle service covering tasks, witnesses and Dak. Existing boot receiver wiring retained. Reconciliation replaces stable IDs before obsolete-ID cancellation, continues other schedules on transient errors and cleans revoked-permission schedules separately. Daily recurring body no longer carries yesterday’s count.

Tests: task Python contract updated for replacement semantics, six audit contracts and hygiene PASS. Added Dart hanging-store and injected reminder failure/expiry/revocation tests, NOT RUN. Reboot/Doze/OEM/plugin scheduling remains device verification. Batch 2 commit `3dcbca5`.

## Batch 4 — CP-003/007/021

Added strict bounded CSV parser and a reversible spreadsheet-safe CSV codec. New CSVs retain existing headers in order, plus a CSV-only `__pairvi_csv_v1` marker column; legacy files are not unescaped. Exports retain the active-case filter and date/ID ordering, stream 128-row pages within a consistent SQL snapshot, flush between pages and remove failed output. This is a case CSV, not a replacement for complete encrypted backups. Imports preserve UTF-8/BOM, UTF-16, delimiter detection, multiline/doubled-quote support. Valid previews still occupy memory within existing 8 MiB/10,000-row caps; oversized cells/columns/records fail during parsing.

Audit verification now streams 256-row pages into the same full chain verifier. Added cross-page edit/gap, CSV quoting/size and exact escaping regressions (Dart NOT RUN); audit/portable-backup Python contracts, seven new contracts and hygiene PASS. Batch 3 commit `0692f58`.

## Batch 5 — CP-006/008/010/012

Updater uses bounded idle/total network waits, cancellation on UI/disposal, explicit request abort instead of unbounded error-body drains, partial cleanup and content-length/hash verification. Existing native package/version/signature handoff remains. Added Dart stall/trickle/cancel/normal transfer regressions (NOT RUN).

CP-008 is **PARTIAL**: immutable Hind font binaries (581,472 bytes total; no SDK/packages downloaded) and an offline checksum/provenance manifest remove mutable font inputs. CI blocks tagged publication without a reviewed dependency lock, honors committed locks, and retains resolved lock artifacts. The baseline omitted `app/pubspec.lock`; generating and validating its SDK/transitive graph requires the pinned Flutter environment. A fake lock or arbitrary direct-version pins would not establish reproducibility. This remains a concrete release prerequisite, not a claimed PASS.

Local build bootstrap executes CI’s secret-free native setup directly, with existing toolchains and no SDK installation. Root/app documentation now links the complete recipe, native bridges, dependency-lock prerequisite and signing. Safe refactoring extracted independent recovery, identity, reminder diff/lifecycle, CSV and transfer policies; no feature removed or schema column added. Font verification, bootstrap extraction/tamper tests, updater contracts and eight audit contracts PASS. Batch 4 commit `713192a`.
