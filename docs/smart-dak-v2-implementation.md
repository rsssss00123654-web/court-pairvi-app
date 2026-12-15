# Smart DAK 2.0 — implementation and verification

Branch: `feat/smart-dak-v2`.

## Implemented code

- Legacy database category IDs remain unchanged. Musanna is a display/filter grouping, and actual letter types are preserved in the existing subject key.
- 173(4) applications do not expose case number, crime number or offence sections in manual forms, offline parsing, AI mapping or normal projections. Previously stored values remain in the serialized record for compatibility.
- Mobile release applications, decision notices and progress reports use subject-specific active field lists. A single new logical JSON key, `document_details`, retains explicitly labelled item details, order/decision dates, outcomes and progress text. No new SQL table or column is introduced.
- Shared offline parser supports labelled multiline text, explicit inline colons, and selected numeric/court labels without commas. Conflicting facts remain for review.
- Name/address editing keeps legal roles distinct. Historical role suggestions require the same confirmed case and letter type; address suggestions also require a matching named owner. Bulk case fill is limited to blank permitted scalar/parties fields after operator confirmation; never changes dates, witness roles or the main case.
- Existing learning engine retains confirmed generic labels and known equivalent court spellings. Added whitelisted role-heading aliases; no global automatic learning of private names.
- Existing OCR and multi-provider AI routes remain available. Independent typed text is checked against conflicting AI results; local evidence can supplement missing allowed fields. No provider/API changes.
- Reusable GD sentence templates are stored on-device in the existing protected settings store. Explicit generation and source selection honor them when appropriate; already reviewed information and saved snapshots remain authoritative. Template settings are not included in portable database backup by this change.
- Existing draft storage, attachments, reviewed queue, duplicate advisory checks and selective exports remain in place. Duplicate comparisons now also consider document subtype/detail conflicts.

## Verification

Focused automated test sources are included in the branch. Run from `app/` with the repository-supported Flutter SDK:

```sh
flutter pub get
flutter analyze
flutter test test/dak_smart_v2_test.dart test/dak_musanna_details_test.dart test/dak_identity_test.dart test/dak_learning_test.dart test/dak_person_edit_test.dart test/gd_sentence_templates_test.dart
flutter test
```

Then test real phone entry, OCR and a mixed batch of actual letters, edits and reopening, GD/PDF/CSV/XLSX, and restoring a backup. Check that 173(4) never shows the removed inputs and that a decision date does not become a hearing date.

### Pre-PR audit fixes

- Preserve hidden legacy field values during form edits and reviewed merges.
- Retain original accepted OCR source text and refuse oversized source imports rather than silently dropping text.
- Apply confirmed subject before subtype-specific fields, reject mixed-subject merges and ambiguous OCR output.
- Allow distinct order-date/result columns in explicit single-row document-detail tables.
- Use independent typed source, not provider-generated evidence alone, for local AI cross-checks.
- Align AI scalar normalization with the offline parser; reject ambiguous multi-person address suggestions.
- Keep serialized field and template size limits consistent with restore; fall back to built-in GD wording for invalid custom output.
- Add focused regression fixtures for old JSON, subject recognition, merged letters, table details and preserved hidden fields.

Static source inspection and Git branch verification are not a successful build. No Flutter/Dart SDK or direct Git network access was available in the editing environment; Flutter tests, CI and Android acceptance remain unverified. This branch is not merged into main.
