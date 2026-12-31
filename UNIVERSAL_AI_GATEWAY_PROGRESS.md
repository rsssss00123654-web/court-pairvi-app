# Universal AI Gateway V2 — Progress Checkpoint

## Consolidated implementation checkpoint — 2026-12-31

The settings/execution batch now carries typed OpenRouter model text/vision metadata from authenticated model discovery through the displayed Settings catalog into persisted model capability tags. Unknown metadata stays unknown; no PDF/reasoning capability is inferred from names or descriptions. Gemini generation-capable discoveries are marked text-capable. The actual Pairvi model chooser also accepts a per-request network concurrency cap (1/2/3/4/6/8) independently of how many eligible entries are selected; the chosen cap is passed to the existing bounded scheduler. Regression coverage covers typed capability persistence, fake-name non-inference, Select All and concurrency choice.

Existing Case/Dak/witness/document entry points share the consent-gated `PairviAiScreen` path already; Dak proposals still return through the existing category mapper and reconciliation pipeline. This batch adds no new document-data path, database field, or provider request.

Checks: `.github/scripts/run_audit_checks.py` **31/31 PASS**; `git diff --check` PASS. Flutter is not installed locally, so new Dart/widget tests await final PR CI. Prior pushed HEAD `2b6688485259fb2cc95916976f81609389de61d8` has push run `52985106615` and PR run `52985115039`; check actual conclusions during final verification. No live-provider requests or Android-device tests were run.

Batch files: `app/lib/services/universal_ai_gateway.dart`, `app/lib/screens/universal_ai_settings_screen.dart`, `app/lib/screens/pairvi_ai_screen.dart`, `app/test/universal_ai_gateway_test.dart`, and `app/test/universal_ai_app_flow_test.dart`. Keep these together as one checkpoint; do not launch per-file CI runs.

Security/integration follow-up in the same functional group: the Pairvi chooser now lists only enabled, text-capable models whose free status was explicitly confirmed, so Select All cannot include unknown-cost models. The unknown-cost-only widget path now asserts zero provider requests; universal request-builder tests check Dak category and witness-specific form instructions. Python/source-hygiene was rerun after these changes: **31/31 PASS**. These tests await final CI.

Observed CI failure on superseded pushed HEAD `2b6688485259fb2cc95916976f81609389de61d8`: PR run `52985115039` and push run `52985106615` each reached Flutter tests and reported **1,180 passed / 3 failed**. The failures were test interaction setup (a selection counter asserted before reliably toggling the row, and Advanced Settings fields/buttons tapped while off-screen); the generated APK step was skipped after the test command failed. Updated the model chooser with stable control keys and changed widget tests to ensure visibility/tap the controls directly. This fix is in the next unpushed checkpoint; fresh CI still required.

First CI for consolidated `2f9015f5ca10cc03147c17621f1678b86fc99832` runs `52987389813` and `52987382759` reached Flutter tests but failed **1,182 passed / 4 failed**. Logs isolated failures to the same picker selection and custom ExpansionTile re-open/setup, plus a `pumpAndSettle` timeout. Follow-up now uses checkbox child taps/state assertions, a keyed mode dropdown with bounded pumps, and explicitly reopens Advanced Provider after save/import. Flutter tests still require one fresh push/CI run; no APK was built from the failed run.

The next CI (`fdd324f8b57f30ff2d8122ee81b1be0fe87ad42f`, runs `52988636412`/`52988630907`) passed the two picker tests; 1,184 total passed and 2 provider-settings widgets failed because the test reopened an already-open section and expected one match where the export modal and retained input both contained the same text. Latest test changes open the section only when its controls are absent, target the edit tooltip, and use exact result text. Latest failed run made no APK; these fixes need the next CI batch.

CI on `dca46bb13172de5343ae501dc99109595c5c600d` passed the picker and custom-provider import/export tests: **1,185 passed / 1 failed**. The only failure was that the edit icon remained below the viewport after its parent tile was scrolled into view. The test now calls `ensureVisible` on the actual edit control before tapping. Analyzer completed; APK remained skipped because of the one failing widget. One fresh CI run is required.

CI on `3fa06f4cdfde33fca2823c0d840db2fc1f7cbc5f` passed 1,185 tests and again failed only at that edit target: it remained 9 px below the 1200 px surface despite `ensureVisible`. The provider-management widget test now uses a 1600 px surface to expose the full advanced panel; application behavior is not changed for this test-only viewport constraint. Latest run also skipped APK.

## Active resume checkpoint — 2026-12-31

### Current state after resume batches

Latest pushed HEAD: `440ed1267fee781727c1b2ebb5e31acd79666b1a`. PR #99 is OPEN. Push run `52984254099` and PR run `52984264323` are queued/pending; earlier runs for superseded commits are being cancelled. `cancel-in-progress: true` and a 45-minute job timeout already exist in `.github/workflows/main.yml`; the queue was held by stale in-progress runs and was freed using GitHub's force-cancel API. No workflow source change was needed.

Commits since resume: `04ada7b` enables separately keyed models for one provider with 401 slot isolation and shared provider 429 cooldown; `24fdf7b` adds a safe custom request path; `a479728` adds custom-provider editing, v4 endpoint/protocol/path-bound credentials and in-flight duplicate suppression; `440ed12` uses OpenRouter's docs-verified account-accessible model list endpoint. All local Python/source hygiene reruns were 31/31 PASS; Flutter results for these commits remain pending. Current uncommitted change only adds selected/available model count UI plus widget assertion.

### Batch: same-provider independent key slots

Starting from pushed `4aa5aeffe5020899131bef744b424b680545d18c`, allowed the model picker and `UniversalAiPairviBatch` to execute distinct models for one provider using separately selected endpoint-bound key slots. A 401 invalidates only that key slot; 429 cooldown remains provider-wide, so sequential fallback cannot use another key to evade rate limits. Added mocked fallback regression coverage for 401 on key A followed by a valid selected key B. Report rows AI-026/038/040/072 were corrected; status remains PARTIAL until remaining management/quota gaps and CI evidence are resolved. Changes are in the current worktree; run `git diff --check`, local Python suite, then commit/push. CI for starting HEAD is still running.

Repository branch: `feat/comprehensive-audit-fixes-v1`; PR #99 remains open against `main`. Starting HEAD: `9e584819ed254c1e869620f03a5f4bd2b3fc73d6`. Existing CI runs `52978644444` (push) and `52978650627` (PR) were still in progress at resume, running against that starting HEAD.

Pushed since that historical run: `4aa5aeffe5020899131bef744b424b680545d18c` (provider-reported token usage) and `04ada7bc05f324dcf7e3fde40d2cf28d0cd0149e` (separately keyed same-provider models). The historical run `52978644444/52978650627` was cancelled as stale. CI for `4aa5aef` had started; run `52979479845` was still in progress, and the PR counterpart was cancelled. The `04ada7b` push/PR runs `52982573492/52982582110` were queued/pending at last check.

This checkpoint adds provider-reported token accounting end-to-end: gateway usage extraction for Chat Completions, Responses, Gemini and Cohere response shapes; storage by provider/model/credential slot; legacy 7-field storage compatibility; UI display only when actual usage exists; mocked protocol and persistence tests. It does not estimate missing token counts or infer cost. AI-080 is PARTIAL (no pricing/spend enforcement); AI-075 and AI-084 are PARTIAL (UI blocks repeat submit while busy; no shared request cache/idempotency). Token counters saturate at the validated storage bound.

Worktree changes awaiting tests/commit: gateway, usage storage, Pairvi routing, settings display, two Flutter test files and report evidence. Run all Python/source-hygiene checks, inspect result, restore generated artifacts if any, commit/push, then check latest PR CI analyze/tests/APK. Flutter/device/provider tests must not be marked passed without evidence.

Current interim task classification: **7 IMPLEMENTED, 139 PARTIAL, 2 NOT IMPLEMENTED, 0 LIVE VERIFICATION REQUIRED, 2 NOT APPLICABLE**. Source gaps and real-device/live-provider verification remain; no DB schema changes, Self-Learning changes, paid calls, merge, or App Lock/Screenshot Protection.

### Next batch: configurable custom request path

Adds an optional validated request suffix for custom OpenAI-compatible providers, persisted in custom-provider configuration and editable in Advanced Settings. Old configs with no field continue using `/chat/completions`; unsafe traversal, query and fragment forms are rejected. Model-list path remains separate. Arbitrary JSON request/response mapping is still not implemented. Regression tests cover round-trip, old-config default and unsafe path rejection. Worktree currently uncommitted; run diff/Python checks, commit and push after this batch. CI for `04ada7b` is queued/pending.

### Follow-up: custom provider editing and credential binding

The Advanced provider list now exposes edit for saved custom entries (provider ID, root URL, protocol and auth remain fixed while editing to avoid silent credential rebind; name and supported paths can be adjusted). Gateway credential records moved to v4 binding provider ID, root URL, protocol and custom request path. Existing v2/v3 records are read only under their legacy binding and only when no new custom path is configured. Added a test that a changed request path cannot reuse the old key. This work is part of the same uncommitted batch; run diff/Python checks and push with the custom-path batch.

### Next independent gap: duplicate in-flight batches

`UniversalAiPairviBatch` now hashes a canonical snapshot of instruction, form, mode, selected model/key-slot IDs and approved endpoints in memory and shares only identical in-flight work. It does not persist fingerprints, cache completed results, log document text, or create provider idempotency claims. Added concurrency test asserting one network call and one usage record for two simultaneous identical submissions. Report AI-075/084 remain PARTIAL because other modules are not globally deduplicated. Include this in the pending batch after diff/Python checks.

### Provider-scoped discovery correction

Official OpenRouter docs identify `GET /api/v1/models/user` as the authenticated catalog filtered to models accessible by the API key, while `/models` is a public catalog. The verified preset now uses `/models/user`; a mocked app-flow test asserts exact host and path. Compatibility matrix and AI-020 evidence updated. No real key or network request was used. Source: https://openrouter.ai/docs/api_reference/models. This change awaits Python checks/commit; CI remains queued behind older runs.

Provider config import/export is now available in Advanced Settings. Import uses the strict credential-free parser, rejects duplicates/unsafe fields and does not provision keys; export is selectable/copyable JSON. A widget test verifies import persistence and that exported config contains no API-key field. AI-032 is classified IMPLEMENTED; latest-head CI remains pending.

Updated: 2026-12-31 UTC  
Branch: `feat/comprehensive-audit-fixes-v1`  
PR: [#99](https://github.com/rsssss00123654-web/court-pairvi-app/pull/99)  
Baseline: `8039527` (`feat: add universal AI gateway protocol core`)

## Current state

CI correction: [run 52946823048](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52946823048) failed analysis on a nullable status-code comparison in the safe error labels. The comparison now uses a non-null default. A Cloudflare test also now uses the actual `cloudflare_workers_ai` registry ID. Fresh CI is required; this failed run did not reach Flutter tests or APK build.

Local endpoint follow-up allows explicitly enabled HTTP only on literal `127.0.0.1` or `::1`; remote HTTP remains rejected. The key vault binds scheme, host, port and base path. This configuration remains backward compatible with older custom definitions; synthetic tests await CI and Android loopback connectivity remains unverified.

Credential-health follow-up isolates 401-rejected credential slots in memory so other models do not repeatedly send the same rejected key. Other slots are independent; rejection state clears on restart or explicit reset and does not currently survive process death. Safe status-specific errors are shown in model notes without raw provider bodies. Synthetic tests await CI.

CI correction: [run 52945511509](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52945511509) passed analysis but failed three new widget tests because `pumpAndSettle` waited on the indeterminate progress indicator behind the consent dialog. Tests now wait for the actual dialog using bounded pumps; consent/no-request assertions remain. Run stopped before APK build. The correction awaits fresh CI.

Usage follow-up records bounded local request/success/failure and aggregate latency metadata per provider/model/credential slot, and shows model totals in settings. It records no key, prompt, document or response content. Updates are serialized in one isolate and best effort; interrupted requests can be missing. Token usage, provider-wide dashboard and monetary billing limits are still open. Synthetic tests are written and await CI.

Cloudflare follow-up adds optional account ID to the secure-storage model configuration (not the database), presents the account-scoped endpoint for approval, and binds credential lookup to that account. Older catalog entries without an account ID remain readable. Multiple accounts/keys for one provider cannot be combined in a single task under the current quota-safety rule. Synthetic regression tests await CI; live Cloudflare verification remains open.

CI correction: run [52945046125](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52945046125) failed Flutter analyze because the new model menu used `items` instead of `itemBuilder` on `PopupMenuButton`. The source is corrected; rerun CI on the next commit. This failure occurred before Flutter tests or APK build in that run.

Custom authentication follow-up supports a user-specified credential header and a restricted key-only/Bearer/Token prefix. Custom config export contains the header name and prefix but no key; dangerous transport headers and arbitrary secret-like prefixes are rejected. Existing six-field provider configurations remain importable. Synthetic regression coverage awaits CI.

Cost safety: the application selection dialog currently rejects models whose free status has not been explicitly confirmed, because monetary budget enforcement is not yet implemented. It does not treat unknown cost as free or initiate paid generation. User confirmation of a free model is an assertion, not verified pricing. Implement budget/usage controls and verified cost metadata before enabling paid/unknown-cost app requests. Synthetic widget test awaits CI.

Privacy follow-up: verified OpenRouter gateway requests preserve the existing no-data-collection/zero-data-retention routing parameters, and the consent list identifies that OpenRouter/Hugging Face may send text to a model provider. The synthetic transport test awaits CI; provider behavior needs live verification.

OCR integration follow-up: when the existing OCR policy allows cloud review and local OCR evidence is available, the Universal AI path sends only OCR text, clearly identifies that in the destination consent, maps returned quotes back to uniquely identified source pages, and applies existing OCR conflict constraints. Offline OCR mode remains local; no image/PDF bytes are sent through the text gateway. An injected-evidence widget test is written but awaits CI and actual device OCR has not been tested. Vision/PDF-native gateway adapters and broad category/device acceptance remain open.

Text-flow integration checkpoint: `PairviAiScreen` offers an explicit Universal AI choice for a new text request. The selection dialog shows each provider/model and exact endpoint before sharing; it supports individual/select-all model choices and the four execution modes. Endpoint-bound keys and manual model IDs can be saved offline through the new settings screen. The path uses the existing court decoder, identity-safe text consensus, daily limit, cancellation and local fallback. Widget tests use synthetic transport/storage. Flutter CI for this change is still required. Existing conversation history, full provider setup/discovery, advanced custom settings, cost accounting and broad device integration remain incomplete; the old flows are retained.

Settings follow-up adds an explicit model-discovery button for the selected verified provider, with manual ID fallback and safe error messages; no discovery request is made on typing or saving. Synthetic widget tests are written and await CI. Automatic discovery, model-level capability detection and custom provider UI remain incomplete.

Custom-provider follow-up adds an offline HTTPS base URL/protocol/auth/model-list-path builder backed by the persisted configuration registry. Adding a custom destination clears any key currently in the editor before selecting it. Arbitrary REST mapping, custom authentication header, local HTTP and editing existing destinations are not implemented. Synthetic widget tests await CI.

Widget-test follow-up explicitly scrolls back to the key editor before checking it is cleared after custom-provider creation; this avoids depending on off-screen list children being mounted. Flutter CI remains required.

Model-list follow-up adds persisted enable/disable, ordering and model removal in settings. Removing a model does not delete a possibly shared key slot. Selected models are executed in stored priority order. Synthetic widget regression coverage awaits CI; per-key health/quota and explicit key-slot deletion remain open.

The app now displays completed/total model progress while a Universal AI batch runs. This is per-result progress, not streaming tokens; UI behavior awaits Flutter CI.

Verified checkpoint `96014e9`: PR run [52925604170](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52925604170) and push run [52925597763](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52925597763) succeeded, including Flutter analysis, tests and split APK build. Native acceptance and live providers were not run. Subsequent consensus changes need fresh CI.

The latest text-batch change adds identity-based combination of decoded proposals: only reciprocal unique case matches are combined, conflicting fields and differing people are omitted with review warnings, and unmatched cases / different correspondence pages remain separate. Unit tests are added but await CI. This is still not wired into the app UI or document/OCR paths; conflict review UI and complete fresh audit remain open.

Resume checkpoint: PR CI runs [52920523183](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52920523183) and [52920530104](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52920530104) passed the build job at `1cec1c2`, including Flutter analysis, tests and split APK. The Python/source-hygiene suite passed 31/31 again. A new text-only `UniversalAiPairviBridge` and mocked regression tests are being added: the bridge reuses the existing form prompt, daily request reservation and evidence decoder. It is not yet connected to a user flow, and its new tests need CI verification. It does not send document attachments or establish provider/cost consent by itself.

The service-only dynamic text batch path requires explicit approval of each exact model endpoint, looks up endpoint-bound credentials, checks enabled text capability and cost permission, and uses the existing daily quota and evidence decoder. After 429 it skips the cooling provider and may try another explicitly approved provider; it does not rotate keys to bypass a provider's limits. Its consensus change still needs a court review UI and app dispatch integration. Multiple slots for one provider are deliberately refused within one task. The later cancellation change closes the built-in HTTP client on cancellation; third-party injected transports must implement the optional cancellation contract for physical abort.

Cancellation follow-up: gateway and text batch propagate a cancellation token; built-in IO closes its client and unregisters listeners. Mocked tests await CI. A request already received by a provider may still count toward quota. Python/source-hygiene checks: 31/31 passed.

HTTP deadline follow-up adds an absolute timer that closes the built-in client even if a server trickles bytes continuously. A loopback-only Flutter test is added; it does not contact a provider and has not yet run in CI.

Offline follow-up: after every selected cloud target fails, the text batch can return the existing local parser's result in a separate `offline` field while preserving cloud errors. Cancellation does not trigger this fallback. This is source-level service behavior only; no UI integration or offline OCR device verification is claimed. Mocked Dart test awaits CI.

Batch follow-up adds a synthetic parallel test for two models under one provider and checks that source-unsupported fields are dropped. Runs `52924750711` and `52924755219` cover bridge commit `6f0a7d1`; runs `52925056634` and `52925062452` cover batch commit `ec7a869`. Check their actual conclusions and run CI again for this follow-up; no pending run counts as a pass.

Reliability follow-up retains only the provider's `Retry-After` response header for 429/503 errors and parses seconds or HTTP dates. Delays up to one year are honored; longer or unrepresentable numeric delays suspend the in-memory provider until reset rather than retrying early. It performs no automatic retries or paid requests. Exponential backoff and persistent key-level health remain open. Dart tests await CI; Python/source-hygiene checks passed 31/31.

Oversized `Retry-After` headers also fail closed instead of being treated as a short delay. Custom authentication cannot occupy transport-controlled headers such as Host, Content-Type or proxy authorization. Cooldowns are currently in memory and are cleared on application restart; persistent cooldown is still open.

Latest reliability work adds a bounded in-memory provider cooldown (429 and three 5xx responses), used by the new text batch service. Concurrent success does not clear an active cooldown. It does not yet track per-key health, persist state across restarts, implement retries/backoff, or affect the existing app dispatch. Mocked tests await CI; local Python/source-hygiene remains 31/31.

The report now expands the earlier grouped review to an interim AI-001..AI-150 index. Current conservative counts: 3 implemented, 131 partial, 13 not implemented and 3 awaiting current-HEAD CI/device verification. These are tracking classifications, not a fresh completed audit. A limited scan of changed files found no private-key, AWS access-key, OpenAI project-key or GitHub token patterns; this is not a comprehensive secret scan.

Next: run CI on the bridge commit; integrate the dynamic catalog and endpoint-bound vault into a consent-aware user-facing flow, then implement remaining model selection, reliability and provider tasks. Do not characterize the bridge as completed app integration. No live provider calls or device tests have been performed.

Latest runtime integration: existing `PairviAiClient._send` obtains the Gemini authentication header from the gateway provider registry and verifies the destination origin/path before attaching the key. Existing `PairviFallbackProvider.endpointFor` resolves Groq, OpenRouter and Cloudflare endpoints via the gateway registry, while retaining the legacy requests, consent, quota, cancellation and evidence decoder. `app/test/pairvi_ai_fallback_test.dart` checks the route mapping; existing `app/test/pairvi_ai_connection_test.dart` exercises Gemini transport headers and destination. New-head Flutter/CI results remain pending. This is only transport/registry integration; dynamic gateway execution, settings and model catalog remain unwired to app flows.

Existing explicitly approved combined-parallel requests now continue after an individual provider failure, while cancellation, local budget exhaustion, storage failure, or changed settings stop subsequent waves. Added `app/test/pairvi_ai_parallel_isolation_test.dart`. Local Python/source-hygiene checks: 31/31 PASS; Flutter tests await CI.

Latest resume: `78dae2659def1d9f1386bb802223f7226f16ea5c` push run [52914398715](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52914398715) passed Flutter analyze, Flutter tests, and split APK build. Native device acceptance was skipped. A model catalog is now added in `app/lib/services/universal_ai_catalog.dart`: encrypted persistence, manually supplied model IDs, duplicate detection by provider/model/key slot, capability and explicit free-cost filters, and strict credential-free JSON import/export. Catalog tests are added in `app/test/universal_ai_catalog_test.dart`; they require fresh CI. Catalog/provider settings and execution still have no UI or app-flow wiring. Unknown-cost entries are excluded unless caller explicitly permits them.

The same catalog file now supports persisted, user-defined HTTPS provider configuration and strict credential-free import/export. It rejects duplicate or preset IDs, self-declared verified providers, unsafe discovery paths, and unexpected fields. Custom auth header mapping, onboarding UI, and runtime routing are not yet implemented. Flutter tests are added but pending CI; no real provider calls were made.

Resume checkpoint: `cbdffd86a26577f79794518276679e564c3edbe7`. Push run [52911536592](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52911536592) succeeded, including Flutter analyze, tests and split APK build. PR run [52911544928](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/52911544928) was still in progress when checked. Native acceptance was skipped and no device or live-provider test was run.

Security fix in this checkpoint: the gateway vault now saves each credential and its endpoint binding in one encrypted record, preventing a failed second write from binding an old key to a newly selected endpoint. Legacy v2 slots remain readable; deletion invalidates their binding before removing the current record. Regression tests cover interrupted replacement and legacy removal. These new Flutter tests await CI; local Python/source hygiene is 31/31.

Follow-up: gateway response decoding rejects explicitly truncated/refused responses and excludes reasoning/thought blocks before returning text. Regression fixtures cover Chat, Responses, Anthropic and Gemini. The existing app still uses legacy clients; this decoder hardening does not establish app-flow integration.

Custom provider validation now rejects self-declared verified profiles, unsafe additional authentication/transport headers, and invalid Gemini model path components. Added mocked regression coverage; Flutter execution pending CI. Existing custom legacy settings are untouched.

Dynamic scheduler targets now include an optional credential-slot identity so two independently configured keys can refer to the same provider/model without accidental duplicate rejection. Duplicate provider/model/slot selections are rejected. This does not add key rotation on rate limits and does not authorize bypassing provider policies; actual app selection and scheduler wiring remain open.

Resume-session commits pushed to PR #99: `2fb2873` (atomic credential binding), `723a8b3` (reject incomplete responses), `9aba76c` (validate custom configuration), `c3bae73` (credential-slot target identity). The CI run for `cbdffd8` passed; `52911544928` was still running. New-head Flutter analyze/test/APK results are not yet available. Next session must check the newest PR-head runs and fix any failures before claiming them green.

Batch 1's protocol core and Batch 2's provider profiles/model discovery are committed and pushed. Batch 3's generic bounded multi-target scheduler is committed and pushed. A secure credential vault is now in Batch 7 work: independent encrypted key slots are pinned to exact provider/base URL, but provider configurations, UI, and legacy settings migration are not done. This is a checkpoint, not a completed Universal AI Gateway delivery. The new gateway is not yet wired into the existing Pairvi AI, OCR, dak, case, and Smart Parser call paths. Do not represent this implementation as production-complete.

Changed in this checkpoint:

- `app/lib/services/universal_ai_gateway.dart`: data-driven definitions, 18 docs-verified provider profiles, HTTPS endpoint validation, auth-header construction, normalized request/response adapters, and bounded model discovery for documented catalog shapes. Unsupported/unverified catalog routes are not guessed.
- `app/test/universal_ai_gateway_test.dart`: mocked tests for registry, envelope mapping, model discovery, response parsing, endpoint validation, secret/header input boundaries and HTTP status behavior. Flutter test execution is pending because Flutter/Dart are not installed in this Termux workspace.
- `app/lib/services/universal_ai_gateway.dart`: generic dynamic selection execution now supports single, sequential fallback, bounded parallel winner selection and caller-provided validated combined output. It caps concurrency independently from target count and carries cancellation/progress callbacks.
- `app/lib/services/universal_ai_gateway.dart`: `UniversalAiCredentialVault` adds unlimited independent encrypted slots and exact provider/base-URL binding through the existing secure settings service; no DB columns or API-key export path were added.
- `app/test/universal_ai_gateway_test.dart`: scheduler fixtures cover bounded concurrency, partial model failure, fallback order, validated combined inputs, single selection and cancellation.
- `AI_PROVIDER_COMPATIBILITY_MATRIX.md`: official-document review for requested brands, shipped profile distinction, and unverified or user-configured providers.

Checks this checkpoint:

- `python3 .github/scripts/run_audit_checks.py`: **31/31 PASS**.
- `git diff --check`: PASS.
- Flutter analyze/tests/APK build: **NOT RUN locally**; must be verified by PR CI.
- Live provider/API/device checks: **NOT RUN**; no credentials supplied and no paid calls made.
- Database columns: unchanged. Self-Learning: existing always-on behavior untouched. App Lock/Screenshot Protection: not added.

## Batch checkpoints

| Batch | Scope | Status | Commit |
|---|---|---|---|
| 1 | Universal gateway and protocol adapters | Core committed/pushed; CI running | `8039527` |
| 2 | Provider registry, detection and discovery | 18 profiles, conservative local OpenRouter/Vaaya prefix detection and bounded model-list path implemented; UI/secure config persistence absent | `1fbc0dc` |
| 3 | Multiple keys and dynamic multi-model execution | Generic scheduler committed; credential slot vault added in worktree; model picker and integration absent | `2feb047` |
| 4 | Consensus, fallback and reliability | Not started | — |
| 5 | Settings and custom provider UI | Not started | — |
| 6 | Court modules and Self-Learning integration | Not started | — |
| 7 | Security, privacy, performance and regression tests | Not started | — |
| 8 | Final audit, CI fixes and APK build | Not started | — |

## Resume order

1. Run PR CI against the current gateway core and fix compile/test failures before extending it.
2. Expand only doc-verified data profiles; verify protocol-specific required headers, endpoint shapes, discovery, price/capability metadata and account/region requirements. Never test an unknown key against candidate hosts.
3. Implement dynamic credential/model storage with existing secure storage (no database columns), then migrate existing Gemini/fallback/custom settings without deleting legacy values.
4. Replace fixed provider-count routing while preserving case identity validation, category rules, Self-Learning ON, explicit cloud-provider permission, local/OCR fallback and user budget controls.
5. Complete module migration, then final AI-001..AI-150 source audit; keep mocked, live-provider and Android-device evidence separate.

## Known gaps at checkpoint

- Conservative local hints exist for documented OpenRouter/Vaaya prefixes only; most providers have no unique verified prefix and correctly remain manual/ambiguous.
- Key slots now exist in encrypted storage and are endpoint-bound; dynamic provider configuration persistence, key-level health/quota, manual catalog persistence, import/export and legacy key migration remain.
- Registry has 18 documented profiles; PiRouter/Arka/Spro remain unverified and no preset was guessed. Alibaba needs explicit workspace/region and Gonka Broker is operator-specific.
- No native model capability discovery or task-specific model routing.
- The app still uses its existing fixed Gemini + fallback provider/policy system; new gateway does not yet drive those flows.
- Parallel execution is provider-enum-bound; no dynamic 1..N model picker, bounded task scheduler or field consensus on new gateway outputs.
- Retry-After, backoff/jitter, cooldown, circuit breaker, metering, duplicate request cache and spending estimates are incomplete.
- Custom protocol mapping is limited to Chat Completions; arbitrary REST request/response mapping is absent.
- Local/self-hosted plain HTTP/loopback endpoints are intentionally not enabled in this initial HTTPS-only profile.
- No CI result for the new Dart files yet and no real API/device checks.

## Resume checkpoint — 2026-12-31 (authoritative latest entry)

Current branch HEAD before this checkpoint: `7864c58df6024281b68332de779a3c99b31e7901`. PR #99 runs `52948800578` and `52948793918` failed the same Flutter test: an oversized numeric `Retry-After` header caused `HttpDate.parse` to throw `HttpException`, which escaped the gateway. The parser now catches malformed provider header exceptions and treats oversized numeric values as requiring reset; it does not shorten a server delay.

Implemented in this worktree:

- `universal_ai_legacy_migration.dart` copies saved Gemini, Groq, OpenRouter and Cloudflare settings into endpoint-bound secure credential slots and the model catalog. It makes no provider requests and leaves all legacy values untouched. OpenRouter is marked free only when its configured model ID ends with the documented `:free` suffix; other imports keep unknown cost blocked.
- Universal AI settings expose an explicit legacy-settings import action. Model creation and reordering/removal/enable changes now use serialized catalog read-modify-write so concurrent updates do not silently discard entries. A failed catalog write may leave an unreachable encrypted credential slot, but does not damage existing settings.
- Mocked Flutter tests cover repeatable import, legacy-value preservation on success/failure, and concurrent catalog updates.
- The Retry-After parsing failure is covered by the existing gateway regression test.

Evidence so far: Python/source-hygiene runner **31/31 PASS**; `git diff --check` PASS. Flutter is unavailable locally; CI has not yet tested this checkpoint. No database/schema files or Self-Learning behavior changed. No live provider call, paid request, native/device test, or APK test was performed locally. Run PR CI after push and continue from its actual result.

Additional source fixes in the next worktree batch: settings now allow user-entered HTTPS endpoints on valid non-default TLS ports while retaining exact origin-bound credentials; the Pairvi universal path falls back to the existing local command parser when every selected cloud model fails and no OCR evidence is available. Local key hints now also recognize documented Groq `gsk_` and Hugging Face `hf_` forms, without sending a key anywhere; regression assertions were added. Socket/timeout network errors are normalized as transient 503 failures so the existing bounded circuit breaker sees them and UI does not expose low-level transport details. These changes are not yet committed/pushed or covered by CI.

Latest checkpoint supersedes the prior pending-CI line: tested source SHA `5086cb512af5af8698e640a3b162d71c4e97122b` passed push run `52976063564` and PR run `52976069325`; each passed Flutter analyze, all 1,177 Flutter tests and split APK builds (51.4/60.1/63.5 MB for armeabi-v7a/arm64-v8a/x86_64). Native/device acceptance and signed release validation were skipped. Refreshed status totals: 6 IMPLEMENTED, 137 PARTIAL, 5 NOT IMPLEMENTED, 0 LIVE VERIFICATION REQUIRED and 2 NOT APPLICABLE. Remaining source gaps include arbitrary REST mapping, model-level capability discovery/routing, field confidence, token/spending accounting and duplicate request prevention. Device and live-provider checks remain unperformed.
