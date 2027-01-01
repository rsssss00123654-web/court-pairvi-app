# Autonomous engineering queue

Baseline: `88d64d0056848d2dd0c075c803eeb0180254eef0`. Handover ledger was last freshly audited at `f9822bc`; continuation through `f4a93e8` did not close its 16 partial items. Do not treat counts as a fresh audit.

## Actionable batches

1. **Monetary controls (AI-082, AI-083):** Batch execution now rejects unknown-cost primary and replacement entries even if `allowUnknownCost` is true; its new Flutter regression remains unrun. This guard does not establish that a user-confirmed free model is actually free, and direct bridge and legacy generation paths do not enforce a monetary budget. Continue with verified or explicitly user-supplied pricing with provenance; enforceable request/token/spend reservations, concurrency and durable recovery; reconciliation and safe handling of missing usage; unknown-price denial, allowed fallback and billing limitations. Protect existing request limit and consent.
2. **Hindi/English settings (AI-091):** establish actual language preference, localize settings and errors, test both locales.
3. **Legacy gateway migration (AI-025, AI-033, AI-124):** inventory direct generation routes; migrate without changing credentials, destination consent, offline behavior, or data handling; test compatibility and rollback.
4. **Provider and capability routing (AI-013, AI-014, AI-015, AI-017, AI-020, AI-022, AI-061):** consult authoritative documentation, add only verified capabilities, discovery and pagination, with safe text/attachment routing and tests.
5. **Court integration (AI-106, AI-145):** actual execution paths and integration coverage across Dak, case, witness, accused, OCR, CNR, parser and attachments.
6. **Quality and memory (AI-124, AI-126, AI-145):** privacy, credential-history coverage, large PDF/lifecycle, correction quality and remaining reliability.
7. **Final gate:** fresh AI-001–150 evidence audit, full local available tests, exact-HEAD GitHub Actions analyze/tests/APK, final PR verification and size evidence.

## External verification

- Real provider credentials, live entitlement/prices and endpoint behavior require explicitly authorized live verification; do not make paid calls.
- Physical Android device and secure-storage, lifecycle, OCR, signed upgrade and device-scale acceptance remain unverified.
- Flutter/Android SDK absent locally; use GitHub Actions for Flutter tests and APK.
