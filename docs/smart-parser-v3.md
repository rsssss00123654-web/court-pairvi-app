# Unified Smart Offline Parser V3

## Implementation
- PAR-01–04: shared pure normalization, date, number, exact header and bounded fuzzy-label primitives; source-specific adapters for OCR, Dak, CNR, spreadsheet import and legal-person metadata. Raw values and source text are preserved.
- PAR-05–07: weighted title/subject/role evidence ranks category suggestions; independent conflicting categories require review. Existing storage IDs are unchanged. New Other letter subtypes, minimal OCR allowlists and subtype-dependent fields are supported.
- PAR-08–11: explicit person relationships, numbered opponent/address pairs, date validation and role checks; positioned Dak tables require exact typed headers, an identity/date anchor, clear geometry and separate rows. Ambiguous geometry and handwritten text stay available for user review. No guessing missing cells.
- PAR-12–13: original-page continuity hints and explicit page grouping. No joining distinct documents or multi-row tables automatically.
- PAR-14: evidence points and category-specific expected review fields, not calibrated OCR accuracy probabilities.
- PAR-15: bounded, explicit user-confirmed generic heading, field-label and equivalent court aliases stored on-device using existing protected settings. Existing settings remain readable. Rules can be removed/reset/backed up in the learning screen. No automatic training on private documents or mapping private names.
- PAR-16–19: existing-case suggestions remain advisory. Reconcile AI proposals with local OCR only inside the same selected file and original page. Preserve original text, page identity, unavailable pages, conflicts and partial fields. Conflicts do not auto-fill during merge. Duplicate checks distinguish letter subtypes.
- PAR-20: synthetic and anonymized-format regression fixtures in smart_parser_v3_test.dart and smart_parser_v3_completion_test.dart plus updated legacy tests. The original confidential court PDFs are not committed.

## Compatibility and verification
No SQL migration, new permission, external model, or mandatory internet dependency. The existing candidate JSON gains optional conflict and split metadata; old JSON decodes with empty/default metadata. Existing storage category IDs and saved data remain intact. Review mode is still required before saving. Exact learned headings are intentionally restricted to generic legal vocabulary; the engine does not train a handwriting model.
Run from app/:
```sh
flutter pub get
flutter analyze
flutter test test/smart_parser_v3_test.dart test/smart_parser_v3_completion_test.dart
flutter test
```
Actual APK size, mobile inference, handwriting accuracy, and regression results must be verified on CI/device; source inspection alone is not a successful build. Test offline airplane mode, multiple PDF pages, mixed court letters, RGB photographs, rotated/poor-quality scans, rule save/restore and old database upgrades.
