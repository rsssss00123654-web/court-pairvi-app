# Universal AI Gateway V2 — Progress Checkpoint

## Current implementation checkpoint

- Repository: rsssss00123654-web/court-pairvi-app
- Branch: feat/comprehensive-audit-fixes-v1
- PR: #99 (OPEN against main; not merged)
- Latest source commit: ccb0b7ac48daed231f58b79bc5a446c5dd88719a
- Final source audit and AI-001–AI-150 evidence: UNIVERSAL_AI_GATEWAY_REPORT.md
- Provider documentation/protocol distinctions: AI_PROVIDER_COMPATIBILITY_MATRIX.md

## Consolidated batch delivered

Added an explicit API connection test to Universal AI settings for the selected provider and model. It runs only after the user taps the control, sends a minimal “Reply with OK only” prompt, sends no court/document text, and does not save the typed key or model. Mocked app-flow coverage asserts the selected model and that no court fixture is included.

Reused the existing registry, protocol adapters, secure endpoint-bound vault, model catalog, dynamic executor, evidence decoder, consent picker, OCR intake and Dak mapper. No new dependency or database field was introduced. Self-Learning remains always on.

## Verification

- PR workflow [52994920105](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52994920105), source SHA 169972e: SUCCESS.
- Flutter analyze: PASS.
- Flutter tests: 1,187 PASS.
- Split APKs: PASS — armeabi-v7a 51.5 MB, arm64-v8a 60.1 MB, x86_64 63.5 MB.
- Python/source-hygiene: 31/31 PASS.
- git diff --check: PASS.
- Flutter cannot run locally in Termux (`flutter: Permission denied`); CI supplied Flutter/APK evidence.
- Latest CI skipped native_audit_acceptance, signed release validation and publish_release. No live provider/API key or Android device was used.
- Database schema version remains 21; no database column/migration changes were made by this gateway work. App Lock and Screenshot Protection were not added.

## Remaining work

The audit report records exact task-level status and evidence. Material code gaps remain partial: arbitrary REST request/response mapping; broader verified model catalogs and capability routing; spending limits/pricing; persistent health/quota and automatic retry; exhaustive Dak/person/CNR/module acceptance; provider-linked learning quality; and device-level secure-storage/lifecycle verification. AI-049 calibrated confidence and AI-068 automatic retry are not implemented. Live provider and Android device verification remain unperformed.

## Resume instructions

Continue from commit 169972e on this branch. Do not repeat the completed audit or rerun CI for documentation-only edits unless source/build inputs change. Keep any further source fix grouped, regression-tested and on PR #99. Do not merge main.

## Continued implementation checkpoint — parent 718eeb2

Grouped source work currently staged in the working tree (not yet pushed):

- Added deterministic evidence-strength scores after source quote and field validation, preserved them through OCR/review copies, used them for parallel result ranking, and displayed them on review fields. Scores are evidence strength, not calibrated probabilities.
- Added bounded jittered retry for explicit HTTP 429 responses only. It keeps the same endpoint and credential; timeouts, socket errors, 5xx and long Retry-After responses are not replayed.
- Added custom REST JSON request templates and RFC 6901 response text mapping, with size/depth limits, validation, persistence and UI controls.
- Added delayed model discovery after a uniquely recognized key is pasted, limited to providers with a configured model-list route. Ambiguous keys are not probed.
- Persisted provider cooldown and rejected credential metadata in secure settings; request/success/failure/token/latency statistics were already persisted per provider/model/key slot.
- Exposed the existing local daily request cap in Universal AI settings. It is a request-count safety limit, not a monetary billing guarantee.
- Added mocked regressions for evidence scoring, bounded 429 retry, custom REST mappings, persistent health, automatic discovery and daily-limit persistence.

Local evidence: 31/31 Python/source-hygiene checks passed and `git diff --check` passed. Flutter/Dart are unavailable in this Termux session; mocked Flutter tests and APK build remain to be verified in PR CI after the source batch is committed and pushed. No database source or schema was changed. Self-Learning remains enabled.

Outstanding code review targets before the final audit include direct CNR/eCourts gateway coverage, exhaustive category/person/OCR acceptance across existing forms, broader capability metadata only where provider documentation verifies it, and a user-configurable monetary cap only where reliable provider/model price and usage data can support enforcement. Live provider, Android lifecycle/secure-storage and device checks remain external verification.

### Follow-on model catalog and quality checkpoint

- Custom REST model discovery now accepts explicit JSON Pointer paths for the list array, model ID and display name. Existing provider response shapes keep their current defaults; no capability is inferred from a model name.
- Provider/model/key usage history now exposes the share of responses that passed the local structured and evidence decoder. This is validation history, not truth probability or user correction rate.
- Regression coverage includes custom model-list mapping and persisted quality percentage. Python/source-hygiene remains 31/31 PASS; Flutter/APK CI is still pending until this grouped source set is pushed.
- Daily request reservations now occur per actual gateway attempt, so an explicit 429 retry consumes the same local safety budget and cannot bypass the configured request cap.
- CI on 4ea7f89 exposed duplicate-argument and missing-import mistakes in the new gateway test; those were fixed. The corrected run on ca98f5a reached Flutter tests but failed new evidence test expectations, old single-attempt expectations after the intentional bounded 429 retry, cancellation dispatch timing, and widget tests using the secure-store default or a viewport too short for the expanded builder. Corrections are in the current local batch; no APK result was produced by that failed test run.
- Added a 1 MB outbound JSON body cap so a custom request template cannot multiply a text prompt into an oversized payload; rate-limit backoff now exits promptly on cancellation. The corrected CI run for ca98f5a was queued/in progress when this checkpoint was recorded.
- Added a hard-bound regression proving repeated 429 replies stop at three total attempts and reserve budget for each attempt. Health instances now follow the injected secure-settings store, so test and production storage are consistent; no store-less await is introduced before cancellable transport setup.
- Custom REST model catalogs can map an exact capability-array path to the gateway's typed capability names; unknown strings are ignored and names are never inferred. Exportable request templates reject credential fields and recognizable key patterns. The ca98f5a Flutter run reported the specific expectation/timing/fixture issues above; their local corrections are grouped for the next CI run.
- Settings now displays persisted key rejection/provider cooldown state. A successful user-tapped API test clears a rejected flag only for the exact saved key slot whose key matches; unrelated keys/slots remain isolated. Mocked widget coverage verifies this recovery path.

### CI and widget-regression checkpoint — 2027-01-01

- PR run `53018096086` on `ab551c4` ran analyze and the Flutter suite; 1,197 tests passed and two new settings widget tests failed. The first had not selected the manually configured OpenAI provider for a synthetic key. The second asserted a lazily built model row before scrolling it into view. Both test fixtures now select/scroll explicitly.
- The same commit launched duplicate push and pull-request APK runs (`53018089109` and `53018096086`) for the same feature-branch head. Feature branch verification is already covered by the PR event, so the push trigger is narrowed to `main`/`master`. The build-input regression test now enforces this and retains the PR trigger.
- `python3 .github/scripts/run_audit_checks.py`: 31/31 checks pass after this workflow/test adjustment; `git diff --check` passes. The Flutter fix and duplicate-trigger suppression need to be committed and pushed before CI can verify them. Local Flutter/device/live-provider evidence is unavailable.
- The last authoritative source commit before this checkpoint is `ab551c4790b710c592de95e68856357c2fb1c6de`; the working batch contains the two widget fixes and workflow/test changes. No app runtime code or database schema changed in this checkpoint.
- Commit `7ee16b53b0bbd5c2d30b33d417104bf6510927e7` grouped those CI fixes and narrowed push events. Its PR CI reached the Flutter suite: analyze completed without reported errors, 1,198 tests passed, and one health-label assertion failed because the label was part of a longer subtitle string. That test now uses a substring finder and is pushed as `d056df9273b49b59c89fc82cfe81b0e6618b7aff`.
- After the assertion correction, Python/source-hygiene remains 31/31 PASS and `git diff --check` is clean. Run `53089464237` is the authoritative PR workflow for `d056df9`; it completed analyze, Flutter tests and split-ABI APK build successfully. No APK result from `7ee16b5` because the test step failed before build.

### Final CI and fresh audit checkpoint — 2027-01-01

- Run `53089464237` for `d056df9273b49b59c89fc82cfe81b0e6618b7aff` completed successfully: Flutter analyze passed, all 1,199 Flutter tests passed, and split release APKs built (armeabi-v7a 51.62 MB, arm64-v8a 60.26 MB, x86_64 63.59 MB). Release-only validation and device acceptance were skipped by workflow conditions; this is not live-provider or Android-device evidence.
- Python/source-hygiene: 31/31 PASS. `git diff --check` passed. No Flutter SDK was installed locally; CI is the Flutter/APK evidence.
- Fresh task ledger in `UNIVERSAL_AI_GATEWAY_REPORT.md` updates AI-012 (configurable REST adapter), AI-049 (evidence-strength scoring), AI-068 (bounded same-endpoint 429 retry) and AI-113 (provider/model decoder-validation history) to IMPLEMENTED. Current task counts: 72 IMPLEMENTED, 69 PARTIAL, 0 NOT IMPLEMENTED, 7 LIVE VERIFICATION REQUIRED, 2 NOT APPLICABLE.
- Remaining PARTIAL items include provider-specific quota/pricing, incomplete verified model capabilities, app-wide category/person/CNR and native attachment acceptance, correction-linked learning quality, and parallel replacement constrained by destination consent. Live provider and Android-device verification remain outstanding. The report does not claim those gaps closed.
- The final report/matrix edits are documentation-only. Keep branch `feat/comprehensive-audit-fixes-v1`, PR #99 open; do not merge main. Current implementation head before the report-only checkpoint is `d056df9273b49b59c89fc82cfe81b0e6618b7aff`.

### Parallel replacement batch — 2027-01-01

- Added a separately consented reserve pool for Parallel mode. Primary models run first; reserve models are contacted only for failed or locally invalid primary results. The UI names this behavior and shows destination endpoints. The batch service independently validates exact destination binding and rejects overlapping, duplicate, or non-Parallel replacements.
- Added scheduler and widget regressions for reserve dispatch and consent. Commit: `ccb0b7ac48daed231f58b79bc5a446c5dd88719a`.
- CI [53119931345](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53119931345) passed on this SHA: Flutter analyze, 1,201 Flutter tests and split APK build/size audit. `publish_release` and `native_audit_acceptance` were skipped by workflow conditions; no device or live-provider verification occurred.
- Python/source-hygiene checks: 31/31 PASS; `git diff --check`: PASS. Flutter is not executable in local Termux, so Flutter/APK evidence is CI-only.
- The report ledger moves AI-044 to IMPLEMENTED. Totals are 73 IMPLEMENTED, 68 PARTIAL, 0 NOT IMPLEMENTED, 7 LIVE VERIFICATION REQUIRED, 2 NOT APPLICABLE, 0 BLOCKED. Remaining items are still recorded rather than inferred closed.
- No database schema changes or new dependencies. Self-Learning remains ON.

### Provider quota and credential lifecycle batch — 2027-01-01

- Commit `91b880e` adds persistence and per-model/key display for provider-reported request/token quota counters. Only a small allowlist of numeric response headers is retained; these are advisory provider counters, not pricing or a monetary spend guarantee.
- Universal AI settings can remove a credential slot together with all linked model entries. Catalog/credential deletion failures attempt to restore the still-bound key; health cleanup is isolated and does not misreport successful deletion as a credential failure.
- Added parser, persistence, callback, key-isolation, deletion-failure rollback and widget regressions. Python/source-hygiene passed 31/31 and `git diff --check` passed. Flutter tests and APK verification have not yet run for this commit; local Flutter/Dart are unavailable.
- No database schema/columns or dependencies changed; Self-Learning remains ON. This is a grouped implementation checkpoint, not a fresh AI-001–AI-150 status audit. Continue grouped source work from `91b880e`; run comprehensive CI and refresh task counts only after source gaps are addressed.

### Provider-linked review quality batch — 2027-01-01

- Commit `23cf966` records aggregate counts for explicit user-reviewed model outputs, linked to provider/model/key slot. Ambiguous record identity is left unscored; no source text or court values are stored. Settings display the review-acceptance share.
- This measures review selection, not downstream correction accuracy, and does not teach parser rules from AI output. Existing Self-Learning stays always on and keeps using its verified/saved-record paths.
- Regression coverage checks counter validation, persistence across later requests, provider linkage and the Pairvi review path. Python/source-hygiene: 31/31 PASS; `git diff --check`: PASS. Flutter/Dart tests still await PR CI.
- No database columns/schema or dependencies changed. The historical task ledger is not recounted here; final fresh audit remains pending.

### Final grouped audit and CI checkpoint — 2027-01-01

- Fresh AI-001–AI-150 ledger at `f9822bc04356bb054e0108d8f100b4ebe97a05bd`: 123 IMPLEMENTED, 16 PARTIAL, 9 LIVE VERIFICATION REQUIRED, 2 NOT APPLICABLE, 0 NOT IMPLEMENTED and 0 BLOCKED. The report lists every remaining PARTIAL ID and why; these are not marked live-only.
- Source CI run `53128726910` passed analyze, 1,206 Flutter tests and split APK build/size audit. Sizes: arm64-v8a 60.26 MB, armeabi-v7a 51.66 MB, x86_64 63.66 MB. Universal APK/release signing and native acceptance were skipped by workflow conditions. No live providers or Android devices were tested.
- Run `53127650446` found invalid `HttpHeaders.map` and a sync/async catalog callback; fixed in `cad3877`. Run `53128107973` found the new review-flow test used proposal key 0 instead of turn key 1; corrected in `f9822bc` and the next CI passed.
- Python/source-hygiene remains 31/31 PASS; no local Flutter/Dart binary. No database changes or dependencies; schema remains v21, Self-Learning ON, PR #99 open and unmerged. Resume from the latest pushed report checkpoint; only listed PARTIAL scope plus real provider/Android verification remains.

### Discovery, structured output and credential-scan checkpoint — 2027-01-01

- DeepSeek model discovery uses its documented `/models` endpoint and only explicit modality metadata. Cohere's documented `/v1/models` catalog is paginated with bounded page/count/response limits and selects entries advertising the chat endpoint. Other unverified catalog behavior remains open. Mocked regression tests cover model labels, capabilities, pagination and repeated-token rejection; no provider was called live.
- Gemini discovery now also follows its documented page tokens, retaining entries advertising `generateContent` only when their IDs are usable by the generation endpoint; mocked pagination coverage passed in the CI run below.
- Anthropic discovery follows documented `has_more`/`last_id` cursors with the same bounds and rejects missing or repeated cursors. Mocked tests passed in CI; live provider verification remains pending.
- Cerebras, SambaNova and hosted NVIDIA NIM discovery use their documented model-list endpoints. Mocked tests passed in the CI run below; live access remains unverified.
- The Pairvi batch sends native JSON configuration for explicitly structured-capable Gemini/Cohere models and retains text fallback for others. The request deduplication fingerprint includes capability and enablement metadata. Mocked Flutter regressions passed in CI.
- In-flight request deduplication is scoped to its credential vault and request-limit store, so independent vaults or accounting scopes cannot share a result. A concurrent mocked regression passed in CI.
- Added a narrow CI check for high-confidence credentials in added lines and common signing-keystore file extensions across PR commit history, including later-deleted files. Synthetic-history tests cover both; it is not a complete secrets or private-data scan.
- Python/source-hygiene checks: 32/32 passed after the discovery edits; credential scanner test and `git diff --check` passed. Local Flutter/Dart remain unavailable. No database or dependency changes. A fresh 150-item audit, final CI and remaining source gaps are still outstanding.
- CI queue recovery: superseded run `53151043567` did not stop after ordinary cancellation while the build job used `always()`. It was force-cancelled through GitHub's documented endpoint. The build condition now uses `!cancelled()` while retaining both release-validation checks; the release-gate regression passes locally. The resulting workflow still needs GitHub CI verification.
- CI run [53151582138](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53151582138) passed for source `f8c0976905f73807a3f9bf3969309aac0edbe27c`: Flutter analyze completed with 796 nonfatal informational issues, 1,214 Flutter tests passed, and the split release APKs built (arm64-v8a 60.26 MB, armeabi-v7a 51.66 MB, x86_64 63.66 MB). Signed/universal publication, native acceptance and live providers were not tested.
- Latest source CI [53154733057](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53154733057) passed on `f4a93e8968bc3871b268e21c019dfa1fa7e04ac9`: Flutter analyze completed with 796 nonfatal informational issues, 1,216 Flutter tests passed, and all three split APKs built (arm64-v8a 60.26 MB, armeabi-v7a 51.66 MB, x86_64 63.66 MB). Native acceptance and release publication were skipped; no live provider or device verification was performed. Python/source-hygiene: 32/32 passed. Remaining source gaps are listed in the report; the 150-task fresh audit has not been completed.
