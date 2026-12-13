# डाक: पहचान, सुरक्षित ड्राफ्ट और चुने हुए कॉलम का Export

## User flow

1. **नई डाक → डाक से अपने आप कॉलम भरें**: paste one or more letters in separate paragraphs, or select PDF/photo. Labelled text can be parsed on the phone; the AI button uses the configured providers, modes and fallback.
2. **डाक पहचान और ड्राफ्ट**: every letter has a separate preview, category, fields, original text and source pages. Unsupported categories become **अन्य डाक**. Missing information stays empty.
3. Review the values and tick **मूल से जानकारी जाँच ली**. Correct a category or field through **कॉलम / श्रेणी सुधारें**. Source pages can be reassigned. Select multiple pages and use **चुने पृष्ठ एक डाक में जोड़ें** only when they belong to the same letter; conflicting values must be resolved first.
4. Save one letter or selected letters. Each result is recorded separately. Failed letters remain editable/retryable; successful letters keep their saved record ID. Returning from a form or reopening the app retains the other proposals.
5. Reopen work from **डाक → डाक ड्राफ्ट**. Retry an unfinished letter with **इस डाक की पहचान फिर करें**. Removing a completed draft group keeps the saved register records, their original text and independent document copies.
6. **डाक → PDF / CSV / Excel Export** opens record selection, column selection and preview. All three formats use the same selection. Last-used column keys are remembered; record selections and case data are not stored in settings.

When reopening AI recognition for a group with retained documents, **इस बार कौन से दस्तावेज़ पढ़ें?** lets the operator choose the files for this attempt. Old sources remain available to their drafts even when they are not selected. An empty selection opens the composer for typed text or new documents. Selecting files opens the composer for review; it does not send the request automatically. Retrying one draft still uses only that draft's source pages.

## Data and save design

- Additive database schema **21** adds `dak_intake_batches`, `dak_intake_sources`, `dak_intake_drafts` and `dak_records.source_text`. Existing case and Dak rows remain unchanged.
- Draft text and JSON use the existing SQLCipher database. Uploaded sources use the existing encrypted vault and durable write journal. Exact selected source bytes are retained before a cloud request.
- Source references use stable source row IDs plus original page numbers. Identical filenames and PDF subsets do not identify a source by filename alone.
- Saving a reviewed draft creates the register entry, its attachments, audit event and saved-draft marker in one database transaction. The marker and expected draft revision prevent a second insert after an interrupted or stale save.
- A saved record owns separate encrypted document copies. PDF copies include only its selected pages. Deleting a draft group or another record does not delete those copies.
- Category-inapplicable facts remain available in the original text and draft context. `source_text` preserves up to 200,000 original characters independently of the editable 20,000-character GD सूचना field.
- Full encrypted backup includes the new tables and source attachments. Restore validates source content, page mappings and same-group ownership before writing. Older backups without the new tables remain supported. Legacy overwrite backups cannot erase live intake groups.
- A reminder or list-refresh failure after a committed save does not turn it into a failed save or create a duplicate.

## Recognition and limits

- Typed intake accepts up to 30,000 characters and 100 candidate letters per operation. It handles inline Hindi labels, optional colons, comma-separated sections, parties, witness/father/address and Indian date formats. It does not invent absent fields or change the legal role of a named person.
- Existing AI upload limits still apply: six attachments, 20 selected pages and 7 MB combined prepared upload. Source PDFs up to 20 MB can be opened for page selection. Large work can be divided into additional groups.
- Unknown or unreadable document pages stay as Other drafts and can be retried or completed manually. Multi-page grouping is an explicit operator decision; equal case numbers alone never merge separate letters.
- The existing offline OCR form also proposes **अन्य डाक** for an unknown page, including a page with no extractable fields. Conflicting known categories still require an explicit choice. Applying the reviewed category does not save the record automatically.
- Cloud model/network errors leave persisted input and source documents available for another attempt. A real provider is not required for the offline text parser tests.

## Export

- The chooser fetches the complete filtered list in pages and refuses an export over 5,000 records with a filter request, rather than silently truncating it.
- PDF uses Hindi shaping, wrapping, landscape for wider selections, and full-width paragraphs for long or numerous fields.
- CSV includes a UTF-8 BOM and formula-safe cell output. XLSX is an actual Excel workbook, with literal text cells preserving case numbers and leading zeros.
- XLSX enforces Excel cell limits (32,767 characters / 253 line feeds). If a selected value exceeds them, the app asks the user to choose CSV/PDF or fewer fields; it does not truncate the value. An unselected long field does not block export.
- The export preview and generated file contain only chosen records and columns. Original attachments are retained with the record; PDF/CSV/XLSX are tabular data reports, not an attachment ZIP.

## Verification and device acceptance

Automated coverage includes supplied-format text parsing, unknown categories, source page mapping, grouping conflicts, selective CSV/XLSX/PDF output, UI selection/error retention, draft form autosave/review races, partial saves/retry, backup integrity, schema migration and transactional save-marker rollback. The SQLite checks exercise the shipped SQL; they do not substitute for Android SQLCipher/vault plugin testing.

Local verification on **2026-12-13**:

- Full Flutter suite: **652 tests passed**, including the legacy OCR fallback and accumulated-source retry regressions.
- Flutter analyzer: **0 errors, 0 warnings**; 85 informational notices remain under the existing `--no-fatal-infos` setting.
- Seven focused repository Python checks passed: Dak migration, GD migration, intake migration (five tests), portable backup contracts, backup picker, case archive/purge and crash recovery.
- `git diff --check` passed. No GitHub CI workflow or APK build was started for this feature-branch update.
- Tests used the installed local toolchain and native PDF libraries. Flutter environment discovery/analytics and version checks were disabled for this local run; no SDK or dependency code was patched.

Before release on a phone, test:

1. Two typed letters (surrender and witness summons): verify all names/roles/dates, save one, leave/reopen, then save the second.
2. A PDF with several letters and a two-page letter: verify original page numbers, group those two pages and inspect each saved record's attachment.
3. Cancel or interrupt an AI request; reopen drafts and retry. No API credentials are included in source-code tests.
4. Cause a save failure, retry, and confirm that already-saved letters are not inserted again.
5. Export two chosen letters and three chosen fields in all three formats, including Hindi text. Reopen the chooser and check remembered columns.
6. Upgrade a schema-20 install with real existing records, then create and restore a full encrypted backup containing both saved Dak and unfinished drafts.
7. Reopen a group after several document/subset retries. Choose a bounded set of documents, cancel once, and confirm that all original drafts and source files remain available. Repeat with the old offline OCR form using an unknown heading and an unreadable page.

Implementation is maintained on the existing feature branch. Branch push does not dispatch CI or merge into `main`; a release APK and real phone/provider acceptance are separate steps.
