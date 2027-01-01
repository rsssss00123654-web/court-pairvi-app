# Universal AI Gateway V2 — Audit and Implementation Checkpoint

Fresh grouped audit for this report was performed at source SHA `f9822bc04356bb054e0108d8f100b4ebe97a05bd`. PR #99 remains open on `feat/comprehensive-audit-fixes-v1`; main was not merged.

## Audit totals

- IMPLEMENTED: 123
- PARTIAL: 16
- NOT IMPLEMENTED: 0
- LIVE VERIFICATION REQUIRED: 9
- NOT APPLICABLE: 2
- BLOCKED: 0

### Continuation checkpoint (source through `f8c0976`)

The totals below are the prior `f9822bc` ledger, not a new final audit. This continuation adds documented DeepSeek, Cohere, Gemini and Anthropic catalog discovery, bounded pagination where applicable, conservative modality handling, and model-level Gemini/Cohere JSON-mode routing. It also scopes concurrent request deduplication to the credential and request-limit stores and adds PR-history checks for common credential formats and signing-keystore extensions. On `f8c0976`, [CI run 53151582138](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53151582138) passed Flutter analyze with nonfatal informational issues, 1,214 Flutter tests, and split APK builds; local Python/source-hygiene checks passed 32/32. Later workflow changes require their own CI. These changes do not establish live-provider compatibility, a guaranteed monetary spending cap, complete bilingual localization, exhaustive module acceptance, full private-data detection, or Android-device behavior. The 16 previously listed PARTIAL items must not be considered closed merely because parts of their scope improved.

## Functional-group evidence and remaining gaps

### G01 · Gateway, providers, protocols, detection, discovery (AI-001–024)

Files: `app/lib/services/universal_ai_gateway.dart`, `app/lib/screens/universal_ai_settings_screen.dart`, `AI_PROVIDER_COMPATIBILITY_MATRIX.md`. Eighteen documented profiles; adapters for Chat Completions, Responses, Anthropic Messages, Gemini, Cohere and custom Chat. Custom REST request templates plus JSON-Pointer response text/model-list/capability mapping are bounded and credential-filtered. Local-only key hints never probe a host; model-list routes are enabled only when documented, and manual model IDs remain available. Mocked tests cover request/auth/discovery and custom mappings. Remaining: verified capability/catalog coverage for more providers and live provider/auth success. PiRouter, Arka AI and Spro AI remain unverified; no presets guessed.

### G02 · Catalog, key slots, migration (AI-025–033)

Files: `universal_ai_catalog.dart`, `universal_ai_legacy_migration.dart`, `universal_ai_gateway.dart`, `universal_ai_usage.dart`, `universal_ai_settings_screen.dart`. Encrypted endpoint-bound key slots, multi-provider/model catalog, duplicate checks, enable/order/remove, credential-free custom-provider import/export, and explicit legacy copy are present. Provider cooldown and rejected-credential slot state persist without storing secrets; per-slot request/validation/latency/token and whitelisted provider-reported request/token quota counters persist. Settings display those advisory counters and can remove one key slot with all linked model entries; deletion failure attempts to restore the still-bound key. Legacy settings are copied, not retired. Monetary cost/pricing remains unavailable where current price or billing units cannot be established.

### G03 · Multi-model execution (AI-034–045)

Files: universal_ai_gateway.dart, universal_ai_pairvi.dart, pairvi_ai_screen.dart. Single, sequential fallback, parallel, combined, per-model selection/Select All, 1–all selection, bounded configurable concurrency, partial results, cancellation/progress and same/different provider execution are on the Pairvi path. Parallel mode now offers a separate opt-in reserve pool: only selected primary models run initially; an approved reserve is contacted only after a primary failure or invalid response. Exact provider/model/key-slot destinations are validated before execution. Generic scheduler and Pairvi widget tests cover replacement dispatch, separate consent, non-parallel rejection and target overlap. Remaining limitations include exhaustive workflow coverage and live/device checks; reserve replacement does not establish model truth.

### G04 · Validation and consensus (AI-046–056)

Files: `universal_ai_consensus.dart`, `pairvi_ai.dart`, `pairvi_ai_fusion.dart`, `pairvi_ai_screen.dart`. Structured outputs reuse source-evidence and field validation; decoded fields receive bounded evidence-strength scores only after a source quote and field validator pass. Parallel mode ranks validated plans by summed field evidence; combined mode keeps corroborating values with the strongest evidence and surfaces conflicts without majority voting. Tests cover supported/rejected evidence; scores are not calibrated truth probabilities. Missing facts stay empty; exhaustive FIR/CNR/date/person checks across every form are not claimed.

### G05 · Capability routing (AI-057–063)

Files: universal_ai_gateway.dart, universal_ai_catalog.dart, universal_ai_settings_screen.dart, pairvi_ai_screen.dart. Capability metadata is nullable and only trusted when typed; OpenRouter modality metadata and Gemini generation support are recorded. Tests reject model-name inference. Remaining: broad model-level capability coverage and general image/PDF routing. AI-062 embeddings/search/reranking and AI-063 speech have no current app consumer and are not applicable.

### G06 · Reliability (AI-064–075)

Files: `universal_ai_gateway.dart`, `universal_ai_pairvi.dart`, `universal_ai_usage.dart`. HTTP timeouts, redirect rejection, Retry-After parsing, 429 cooldown, bounded exponential backoff with jitter for explicit 429 only, 5xx breaker, per-slot 401 isolation, persistent provider/key status, network failure isolation, offline parser fallback and in-flight duplicate suppression are exercised by mocked tests. Retries stay on the same approved endpoint/key and each network attempt consumes the request cap. Timeouts, socket errors and 5xx are not replayed because the provider may already have processed the POST; provider quota is not discoverable universally.

### G07 · Cost and usage (AI-076–084)

Files: `universal_ai_usage.dart`, `universal_ai_settings_screen.dart`, `pairvi_ai_screen.dart`. Per-provider/model/credential-slot request, success/failure, evidence-decoder validation rate, latency, reported token/quota, and aggregate explicit-review acceptance are stored/displayed; review stores no case text or values. A local daily request cap is enforced for every network attempt; unknown-cost models are excluded unless the user explicitly permits them; concurrent identical batches are deduplicated. There is no monetary spend cap because reliable, current provider/model prices and comparable billing units are unavailable. A free checkbox remains user assertion, not verified pricing.

### G08 · Settings UI (AI-085–092)

Files: `universal_ai_settings_screen.dart`, `pairvi_ai_screen.dart`. Simple key/provider/model setup, local key hinting, delayed discovery for uniquely recognized providers with verified catalogs, manual IDs, explicit API connection test, model enable/order/removal, mode, count and concurrency controls exist; custom builder supports endpoint/protocol/auth, request templates, response/model-list JSON paths and capability mapping. Persisted health, provider quota and usage/review history are displayed. Remaining: monetary spend dashboard and complete bilingual localization.

### G09 · Court module integration (AI-093–106)

Files: pairvi_ai_screen.dart, universal_ai_pairvi.dart, unified_ocr.dart, OCR evidence/decoder and Dak form services. Case add/edit/text entry and Pairvi AI use the shared consent-gated path; OCR-derived text can be sent after existing policy/endpoint consent, while original image/PDF bytes remain local; Dak proposals return through the existing category mapper/reconciliation and decoder. App-flow tests cover representative case, OCR, Dak and witness prompts. Remaining: exhaustive category-specific acceptance, all witness/accused edge paths, direct CNR/eCourts gateway validation and native attachment/model-vision routing.

### G10 · Self-Learning (AI-107–113)

Files: `case_parser_learning.dart`, `case_text_entry.dart`, `case_form_screen.dart`, Dak learning services, `pairvi_ai_screen.dart`, `universal_ai_usage.dart` and existing learning tests. Self-Learning remains always on and no disable control or database field was added. User-reviewed corrections still feed the existing safe local learning flow after a successful record save. Provider/model/key histories persist decoder validation and explicit review-selection acceptance counters without source text or values; these do not train the parser or measure downstream correction accuracy. Existing backup, normalization, validation and dedup protections remain covered.

### G11 · Security/privacy (AI-114–124)

Files: universal_ai_gateway.dart, universal_ai_catalog.dart, secure_settings.dart, pairvi_ai_screen.dart. Credentials are encrypted and bound to provider/origin/protocol/path; exports omit keys; endpoints validate HTTPS (or explicit literal loopback); redirects are disabled; request/response size limits and target consent reduce exposure. Security/migration tests pass. Remaining: Android secure-storage/device verification and exhaustive privacy behavior across legacy adapters; no live secret scan can prove runtime handling.

### G12 · Performance/lifecycle (AI-125–132)

Files: universal_ai_gateway.dart, universal_ai_pairvi.dart, unified_ocr.dart, pairvi_ai_screen.dart. Responses and local OCR/PDF page selection are bounded, network concurrency is bounded independently of selection, requests can be canceled, duplicate batches are suppressed, and slow/failing targets are isolated. Remaining: large/native attachment and Android background/lifecycle behavior need broader device acceptance; OCR stays local before optional text review.

### G13 · Regression and CI (AI-133–150)

Files: `app/test/universal_ai_gateway_test.dart`, `app/test/universal_ai_catalog_test.dart`, `app/test/universal_ai_app_flow_test.dart`, `app/test/universal_ai_pairvi_test.dart` and existing parser/CP regression tests. Latest source CI run [53128726910](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53128726910) on `f9822bc` passed Flutter analyze, 1,206 Flutter tests, and split APK builds: armeabi-v7a 51.66 MB, arm64-v8a 60.26 MB, x86_64 63.66 MB. APK size audit passed the 100 MB per-ABI budget. Python/source-hygiene checks passed; release validation and native device acceptance were skipped. No live provider or Android-device tests were run. Local Flutter remains unavailable in Termux.

### Continuation verification (ccb0b7a)

- Added explicit, destination-bound parallel reserve replacement; reserve requests are sent only after opt-in and primary failure/invalid output. The batch service checks the exact provider endpoint and key slot before transport.
- CI run [53119931345](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53119931345) passed Flutter analyze, all 1,201 Flutter tests and split APK builds. arm64-v8a APK: 60.26 MB; workflow size audit passed for remaining ABIs.
- Python/source-hygiene checks: 31/31 PASS; `git diff --check`: PASS. Flutter/APK evidence is CI-only because Flutter is not executable in local Termux.
- Only AI-044 changed status in this continuation. Other 68 PARTIAL items remain open as described above. Release validation, native acceptance, live provider and Android device checks were not run.

## AI-001–AI-150 task ledger

Each task references its functional group above; that group records source paths, test evidence and exact remaining gap.

| Task | Status | Evidence group |
|---|---|---|
| AI-001 | IMPLEMENTED | G01 |
| AI-002 | IMPLEMENTED | G01 |
| AI-003 | IMPLEMENTED | G01 |
| AI-004 | IMPLEMENTED | G01 |
| AI-005 | IMPLEMENTED | G01 |
| AI-006 | LIVE VERIFICATION REQUIRED | G01 |
| AI-007 | LIVE VERIFICATION REQUIRED | G01 |
| AI-008 | LIVE VERIFICATION REQUIRED | G01 |
| AI-009 | LIVE VERIFICATION REQUIRED | G01 |
| AI-010 | LIVE VERIFICATION REQUIRED | G01 |
| AI-011 | LIVE VERIFICATION REQUIRED | G01 |
| AI-012 | IMPLEMENTED | G01 |
| AI-013 | PARTIAL | G01 |
| AI-014 | PARTIAL | G01 |
| AI-015 | PARTIAL | G01 |
| AI-016 | IMPLEMENTED | G01 |
| AI-017 | PARTIAL | G01 |
| AI-018 | IMPLEMENTED | G01 |
| AI-019 | LIVE VERIFICATION REQUIRED | G01 |
| AI-020 | PARTIAL | G01 |
| AI-021 | IMPLEMENTED | G01 |
| AI-022 | PARTIAL | G01 |
| AI-023 | IMPLEMENTED | G01 |
| AI-024 | IMPLEMENTED | G01 |
| AI-025 | PARTIAL | G02 |
| AI-026 | IMPLEMENTED | G02 |
| AI-027 | IMPLEMENTED | G02 |
| AI-028 | IMPLEMENTED | G02 |
| AI-029 | IMPLEMENTED | G02 |
| AI-030 | IMPLEMENTED | G02 |
| AI-031 | IMPLEMENTED | G02 |
| AI-032 | IMPLEMENTED | G02 |
| AI-033 | PARTIAL | G02 |
| AI-034 | IMPLEMENTED | G03 |
| AI-035 | IMPLEMENTED | G03 |
| AI-036 | IMPLEMENTED | G03 |
| AI-037 | IMPLEMENTED | G03 |
| AI-038 | IMPLEMENTED | G03 |
| AI-039 | IMPLEMENTED | G03 |
| AI-040 | IMPLEMENTED | G03 |
| AI-041 | IMPLEMENTED | G03 |
| AI-042 | IMPLEMENTED | G03 |
| AI-043 | IMPLEMENTED | G03 |
| AI-044 | IMPLEMENTED | G03 |
| AI-045 | IMPLEMENTED | G03 |
| AI-046 | IMPLEMENTED | G04 |
| AI-047 | IMPLEMENTED | G04 |
| AI-048 | IMPLEMENTED | G04 |
| AI-049 | IMPLEMENTED | G04 |
| AI-050 | IMPLEMENTED | G04 |
| AI-051 | IMPLEMENTED | G04 |
| AI-052 | IMPLEMENTED | G04 |
| AI-053 | IMPLEMENTED | G04 |
| AI-054 | IMPLEMENTED | G04 |
| AI-055 | IMPLEMENTED | G04 |
| AI-056 | IMPLEMENTED | G04 |
| AI-057 | IMPLEMENTED | G05 |
| AI-058 | IMPLEMENTED | G05 |
| AI-059 | IMPLEMENTED | G05 |
| AI-060 | IMPLEMENTED | G05 |
| AI-061 | PARTIAL | G05 |
| AI-062 | NOT APPLICABLE | G05 |
| AI-063 | NOT APPLICABLE | G05 |
| AI-064 | IMPLEMENTED | G06 |
| AI-065 | IMPLEMENTED | G06 |
| AI-066 | IMPLEMENTED | G06 |
| AI-067 | IMPLEMENTED | G06 |
| AI-068 | IMPLEMENTED | G06 |
| AI-069 | IMPLEMENTED | G06 |
| AI-070 | IMPLEMENTED | G06 |
| AI-071 | IMPLEMENTED | G06 |
| AI-072 | IMPLEMENTED | G06 |
| AI-073 | IMPLEMENTED | G06 |
| AI-074 | IMPLEMENTED | G06 |
| AI-075 | IMPLEMENTED | G06 |
| AI-076 | IMPLEMENTED | G07 |
| AI-077 | IMPLEMENTED | G07 |
| AI-078 | IMPLEMENTED | G07 |
| AI-079 | IMPLEMENTED | G07 |
| AI-080 | IMPLEMENTED | G07 |
| AI-081 | IMPLEMENTED | G07 |
| AI-082 | PARTIAL | G07 |
| AI-083 | PARTIAL | G07 |
| AI-084 | IMPLEMENTED | G07 |
| AI-085 | IMPLEMENTED | G08 |
| AI-086 | IMPLEMENTED | G08 |
| AI-087 | IMPLEMENTED | G08 |
| AI-088 | IMPLEMENTED | G08 |
| AI-089 | IMPLEMENTED | G08 |
| AI-090 | IMPLEMENTED | G08 |
| AI-091 | PARTIAL | G08 |
| AI-092 | IMPLEMENTED | G08 |
| AI-093 | IMPLEMENTED | G09 |
| AI-094 | IMPLEMENTED | G09 |
| AI-095 | IMPLEMENTED | G09 |
| AI-096 | IMPLEMENTED | G09 |
| AI-097 | IMPLEMENTED | G09 |
| AI-098 | IMPLEMENTED | G09 |
| AI-099 | IMPLEMENTED | G09 |
| AI-100 | IMPLEMENTED | G09 |
| AI-101 | IMPLEMENTED | G09 |
| AI-102 | IMPLEMENTED | G09 |
| AI-103 | IMPLEMENTED | G09 |
| AI-104 | IMPLEMENTED | G09 |
| AI-105 | IMPLEMENTED | G09 |
| AI-106 | PARTIAL | G09 |
| AI-107 | IMPLEMENTED | G10 |
| AI-108 | IMPLEMENTED | G10 |
| AI-109 | IMPLEMENTED | G10 |
| AI-110 | IMPLEMENTED | G10 |
| AI-111 | IMPLEMENTED | G10 |
| AI-112 | IMPLEMENTED | G10 |
| AI-113 | IMPLEMENTED | G10 |
| AI-114 | LIVE VERIFICATION REQUIRED | G11 |
| AI-115 | IMPLEMENTED | G11 |
| AI-116 | IMPLEMENTED | G11 |
| AI-117 | IMPLEMENTED | G11 |
| AI-118 | IMPLEMENTED | G11 |
| AI-119 | IMPLEMENTED | G11 |
| AI-120 | IMPLEMENTED | G11 |
| AI-121 | IMPLEMENTED | G11 |
| AI-122 | IMPLEMENTED | G11 |
| AI-123 | IMPLEMENTED | G11 |
| AI-124 | PARTIAL | G11 |
| AI-125 | IMPLEMENTED | G12 |
| AI-126 | PARTIAL | G12 |
| AI-127 | IMPLEMENTED | G12 |
| AI-128 | LIVE VERIFICATION REQUIRED | G12 |
| AI-129 | IMPLEMENTED | G12 |
| AI-130 | IMPLEMENTED | G12 |
| AI-131 | IMPLEMENTED | G12 |
| AI-132 | IMPLEMENTED | G12 |
| AI-133 | IMPLEMENTED | G13 |
| AI-134 | IMPLEMENTED | G13 |
| AI-135 | IMPLEMENTED | G13 |
| AI-136 | IMPLEMENTED | G13 |
| AI-137 | IMPLEMENTED | G13 |
| AI-138 | IMPLEMENTED | G13 |
| AI-139 | IMPLEMENTED | G13 |
| AI-140 | IMPLEMENTED | G13 |
| AI-141 | IMPLEMENTED | G13 |
| AI-142 | IMPLEMENTED | G13 |
| AI-143 | IMPLEMENTED | G13 |
| AI-144 | IMPLEMENTED | G13 |
| AI-145 | PARTIAL | G13 |
| AI-146 | IMPLEMENTED | G13 |
| AI-147 | IMPLEMENTED | G13 |
| AI-148 | IMPLEMENTED | G13 |
| AI-149 | IMPLEMENTED | G13 |
| AI-150 | IMPLEMENTED | G13 |

## Provider and protocol support

Documented fixed profiles (18): OpenAI (Chat Completions protocol); Google Gemini; Anthropic Messages; OpenRouter; Groq; DeepSeek; Cloudflare Workers AI; Cohere; Vaaya AI; Sybil AI; xAI (Responses protocol); Mistral AI; Cerebras; Together AI; Fireworks AI; Hugging Face Inference Providers; SambaNova; NVIDIA NIM. The gateway also has an OpenAI Responses adapter; the OpenAI preset is currently configured for Chat Completions.

Custom compatible and local/self-hosted OpenAI-compatible endpoints are supported through explicit endpoint/protocol/auth/model configuration. Alibaba Qwen and Gonka require operator-supplied region/workspace or broker endpoint. PiRouter, Arka AI and Spro AI remain unverified. Model discovery is available only on verified list endpoints; otherwise use a manual model ID. No unknown key is probed.

## Execution and integration verification

- Mocked tests cover single/fallback/parallel/combined scheduling, selection, concurrency limits, partial failures, cancellation and evidence-aware combination. These tests ran in PR CI; they are not live provider tests.
- Real app path: PairviAiScreen invokes UniversalAiPairviBatch after explicit target consent and uses the existing decoder/reconciliation. Case add/edit/text-to-fill share that route; OCR-derived text can use it after the existing consent policy. Original attachments remain local and Dak category mapping is preserved.
- Self-Learning remains always ON. No database columns or schema version changes were made by the gateway work; the existing schema remains version 21. No App Lock or Screenshot Protection was added.
- The new settings API connection test uses one minimal prompt only after explicit user tap and does not send case/document content. Mocked regression asserts the chosen model and no fixture court text.

## Fresh task audit and remaining gaps

The 16 PARTIAL tasks are AI-013, AI-014, AI-015, AI-017, AI-020, AI-022, AI-025, AI-033, AI-061, AI-082, AI-083, AI-091, AI-106, AI-124, AI-126 and AI-145. Remaining limits: verified profiles/auth and model capability coverage do not cover every requested provider; key hints are intentionally limited to known patterns; some providers require manual model IDs; the provider catalog is resource-bounded; legacy settings require explicit copy and old adapters remain for compatibility; strict native structured-output capability is not declared by every model; no reliable shared model price exists for a monetary cap or automatic paid priority; complete bilingual localization is absent; the hosted workflow does not scan all secret history; large/native PDF behavior needs device-scale acceptance; and module integration tests are representative rather than exhaustive. These are still PARTIAL, not claimed closed.

LIVE VERIFICATION REQUIRED: AI-006–AI-011 and AI-019 need real provider credentials/network checks; AI-114 needs Android secure-storage verification; AI-128 needs Android lifecycle/background verification. NOT APPLICABLE with current app consumers: AI-062 embeddings/search/reranking and AI-063 STT/TTS.

The rest of the AI-001–AI-150 ledger is IMPLEMENTED by the functional-group source and regression evidence above. Group narratives list source paths and associated tests. Mocked provider runs and skipped native acceptance are not recorded as live/device passes.

Source CI run [53128726910](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53128726910) succeeded at source SHA `f9822bc04356bb054e0108d8f100b4ebe97a05bd`; split APKs passed size audit. The universal release APK and signed release validation were skipped by workflow conditions. Earlier run `53127650446` exposed `HttpHeaders.map` and a synchronous catalog callback type error, fixed in `cad3877`; `53128107973` had one new widget test using the wrong proposal key, fixed in `f9822bc`. No source changes followed `f9822bc`.

Latest pushed source commit: `f9822bc04356bb054e0108d8f100b4ebe97a05bd`. No credentials or court records were used. Database columns/schema remain unchanged (schema version 21); Self-Learning remains ON; no App Lock or Screenshot Protection was added; PR #99 is open and not merged.
