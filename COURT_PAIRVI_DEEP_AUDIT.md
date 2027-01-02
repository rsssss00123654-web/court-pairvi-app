# Deep source and integration audit — PR #99

Baseline: 3e12fcdbdca5c443fad94b495f11532a8c7d68fd. The separate static coverage report includes all 203 Dart files; this ledger is deliberately stricter. A file is counted here only after reading its implementation, examining its data/control flow and checking relevant call sites. This does not prove runtime behavior or exhaustive absence of defects.

## Batch 1 — domain models

| File (under app/lib/models/) | Logic and integration review | Status |
|---|---|---|
| case_checklist_item.dart | Defaults, identity, completion flags, database row projection and checklist order; consumers in DatabaseHelper. | Reviewed |
| case_draft.dart | JSON payload, editable draft identity and timestamp, database save/load and register resume boundaries. | Reviewed |
| person_details.dart | Person component normalization, role fields and serialization; used by OCR audit and person inputs. | Reviewed |
| case_model.dart | Complete row mapping, legacy defaults, case identity, status, dates and copy semantics; database persistence and reports. | Reviewed |
| case_register_tools.dart | Partial identity, hearing eligibility, required fields and bulk delete snapshot; case form and database boundary. Unicode separator bypass corrected. | Reviewed/fixed |
| case_audit_timeline_item.dart | Event allowlist, bounded display, OCR and court transfer provenance; case detail consumer. Reject impossible transfer/reopen dates before formatting. | Reviewed/fixed |
| witness_edit_plan.dart | Separates existing witness IDs from replacement/creation data for edit persistence. | Reviewed |
| pairvi_task.dart | Task row model, completion and draft semantics; editor and backup reminder readers. | Reviewed |
| pending_summons_row.dart | Per-witness status, failed service, historical fallback, IST query date, PDF/table columns. Invalid dates no longer formatted as valid. | Reviewed/fixed |
| witness_event.dart | Event validation, ordering, hearing linkage, summons transitions and completion; pending summons consumer. | Reviewed |
| witness_overview.dart | Witness status/report projection, reminder offset and date logic; reminder service consumer. | Reviewed |
| dak_intake.dart | Draft/candidate serialization and review work detection; backup validator and intake repository interface. | Reviewed |
| officer_report_columns.dart | Selection, stable order, labels, persistence and field projection; PDF/CSV/picker integrations. | Reviewed |
| dak_record.dart | Category storage/active field distinctions, role mapping, warrant and release classification, validation, legacy fields, serialization; backup and GD source interface. | Reviewed |
| gd_report.dart | Source snapshot identity, revision, report lifecycle and conflict acknowledgement invariants; backup manifest consumer. | Reviewed |
| ocr_source_audit.dart | Draft hash, page/line validation, saved/accepted evidence and correction projection; inspected case form source-document lookup. Original selected PDF page mapping now preserved through OCR/parser and draft restoration. | Reviewed/fixed |

**Batch 1 coverage:** 16 domain source files after the OCR provenance follow-up. A reviewed model is not a claim that every calling module or device behavior has passed.

### Source regressions

- Fullwidth FIR slash and normalized Hindi digits cannot bypass year consistency when separate year is supplied (`case_register_tools_test.dart`).
- Impossible historic dates are not silently normalized in audit timeline (`case_transfer_reopen_test.dart`).
- Invalid hearing date remains raw in pending summons table/PDF cells (`pending_summons_row_test.dart`).

No schema changes, Self-Learning changes, new dependencies or unrelated features. CI intentionally not queried. Flutter/Dart, device and live checks remain separate.
- Batch 1 local verification: 32/32 Python/source-hygiene checks passed; git diff --check passed. New Dart regressions added but not executed (Flutter SDK absent).

## Batch 2 — OCR provenance and database reporting boundary

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| utils/printed_ocr_parser.dart | Page/line mapping, alternate OCR inputs, scalar conflicts, explicit FIR/charge-sheet matching, source selection, witness continuation. Physical gaps now reset continuation state; out-of-range marker integers ignored. | Reviewed/fixed |
| utils/pdf_ocr_document.dart | PDF size/header/password guards, physical selection, embedded versus raster fallback, resource cleanup, common document digest; passes selected page numbers into parser before recognition merging. | Reviewed/fixed |
| database/related_record_schema.dart | Fresh/recovery shared schemas and defaults for history, witnesses, accused and attachments; part of DatabaseHelper, no DDL changes. | Reviewed |
| database/case_report_queries.dart | Aggregate and detail predicates, unknown values, allowlisted grouping, archived/deleted exclusion. Verified caller executes dashboard and grouped statistics within a transaction. | Reviewed |

Case form OCR review, preview, manual page labels and saved provenance now use original source page numbers. OCR draft decoding permits positive physical PDF pages beyond 20 (the selection count remains bounded). Both PDF OCR integration paths pass original page numbers during parsing, not after. Focused tests cover selected original page mapping, nonconsecutive witness source rejection, and high physical page draft restoration. Case form and OCR helper have only targeted integration review so far; not counted as fully reviewed.

**Cumulative deep review: 20/203; remaining 183.** This records substantive source review, not Flutter/device acceptance.
- Batch 2: 32/32 Python/source-hygiene checks passed; git diff --check passed; newly added Flutter tests NOT RUN (SDK absent).

## Batch 3 — Dak/GD persistence and core Dak utilities

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| database/dak_repository.dart | Transactional serial allocation, attachment journal ownership, case link validation, quick edit/version checks, grouped results/pagination and reconciliation, GD unlink and deletion. Full saves now require matching version; version advances despite clock rollback. Grouped pages and reconciliation use consistent snapshots; reconciliation scans drafts in bounded batches. | Reviewed/fixed |
| database/dak_intake_repository.dart | Source retention, hashing and selective PDF reconstruction, candidate replacement, review/merge, staged-copy commit, atomic saved marker, explicit child deletion. Consistent batch reads, retained page order, stale review rejection, monotonic versions, duplicate merge IDs rejected. | Reviewed/fixed |
| database/gd_repository.dart | Report/item schema, transactionally consistent reads, duplicate acknowledgement, immutable entered/voided snapshots, changed-source notification, stale version/revision, draft deletion and audit. Cross-checked Dak unlink and source identity validation. | Reviewed |
| utils/dak_quick_edit.dart | Only notes/canonical information edit allowed; old value/version guarded by repository; validation retains identity. | Reviewed |
| utils/dak_search.dart | Separate search normalization, conservative Roman Hindi variant, bound SQL search and exact-first ranking in repository. | Reviewed |
| utils/dak_identity.dart | Advisory matching, role-by-role conflicts, linked fill, previous role suggestions, unique case candidate. Shared case number normalization and inconsistent stored FIR year rejection added. | Reviewed/fixed |
| utils/dak_court_match.dart | Transliteration equivalence and deterministic suggestion ranking; form and import call sites checked. | Reviewed |
| utils/dak_field_policy.dart | Category field value checks, strict hearing-date round-trip, number/section validation and procedural text exclusion; parser call sites checked. | Reviewed |
| utils/dak_page_selection.dart | Explicit page/range grammar, duplicate/out-of-bound and 20-page count limits; form and AI source picker consumers. | Reviewed |
| utils/dak_mapping_engine.dart | Subject/type evidence, BW amount reconciliation, conflicting headings and field allowlist propagation in parser. | Reviewed |
| utils/dak_ocr_result.dart | Evidence points are heuristic; category-specific review keys, conflict/missing flags. High Court review now includes missing receiving court without inventing its value. | Reviewed/fixed |
| utils/dak_person_edit.dart | Explicit role edits, legacy component ownership and safe clearing, labelled multiline parsing; Dak editor consumer. | Reviewed |
| utils/dak_person_identity.dart | Compatible legacy component projection, numbered person alignment, conservative name-only export, phone validation and field/role integrations. | Reviewed |
| utils/dak_category_engine.dart | Explicit category headings, bounded fuzzy generic headings, learned aliases and conflict-aware ranking; Dak parser caller. | Reviewed |

Follow-up on already-counted models/dak_intake.dart: filtered invalid candidate dates should not be mistaken for a manually edited draft. Regression covers this false-positive retry block. New Dart tests also cover rollback/equal-clock version advancement, duplicate merge IDs, unsorted physical-page provenance, shared FIR normalization and High Court receiving court review.

**Cumulative deep review: 34/203; remaining 169.** Source review is not runtime acceptance. Native SQLCipher and provider/device behaviour not tested.
- Batch 3 local verification: 32/32 Python/source-hygiene checks passed after all fixes; git diff --check passed. Added Dart regressions not run (Flutter SDK absent). CI not queried.

## Batch 4 — Learning, OCR roles, GD text and Dak export

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| utils/dak_auto_learning.dart | Reviewed saved typed/OCR input inference, generic vocabulary, role/category conflict exclusion and serialized learning writes. | Reviewed |
| utils/dak_learning.dart | Scope/category aliases, precedence, bounded portable decoding and read/mutation serialization. Preserve serialization until native write settles. | Reviewed/fixed |
| utils/parser_learning_queue.dart | Bounded caller wait must not release write ownership prematurely; expired queued operations no longer execute. | Reviewed/fixed |
| utils/paste_learning_label.dart | Generic explicit label shape and formatting normalization; excludes raw source/value. | Reviewed |
| services/case_parser_learning.dart | Safe semantic targets, label validation, fallback supplements and form identity separation; real write serialization and best-effort learning preserved. | Reviewed/fixed |
| utils/gd_sentence_templates.dart | Scoped template validation, canonical saved text precedence, serialized saves; final punctuation respects output cap. | Reviewed/fixed |
| utils/gd_text_builder.dart | Explicit role wording, canonical information, real dates, field and item bounds; preserves valid long person fields and legacy other-category vehicle numbers. | Reviewed/fixed |
| utils/dak_ocr_parser.dart | Category, field policy, alternate evidence, physical source page mapping; rejects invalid marker integers and plaintiff-to-witness table projection. | Reviewed/fixed |
| utils/dak_fact_engine.dart | Explicit labels, ambiguous tables, historical dates, adjacent labels and letter segmentation. | Reviewed |
| utils/dak_identity_engine.dart | Explicit role evidence, numbered person/contact association and conflicting identity rejection; witness-only evidence no longer accepts plaintiff aliases. | Reviewed/fixed |
| services/dak_export_service.dart | Common PDF/CSV/XLSX projection, formula-safe CSV/text XLSX, selected columns and records; limits cumulative projected text before encoding. | Reviewed/fixed |
| services/dak_reminder_service.dart | Serialized latest database snapshot, open future reminders and startup/edit reconciliation callers. | Reviewed |
| services/dak_witness_contact.dart | Single witness identity, normalized phone and hearing date; draft-only message. | Reviewed |
| services/witness_contact.dart | Phone normalization, hearing validation and URI-encoded draft; no implicit send. | Reviewed |
| utils/universal_parser_labels.dart | Bounded explicit role/hearing aliases, historical date and dispatch exclusions. | Reviewed |

Targeted integration: Dak intake AI recipient evidence must identify a witness before populating witness name/phone, rather than relying on a plaintiff label. The intake service is not yet counted as fully reviewed. Added focused Dart regression coverage for delayed learning writes, simultaneous template saves, role separation, invalid physical page mappings, GD field length and export bounds.

**Cumulative deep review: 49/203; remaining 154.** 32/32 local Python/source-hygiene checks passed; git diff --check passed. Added Flutter regression tests NOT RUN (SDK absent); no CI tracking, native or live-provider testing.

## Batch 5 — Shared case identity, parser primitives and report utilities

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| utils/case_identity.dart | Duplicate matching in register database/import; valid CNR decisive, complete composite only otherwise. Reject unknown year or contradictory FIR-year composite. | Reviewed/fixed |
| utils/case_extraction_identity.dart | Provider fusion, local OCR recovery and user-selected case matching require no conflicting evidence. Normalize equivalent numeric docket and FIR presentation before comparing. | Reviewed/fixed |
| utils/parser_conflicts.dart | Grouping and unanimous evidence comparison; no arrival-order conflict winner. | Reviewed |
| utils/parser_date_engine.dart | Explicit date grammar, opt-in short-year interpretation, real calendar validation. | Reviewed |
| utils/parser_number_engine.dart | CNR shape and bounded numeric serial/year parsing; no inferred year. | Reviewed |
| utils/parser_person_match.dart | Exact role-local evidence comparison, ordinal validation and non-destructive fill. | Reviewed |
| utils/legal_alias_parser.dart | Explicit PNO, relationship/address boundaries, bounded input, district alias and person-local identity. | Reviewed |
| utils/flexible_paste_text.dart | Loss-preserving source/line structure, markup, quoted cells, vertical typed scalars and conservative table detection. | Reviewed |
| utils/smart_parser_core.dart | Digit normalization, bounded generic-label fuzzy matching, exact table registry and typed field checks. | Reviewed |
| utils/register_csv_codec.dart | Formula-risk prefix and explicit backup marker, legacy compatibility, exact apostrophe handling. | Reviewed |
| utils/bounded_csv.dart | Quoting state, CRLF normalization (existing contract), row/column/cell limits before allocations. | Reviewed |
| utils/pending_summons_pdf.dart | Single police-station/date projection, shaped PDF, long party/witness text now split into continuation rows without repeating serial numbers. | Reviewed/fixed |
| utils/pdf_typography.dart | Font acquisition, offset-aware byte access, disposal on failure, header repetition and validation of table dimensions. | Reviewed |
| utils/officer_report_pdf.dart | Column bands, grapheme-preserving continuation rows, per-record header, font lifecycle and selected fields only. | Reviewed |
| services/case_spreadsheet_source.dart | Shared decoder dispatch, formula cached results, Unicode CSV/BOM, bounded dimensions, import preview boundary. | Reviewed |
| services/officer_table_export.dart | Allowlisted record/column projection and formula-safe CSV/text-only XLSX. | Reviewed |

Previously counted models revisited: witness history decoding now produces a format error rather than an unchecked type cast for malformed persisted event fields; case pending-age calendar arithmetic uses UTC date-only subtraction, preserving day counts across device daylight-saving transitions. New targeted Dart regressions cover malformed event types, equivalent docket/FIR formatting, unknown/inconsistent FIR identity and long summons PDF rows. Valid CNR duplicate identification remains intact.

**Cumulative deep review: 65/203; remaining 138.** 32/32 local Python/source-hygiene checks passed; git diff --check passed. Added Dart regressions NOT RUN (SDK absent). Flutter/native/live tests not run; CI not queried.
