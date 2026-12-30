# Native/mobile/live audit acceptance — NOT EXECUTED

Use only synthetic data on dedicated disposable Android audit devices. Record commit, APK hash/signing lineage, device/API/ABI/OEM, permissions, network condition, fixture size and actual result for each row. A Python/source PASS never implies a Flutter/native/device/provider PASS.

## Automated commands on the pinned, already installed toolchain

Follow [BUILDING.md](BUILDING.md), resolve/review/commit the missing lock, then:

```sh
cd app
flutter analyze --no-fatal-infos
flutter test
flutter test integration_test/audit_acceptance_test.dart -d AUDIT_DEVICE_ID --reporter expanded
```

The integration suite uses new isolated generations, not the active-register pointer. It exercises real SQLCipher transactions, native Tink attachment persistence, rollback/retry, streamed backups, separate verified restore preparation and old backup compatibility. Synthetic profile artifacts remain for failure evidence; clear app data only on the dedicated disposable installation after collecting results. Never run a destructive cleanup against an operator's installation.

An optional `native_audit_acceptance` workflow job is wired to trusted-main manual dispatch and a self-hosted `android-audit` runner with preinstalled toolchains/device. It has not run in this session. Keeping this opt-in prevents implicit SDK/emulator downloads and never turns missing hardware into a PASS.

## Required evidence matrix

| IDs | Scenario / observable acceptance | Status |
| --- | --- | --- |
| CP-001, CP-011 | Missing/malformed DB key, corrupted encrypted DB, missing/invalid vault key, broken audit key/chain: startup remains blocked; full-backup recovery is reachable. Bad password/manifest leaves original files/keys/selection unchanged. Valid recovery opens the new verified generation after restart; original DB/vault/keys remain available. Nonempty and audit-only original registers have the same isolated restore route. | NOT RUN |
| CP-001, CP-014 | Kill process before staging, mid-encryption, after promotion, mid-SQL transaction, after candidate verification and before/after pointer rename. Low disk/secure-store/pointer write failures cannot publish a partial register. Retry succeeds using a fresh candidate; retained unassigned user documents are not deleted. Check profile-specific vault verification in generated Kotlin. | NOT RUN |
| CP-013 | Rename saved and pending legacy/vault image/PDF, kill process around metadata save, reopen/view/export/delete. Display names change; original stored paths stay valid; no new orphan file appears. | NOT RUN |
| CP-017, CP-018 | >16K and near-64K valid learning data, all categories/typed aliases, legacy duplicate fields and malicious/manual aliases: full backup export/inspect/restore succeeds; portable allowlist applies on both paths. Existing local rules and always-ON learning remain available. | NOT RUN |
| CP-019 | A missing/corrupt intake-source document is reported alongside case/Dak attachments. Long vault scans use bounded pages and do not delete evidence. | NOT RUN |
| CP-020 | Lowering retention leaves all copies untouched. Failed export does not prune; successful verified export rotates to the selected count. Preserve an off-device copy before storage-fault testing. | NOT RUN |
| CP-016 | Two court proceedings sharing FIR/year/police station, partial provider output, conflicting court/docket/CNR, valid common CNR and complete composite. Fusion/OCR only recover fields for a uniquely matching identity; existing-case/CNR review and user Save protection remain. | NOT RUN |
| CP-002 | Secure preference reads stall/fail: defaults become visible within the bounded read window; startup still reaches recovery/register. No late timed-out read changes the selected preference. | NOT RUN |
| CP-004, CP-015 | Create/edit/complete/delete task, witness and Dak reminders; restore; revoke/regrant notifications; app resume; Android reboot; process kill; Doze/battery saver and at least one restrictive OEM. Reconciliation prompts no permission. Inject one scheduling failure: existing desired ID remains, other IDs continue, only obsolete IDs cancel. OS notification limits are recorded. | NOT RUN |
| CP-005 | Daily reminder repeats across midnight without displaying yesterday's count. Instant test alert still reports a current count. | NOT RUN |
| CP-003, CP-007 | UTF-8/BOM, UTF-16 LE/BE, comma/semicolon/tab, quotes/newlines; formula prefixes after whitespace/control chars; leading apostrophes; old unmarked CSV; marked round-trip; 8MiB/10,000 rows/128 columns/32K cells and one-over limits. Import remains reviewable; export preserves active-case/date order and values. Spreadsheet opening executes no formula. | NOT RUN |
| CP-007, CP-021 | Profile memory/time for large valid/invalid CSV and 100K+ audit events. Full audit sequence/link verification crosses page boundaries and blocks tampering, with bounded resident page allocation. Verify no UI jank beyond measured acceptable limits. | NOT RUN |
| CP-006 | Server stalls after headers/mid-body; slow trickle reaches total deadline; cancel/dispose; oversized/error response; wrong hash/truncated content; retry; low storage. No partial APK reaches installer. Real signed upgrade preserves DB/vault, rejects wrong signer/package/downgrade and tests supported ABIs/API levels. | NOT RUN |
| CP-008, CP-010, CP-012 | Resolve/review/commit lock with Flutter 3.50.2; enforce lock; repeat clean builds with font checksums; compare dependency/native inputs and APK contents. Bootstrap and CI must generate the same bridges/settings. Analyze and run all Dart regressions after refactoring. APK byte identity is not asserted without controlling signatures/timestamps/toolchain. | NOT RUN |
| CP-009 | Execute this matrix and integration suite on actual devices; attach machine test output plus observed evidence. An unchecked checklist is not acceptance. | NOT RUN |

## Live provider/category and cross-module verification

Use authorized synthetic examples with the operator's configured test accounts. Check real OCR and all selected AI providers individually, fallback, combined and parallel execution, cancel/network errors and offline/local behavior. Verify field provenance, person/court identity, all ten Dak categories plus subject-specific fields, CNR/eCourts existing-case update review, attachment viewers/deletion, case/history/tasks/reminders/CSV/full-backup consistency and Hindi PDF output. Confirm API secrets never appear in exports, logs or diagnostics. No live-provider calls or eCourts interactions were made during these source fixes.

Keep Self-Learning ON. Do not add DB columns, App Lock, Screenshot Protection or extra AI warning flows while completing this verification.
