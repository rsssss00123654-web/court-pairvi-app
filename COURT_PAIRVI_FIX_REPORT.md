# Court Pairvi — comprehensive fixes and fresh audit

2026-12-31 • branch `feat/comprehensive-audit-fixes-v1` • baseline `55d50e604d1fcbb97a4818afec56f904573b6b6e`.

CP-001–CP-021 का वास्तविक source से मिलान करके छह requested batches में remediation और regression coverage जोड़ी गई। Current source classification: **14 FIXED, 7 LIVE VERIFICATION REQUIRED, 0 PARTIAL, 0 OPEN**. CP-008 के लिए pinned Flutter से बना और उसी SDK पर enforce-verified lock अब committed है; runtime/device acceptance अलग है।

`FIXED` का अर्थ source-level gap addressed है; यह unrun Dart/native tests का PASS नहीं है। `LIVE VERIFICATION REQUIRED` में source remediation मौजूद है, लेकिन finding की native/mobile acceptance अभी प्रमाणित नहीं हुई। `PARTIAL` में स्पष्ट implementation/release prerequisite बाकी है। Original severities: Critical 0 / High 2 / Medium 17 / Low 2; ये historical severities हैं, नई unresolved severity counts नहीं।

## CP-001–CP-021 fresh source audit

| ID | Severity | Fresh status | Source / line | Fix / remaining verification |
| --- | --- | --- | --- | --- |
| CP-001 | High | LIVE VERIFICATION REQUIRED | `app/lib/main.dart:149` | Blocked-startup recovery + verified isolated generation; पुराना DB/vault/keys retained. Native failure/restart tests बाकी। |
| CP-002 | Medium | FIXED | `app/lib/ui/app_theme.dart:213` | दो bounded preference reads/defaults; optional reminders first frame नहीं रोकते। |
| CP-003 | Medium | FIXED | `app/lib/utils/register_csv_codec.dart:4` | Formula escaping + marked exact round-trip; legacy CSV unchanged; spreadsheet verification बाकी। |
| CP-004 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/services/reminder_lifecycle_service.dart:8` | Serialized task/witness/Dak startup-resume reconciliation; reboot/permission/OEM evidence बाकी। |
| CP-005 | Medium | FIXED | `app/lib/utils/notification_helper.dart:35` | Recurring count-free body; instant test count retained। |
| CP-006 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/services/update_transfer.dart:23` | Idle/total deadlines, cancel/abort, partial cleanup and length/hash checks; native signed upgrade/network tests बाकी। |
| CP-007 | Medium | FIXED | `app/lib/utils/bounded_csv.dart:3` | Incremental row/column/cell bounds + paged CSV export; 8MiB preview still bounded in-memory, device profiling बाकी। |
| CP-008 | Medium | FIXED | `app/pubspec.lock:1` | Pinned Flutter 3.50.2 CI ने lock resolve किया; enforced-lock resolution सफल और artifact review/commit हुआ। Analyzer/tests/build फिर भी स्वतंत्र CI checks हैं। |
| CP-009 | Medium | LIVE VERIFICATION REQUIRED | `app/integration_test/audit_acceptance_test.dart:16` | Native SQLCipher/Tink restore/rollback/legacy suites + dedicated-device CI/checklist added; actual execution/evidence बाकी। |
| CP-010 | Low | FIXED | `docs/BUILDING.md:1` | README canonical bootstrap से linked; same native CI recipe, fonts, lock/signing limits documented। |
| CP-011 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/screens/backup_screen.dart:328` | Nonempty/audit-only restore का explicit isolated route; audit rows नहीं हटते। Native activation check बाकी। |
| CP-012 | Low | FIXED | `app/lib/ui/confirm_delete.dart:5` | Recovery/identity/reminder/CSV/transfer policies extracted; existing delete dialogs shared. Large legacy files और 21 advisory duplicate windows remain; broad rewrite नहीं। |
| CP-013 | Medium | FIXED | `app/lib/screens/case_form_screen.dart:1921` | Saved/pending legacy rename display metadata only; persisted byte paths immutable। |
| CP-014 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/utils/full_backup.dart:990` | Attempt-owned unwind + original empty-target audit key restoration; UI restores isolated. Kill/low-disk/transaction fault device matrix बाकी। |
| CP-015 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/services/reminder_reconciler.dart:3` | Stable-ID upsert before obsolete cancellation; individual failure continues without discarding desired old IDs. Plugin failure verification बाकी। |
| CP-016 | Medium | FIXED | `app/lib/utils/case_extraction_identity.dart:6` | Shared valid CNR or complete case/court/FIR/year/station; known conflicts block both fusion and OCR recovery। |
| CP-017 | High | FIXED | `app/lib/utils/backup_manifest.dart:144` | 64K learner bound used by backup; >16K safe-rule regressions; Self-Learning ON। |
| CP-018 | Medium | FIXED | `app/lib/utils/portable_preferences.dart:22` | Same canonical portable-rule allowlist on duplicate export/restore paths; unsafe-only scopes normalize to empty। |
| CP-019 | Medium | FIXED | `app/lib/utils/health_check_service.dart:280` | Case/Dak/intake-source vault coverage in bounded pages; no evidence auto-deletion। |
| CP-020 | Medium | FIXED | `app/lib/utils/portable_backup_service.dart:92` | Setting changes only preference; prune only after next successful verified export। |
| CP-021 | Medium | FIXED | `app/lib/services/audit_trail_service.dart:139` | Complete sequence/link/digest verification in 256-row pages, including restore; no audit truncation or schema change। |

## Data preservation and compatibility

- कोई database column या schema version नहीं बढ़ाया गया; existing SQL migrations/constraints retained. Self-Learning हमेशा ON है। App Lock, Screenshot Protection और अतिरिक्त AI warning UI नहीं जोड़े गए।
- Recovery पहले अलग SQLCipher DB, vault directory और DB/audit/vault key namespace में restore/verify करती है। Original paths, key material, audit-only records, staged user documents और existing generation कभी clear/overwrite नहीं होते। Failed/unpublished generations retained हैं; auto-purge नहीं।
- Verified selection atomic file rename से publish होती है। Current isolate अपना original register बनाए रखता है; completion UI business controls हटाती है और ऐप बंद करके दोबारा खोलने देती है। अगला startup candidate अपनाता है। इससे old in-flight operations में नए DB/vault/audit state का मिश्रण नहीं होता। Optional preferences successful publication के बाद ही best-effort, bounded और missing-only restore होती हैं।
- Old V1 encrypted backups और streamed V2 containers supported रहते हैं। Existing unmarked CSV import unchanged है। New case CSV में existing columns/order के बाद CSV-only `__pairvi_csv_v1` marker है; यह DB column नहीं है। Formula/leading-apostrophe escaping reversible है; safety-prefix का एक character हटने के बाद original 32K semantic limit लागू है। Case CSV पूर्ण encrypted backup का विकल्प नहीं है।
- CSV preview को existing 8MiB/10,000-row cap के भीतर memory चाहिए; incremental parsing oversized input को early reject करती है। CSV export 128-row consistent SQL pages और audit verification 256-row pages में होती है।
- Functional refactoring scoped है: identity, recovery, reminder lifecycle/diff, CSV codec/parser, updater transfer and existing delete confirmation shared helpers. Hygiene के 21 remaining repeated 12-line windows advisory हैं; large legacy files remain, broad architectural rewrite नहीं किया गया।

## Local commits

Git author configuration absent थी; commits में explicit local `Codex <codex@users.noreply.github.com>` identity इस्तेमाल की गई, global Git identity नहीं बदली गई।

| Commit | Scope |
| --- | --- |
| `ef186ba` | fix: isolate backup recovery and protect retained register data (batch 1) |
| `3dcbca5` | fix: require complete shared identity before AI case fusion (batch 2) |
| `0692f58` | fix: reconcile all reminder lifecycles without dropping valid schedules (batch 3) |
| `713192a` | fix: bound CSV processing and page complete audit verification (batch 4) |
| `79f52d9` | fix: bound APK transfers and pin native build inputs (batch 5) |
| `467ddcf` | Batch 6 — native acceptance coverage, recovery publication safeguards and fresh audit regressions. |

## Validation and evidence

- सभी **30 available Python `test_*.py` scripts + source hygiene = 31 checks** final source पर चलाने का runner: `.github/scripts/run_audit_checks.py`। Full per-script stdout/stderr/result checkpoint: `COURT_PAIRVI_TEST_RESULTS.json`। Final result: **31/31 PASS**. Earlier temporary source-contract failure was corrected before this final run.
- SQLite/migration/integrity fixtures, release-signing temporary Git fixtures, updater/backup/native-channel contracts, font checksum/tamper and bootstrap extraction checks शामिल हैं। Source-contract assertions Dart behavior execution के बराबर नहीं हैं।
- Added Dart tests: generation/key isolation; explicit publication/corrupt pointer; >16K rules/unsafe aliases; non-pruning retention; full case identity; stalled preferences; reminder partial failure/expiry/revocation; CSV limits/quoting/round-trip; paged audit tamper/gaps; transfer stall/trickle/cancel; shared delete-dialog behavior. Existing manifest bound tests extended.
- SDK-only `integration_test` suite actual SQLCipher rollback/retry, native vault verification, streamed isolated restore preparation and legacy backup restore के लिए तैयार है। Dedicated self-hosted Android CI job opt-in/trusted-main है। **Flutter analyze/test/build, integration/device job और live-provider tests यहाँ NOT RUN हैं**: Flutter/Dart SDK उपलब्ध नहीं; ADB मौजूद है, पर इस branch का APK/device acceptance नहीं चलाया गया। इस session में CI trigger नहीं किया।
- कोई heavy SDK/package download नहीं। केवल 581,472 bytes के two Hind font files immutable Google Fonts commit `ae83d01507fdd7827fb654f3760c4906e3f0abe0` से vendored हुए; source URLs/checksums `app/assets/fonts/manifest.json` में हैं। Existing SIL OFL license retained.

## Remaining work and verification checklist

1. CP-008 का वास्तविक pinned-SDK lock generate/enforce/review/commit पूरा है। CI run में lock verification पास हुआ; अगला run committed lock को enforced mode में जाँचेगा।
2. Flutter analyzer, सभी unit/widget regressions और `app/integration_test/audit_acceptance_test.dart` चलाएँ। Native publication/restart, corruption, missing keys, kill boundaries, low disk, vault viewer/persistence और original generation preservation की evidence लें।
3. Task/witness/Dak reminder reboot/resume/permission/OEM/Doze and failure reconciliation, CSV spreadsheet behavior/memory, signed APK compatibility/network failures का real-device acceptance करें।
4. Authorized synthetic live OCR/AI single/fallback/parallel/combined, all ten Dak categories/subject mappings, CNR/eCourts existing-case guards, API secret non-export और offline/cross-module workflows verify करें।

Detailed measurable matrix and commands: `docs/AUDIT_DEVICE_VERIFICATION.md`; canonical build: `docs/BUILDING.md`. No GitHub push या main merge हुआ है।

## Changed files (63)

- `.github/scripts/bootstrap_android.py`
- `.github/scripts/configure_vault_crypto.py`
- `.github/scripts/run_audit_checks.py`
- `.github/scripts/test_build_inputs.py`
- `.github/scripts/test_comprehensive_audit_fixes.py`
- `.github/scripts/test_pairvi_tasks.py`
- `.github/scripts/verify_build_inputs.py`
- `.github/workflows/main.yml`
- `.gitignore`
- `COURT_PAIRVI_AUDIT.md`
- `COURT_PAIRVI_AUDIT_PROGRESS.md`
- `COURT_PAIRVI_FIX_REPORT.md`
- `COURT_PAIRVI_TEST_RESULTS.json`
- `COURT_PAIRVI_TEST_RESULTS.txt`
- `README.md`
- `app/README.md`
- `app/assets/fonts/Hind-Regular.ttf`
- `app/assets/fonts/Hind-SemiBold.ttf`
- `app/assets/fonts/manifest.json`
- `app/integration_test/audit_acceptance_test.dart`
- `app/lib/database/database_helper.dart`
- `app/lib/main.dart`
- `app/lib/screens/backup_screen.dart`
- `app/lib/screens/case_detail_screen.dart`
- `app/lib/screens/case_form_screen.dart`
- `app/lib/screens/home_screen.dart`
- `app/lib/screens/register_recovery_screen.dart`
- `app/lib/services/app_update_service.dart`
- `app/lib/services/attachment_vault_service.dart`
- `app/lib/services/audit_trail_service.dart`
- `app/lib/services/case_spreadsheet_import.dart`
- `app/lib/services/case_spreadsheet_source.dart`
- `app/lib/services/document_vault_storage.dart`
- `app/lib/services/ocr_ai_evidence.dart`
- `app/lib/services/pairvi_ai_fusion.dart`
- `app/lib/services/register_profile.dart`
- `app/lib/services/register_recovery_service.dart`
- `app/lib/services/reminder_lifecycle_service.dart`
- `app/lib/services/reminder_reconciler.dart`
- `app/lib/services/update_transfer.dart`
- `app/lib/ui/app_theme.dart`
- `app/lib/ui/confirm_delete.dart`
- `app/lib/utils/backup_manifest.dart`
- `app/lib/utils/bounded_csv.dart`
- `app/lib/utils/case_extraction_identity.dart`
- `app/lib/utils/full_backup.dart`
- `app/lib/utils/health_check_service.dart`
- `app/lib/utils/notification_helper.dart`
- `app/lib/utils/portable_backup_service.dart`
- `app/lib/utils/portable_preferences.dart`
- `app/lib/utils/register_csv_codec.dart`
- `app/lib/utils/secure_settings.dart`
- `app/lib/widgets/app_update_card.dart`
- `app/pubspec.yaml`
- `app/test/audit_csv_paging_regression_test.dart`
- `app/test/audit_recovery_regression_test.dart`
- `app/test/audit_reminder_regression_test.dart`
- `app/test/backup_manifest_test.dart`
- `app/test/case_extraction_identity_test.dart`
- `app/test/confirm_delete_test.dart`
- `app/test/update_transfer_test.dart`
- `docs/AUDIT_DEVICE_VERIFICATION.md`
- `docs/BUILDING.md`

## Batch 6 verification checkpoint

Final lightweight runner: **31/31 PASS** (30 Python regression scripts + source hygiene); hygiene examined 196 production Dart files and reported 21 advisory repeated windows. `git diff --check` PASS. Compared database diff against baseline: no added CREATE/ALTER/ADD COLUMN/schema-version declaration. Flutter और Dart अनुपलब्ध हैं। ADB binary उपलब्ध है; device connectivity/installed-build acceptance probe नहीं किया गया। Analyzer/unit/widget/build/native/live execution remains NOT RUN. No source test failures remain in the available host suite.

## Final repository checkpoint

All six requested batch commits exist locally; latest source/test commit `467ddcf`. Final documentation checkpoint records the complete list. Working branch is `feat/comprehensive-audit-fixes-v1`; no push or main merge. To resume: address CP-008 with the real pinned SDK, then run the unexecuted Flutter/native/live checklist; treat analyzer/device failures as new evidence requiring fixes rather than assuming this source audit proves runtime correctness.

## CI preparation checkpoint — 2026-12-31

- Added the feature branch to push triggers so branch pushes receive the same Flutter CI as PRs.
- CI now generates `app/pubspec.lock` with pinned Flutter when absent, verifies it with `flutter pub get --enforce-lockfile`, checks it did not change during enforcement, and retains the resolved lock as a short-lived workflow artifact. A lock already committed is enforced directly. Tagged release still requires a reviewed committed lock.
- Added source-hygiene coverage for branch trigger, lock generation/enforcement, analyzer, tests, and split APK build wiring.
- Local lightweight validation after the workflow edit: 31/31 Python/source-hygiene checks PASS. `git diff --check` clean. Flutter/Dart unavailable locally; PR CI must supply the actual analyzer, test, lock, and APK results.
- Credentials and signing material remain GitHub-secret-only: no key files, environment files, database files, or credentials were found among tracked additions. No DB columns were added. Self-Learning remains always-on.
- Push/PR and CI outcomes are recorded in `COURT_PAIRVI_AUDIT_PROGRESS.md` when available; do not merge main.
- First GitHub Actions run generated and enforced the real lock successfully. Analyzer then failed on one warning, `app/lib/main.dart:33` unused `notification_helper.dart` import; that import was removed for the next run. The first run's analyze/test/APK step stopped before Flutter tests or APK build, so those remain pending.
- A later run passed both resolution modes but tripped the lock-drift guard; its retained artifact matched the committed bytes. The guard now compares the tracked lock directly with Git after enforced resolution. This correction is queued for CI.
- Run `52890170054` passed lock validation and Flutter analyze, then exposed a stale combined-AI widget fixture. It now supplies full CP-016 identity and page-0 evidence; the test selection key was also updated from crime-number position 2 to sections position 5. Production identity protection remains unchanged. Flutter tests and APK build require the next CI run.

## Final GitHub CI verification — 2026-12-31

- Final source/test HEAD verified: `f0282e003450b06e3969bab24180fc27a460464b`.
- Both final-HEAD workflows passed: push run `52892778470` and PR run `52892785910`. The committed lock resolved/enforced under pinned Flutter 3.50.2; analyzer, full Flutter test suite, split-per-ABI release APK build and APK size audit all passed.
- Split APK and size report artifact uploaded (`court-pairvi-register-split-apks`, 84,507,632-byte artifact bundle). The release-only universal APK, keystore setup, signing and publication steps were skipped for this feature-branch PR. No APK was published as a release.
- Local Python/source-hygiene checks: **31/31 PASS**. No database columns added; Self-Learning remains always-on. Credential/signing/private-data scan found no tracked secret files or key-like diff additions.
- Native/device acceptance and live OCR/AI/CNR/eCourts/provider verification were not run. The opt-in self-hosted Android job was skipped and must not be treated as PASS.
- PR #99: https://github.com/rsssss00123654-web/court-pairvi-app/pull/99 (OPEN, not merged).
