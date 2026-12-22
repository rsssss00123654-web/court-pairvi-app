# REV parser follow-up

Existing Smart Text entry points remain connected to DakIntakeService and CaseTextEntry. No database fields, app lock, or screenshot protection added.

- REV-01/02: explicit court dispatch date in text, OCR (including NCRB), AI and spreadsheet; retain unmapped preparation date as source text/remarks rather than filling dispatch.
- REV-03/04/05/06: central dispatch label and shared digit handling, stricter role/date and evidence checks. The existing per-source parser adapters remain separate intentionally; further vocabulary and conflict unification is incremental.
- REV-07/38/39/40: regression tests for OCR/text/export, date roles, warrant amounts, GD scope, concurrent learning.
- REV-08–14: NBW/BW filters including exports, precise type label, separate explicit BW amount and conflict handling, generic hyphenated NBW alias, per-letter-type GD template.
- REV-15–20: bounded larger rule storage, serialized automatic and manual Dak rule updates, reject competing paste mappings, fixed privacy-safe local learning failure codes. Dak custom labels learned from known subtypes are scoped to stable base letter types (BW amounts share the BW scope). Existing category-level rules remain available.
- REV-21–28: remove obsolete recent activity and old PDF helper with adjusted contracts; common attachment opening/name validation, native crypto call, backup preflight/snapshot checks, task scheduling validation. Case transfer/reopen validation now uses one shared guard.
- REV-29: retain separate fresh/recovery SQL definitions as their constraints differ; no schema edits.
- REV-30: shared MaterialApp configuration.
- REV-31–35: targeted extraction of shared functions, not wholesale restructuring of the database, large screens or AI/Parser classes.
- REV-36/37: direct feature push CI trigger and source hygiene check (duplicate windows are advisory, unresolved imports fail).
- Device checks deferred. Flutter CI remains authoritative for Dart analysis/tests and APK build.
