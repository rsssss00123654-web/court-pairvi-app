# Test evidence

- Baseline `88d64d0056848d2dd0c075c803eeb0180254eef0`: local Python/source hygiene suite **32/32 PASS**; `git diff --check` passed in preceding session. New Dart regression and APK await GitHub Actions run [53160158800](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53160158800), in progress at loop initialization.
- Previous source `f4a93e8`: reported CI passed analyzer, 1,216 Flutter tests, and three split APK builds. This is historical, not evidence for current HEAD.
- No live provider or physical Android tests performed.
- Added a concurrent reservation regression: 20 simultaneous attempts against a limit of 10 must yield 10 reservations. Flutter test **NOT RUN** locally; no claim of a completed monetary-control implementation.

- This continuation: `python3 .github/scripts/run_audit_checks.py` **32/32 PASS** and `git diff --check` passed before checkpoint edits. Reviewed the screen selection, batch validation and gateway attempt callback: the batch now rejects unknown-cost primary and replacement targets before execution even when `allowUnknownCost` is true. Added a fake-transport Dart regression for both cases; **NOT RUN** (neither `flutter` nor `dart` is on PATH). These source checks do not execute Dart.
- Monetary reservations, reconciliation and verified price provenance remain unimplemented. `freeConfirmed` is user asserted, not provider billing verification. The direct bridge and legacy Gemini generation do not enforce a monetary budget; provider-side charges cannot be ruled out. No live provider calls or physical-device tests were performed.
