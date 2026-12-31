# Universal AI Gateway V2 — Progress Checkpoint

Updated: 2026-12-31 UTC  
Branch: `feat/comprehensive-audit-fixes-v1`  
PR: [#99](https://github.com/rsssss00123654-web/court-pairvi-app/pull/99)  
Baseline: `3815619d978b3746ea0d289aac2bd6625c00b7a8`

## Current state

Batch 1 has a first-pass protocol core and mocked regression tests. This is a checkpoint, not a completed Universal AI Gateway delivery. The new gateway is not yet wired into the existing Pairvi AI, OCR, dak, case, and Smart Parser call paths. Do not represent this implementation as production-complete.

Changed in this checkpoint:

- `app/lib/services/universal_ai_gateway.dart`: data-driven provider definitions, HTTPS endpoint validation, auth-header construction, normalized request/response adapter for OpenAI Chat, Responses, Anthropic Messages, Gemini Generate Content, Cohere Chat and custom OpenAI-compatible Chat; bounded response handling and non-followed redirects.
- `app/test/universal_ai_gateway_test.dart`: mocked tests for registry, envelope mapping, normalized response parsing, endpoint validation, secret/header input boundaries and HTTP status behavior. Flutter test execution is pending because Flutter/Dart are not installed in this Termux workspace.
- `AI_PROVIDER_COMPATIBILITY_MATRIX.md`: official-document review for requested brands, shipped-profile distinction, and providers left unverified rather than guessed.

Checks this checkpoint:

- `python3 .github/scripts/run_audit_checks.py`: **31/31 PASS**.
- `git diff --check`: PASS.
- Flutter analyze/tests/APK build: **NOT RUN locally**; must be verified by PR CI.
- Live provider/API/device checks: **NOT RUN**; no credentials supplied and no paid calls made.
- Database columns: unchanged. Self-Learning: existing always-on behavior untouched. App Lock/Screenshot Protection: not added.

## Batch checkpoints

| Batch | Scope | Status | Commit |
|---|---|---|---|
| 1 | Universal gateway and protocol adapters | In progress; initial core and mocked tests prepared | Pending local checkpoint commit |
| 2 | Provider registry, detection and discovery | Not started | — |
| 3 | Multiple keys and dynamic multi-model execution | Not started | — |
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

- No API-key prefix detection or safe automatic provider selection.
- No dynamic/multiple-key secure catalog, key-level health/quota, model discovery/manual catalog, import/export or key migration.
- Registry currently has eight fixed documented profiles; most requested providers are matrix-only so far.
- No native model capability discovery or task-specific model routing.
- The app still uses its existing fixed Gemini + fallback provider/policy system; new gateway does not yet drive those flows.
- Parallel execution is provider-enum-bound; no dynamic 1..N model picker, bounded task scheduler or field consensus on new gateway outputs.
- Retry-After, backoff/jitter, cooldown, circuit breaker, metering, duplicate request cache and spending estimates are incomplete.
- Custom protocol mapping is limited to Chat Completions; arbitrary REST request/response mapping is absent.
- Local/self-hosted plain HTTP/loopback endpoints are intentionally not enabled in this initial HTTPS-only profile.
- No CI result for the new Dart files yet and no real API/device checks.
