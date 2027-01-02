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

## Batch 6 — Backup integrity, encryption keys, recovery isolation and reminder lifecycle

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| utils/backup_manifest.dart | Authenticated table manifest, schema compatibility, attachment byte bounds, portable preference allowlist and unknown-table rejection; inspection feeds transactional restore. | Reviewed |
| utils/backup_stream_crypto.dart | Native Tink method bridge with explicit independent per-backup keyset and associated data; no secret persistence. | Reviewed |
| utils/portable_preferences.dart | Explicit portable-only allowlist and canonical learning normalization; restored rule/template preferences now use their existing write queues. | Reviewed/fixed |
| utils/secure_settings.dart | Profile-bound SQLCipher key lifecycle; refuses corrupted empty key and checks persistence before DB initialization. | Reviewed/fixed |
| utils/tink_file_channel.dart | Shared native encryption parameter mapping; vault and backup maintain separate associated data and key ownership. | Reviewed |
| utils/attachment_storage.dart | Lexical and resolved path containment; rejects symlink aliases that could delete another managed attachment. | Reviewed/fixed |
| services/backup_restore_file_service.dart | Bounded stream/path staging, provider-reported length and partial cleanup; random attempt filename avoids collision. | Reviewed/fixed |
| services/register_recovery_service.dart | Serialized prepare/publish, isolated candidate generation, password/manifest preflight, DB integrity and audit verification before pointer publication. | Reviewed |
| services/register_profile.dart | Zone-scoped DB/vault/key ownership, validated opaque pointer and delayed activation; previous pointer retained. | Reviewed |
| services/attachment_vault_service.dart | Per-profile vault delegation, preview/open/deletion and restored attachment byte staging. | Reviewed |
| services/reminder_lifecycle_service.dart | Startup/resume queue, paged desired task schedules, independent namespace failures; task edits now share the same queue. | Reviewed/fixed |
| services/reminder_reconciler.dart | Future-date filtering, stable schedule replacement, independent failure handling and selective stale cancellation. | Reviewed |
| services/witness_reminder_service.dart | Serialized current witness snapshot, explicit testimony-date rules and stable slot IDs. | Reviewed |
| services/document_vault_storage.dart | Opaque IDs, keyset validation/persistence, pending journal promotion, authenticated available-file verification and private path guard; candidate initialization no longer deletes active-generation plaintext previews. | Reviewed/fixed |
| utils/portable_backup_service.dart | Password-wrapped keyset, bounded container/header, authenticated payload, legacy adaptation, cleanup and retention; newly verified backup preserved even when device clock goes backwards. | Reviewed/fixed |
| utils/diagnostics_service.dart | Allowlisted privacy-safe local diagnostic events, bounded early buffer and sanitized technical metadata; no free-form case text or upload. | Reviewed |
| utils/health_check_service.dart | Read-only database, foreign-key/application link, vault/source-file and legacy attachment, backup age and storage probes; individual error isolation. | Reviewed |
| services/audit_trail_service.dart | Per-register HMAC chain, canonical event envelope, batched verification, restore key replacement restricted to empty chain; verifies key persistence and includes non-positive IDs when reading first DB page. | Reviewed/fixed |
| utils/notification_helper.dart | IST schedules, disjoint notification IDs, eligibility/permission handling and namespace reconciliation; task edit callers now use latest committed DB snapshot. | Reviewed |

Targeted integration changes (not counted as full screen reviews): backup screen no longer runs startup-only staged restore cleanup on screen entry, or reloads/re-schedules the previous register after publishing a new generation. Home task edit/complete/delete paths queue reconciliation rather than applying a stale direct schedule. Previously reviewed case/Dak learning and GD template modules now serialize optional backup restore with existing writes. No data columns or new dependencies added; Self-Learning remains on.

**Cumulative deep review: 84/203; remaining 119.** 32/32 Python/source-hygiene checks passed; git diff --check passed. Focused Dart regressions added for failed key persistence, empty stored keys, legacy attachment aliases, candidate preview preservation, newest-backup retention during clock rollback and concurrent learning restore; NOT RUN (Flutter SDK unavailable). CI not queried; native SQLCipher/Tink and notification acceptance remain separate.

## Batch 7 — Full backup, updater and shared UI contracts

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| utils/full_backup.dart | Transactional snapshot and restore preflight, related-record validation, audit authentication and attachment staging; enforce unique positive row IDs before writes, bounded streaming/flush and legacy crypto parameter lengths. | Reviewed/fixed |
| services/app_update_service.dart | Trusted manifest asset URL, bounded transfer, SHA-256 and installer permission; isolate partial attempts and rehash actual cached APK on every install retry. | Reviewed/fixed |
| services/update_transfer.dart | Deadline, idle timeout, cancellation and iterator cleanup; consume late errors from already-started futures and preserve original cancellation errors. | Reviewed/fixed |
| widgets/app_update_card.dart | Update check/download/install state and disposed-screen cancellation; prevent duplicate installer requests and stale release retries. | Reviewed/fixed |
| services/app_access_guard.dart | Optional operator attribution, bounded name and explicit selection; no app lock or screenshot protection. | Reviewed |
| ui/app_actions.dart | Stable action allowlist, aliases, labels, routes and explicit user selection; recovery description now reflects isolated-register restore. | Reviewed/fixed |
| ui/app_action_tile.dart | Scaled labels, responsive action sizing and disabled semantics. | Reviewed |
| ui/app_fields.dart | Stable field IDs, label and choice mapping; case/task editors use existing values and field policy. | Reviewed |
| ui/confirm_delete.dart | Explicit destructive confirmation and false on dismissal; calling screens retain transaction ownership. | Reviewed |
| ui/app_choices.dart | Typed option selection, responsive group/sheet layout, clear/cancel and disabled option behavior. | Reviewed |
| ui/register_table.dart | Validated display preferences, pinned column layout, pagination and row identity callbacks in both registers. | Reviewed |
| ui/app_theme.dart | Material themes, platform-aware idempotent text scaling and independent bounded preference reads, settings save feedback. | Reviewed |
| utils/constants.dart | Calendar validation, date conversion and shared stored option values; existing case/Dak screens and parser use stable values. | Reviewed |

Previously counted portable backup service: corrected legacy backup inspection to count the actual audit_events table. New regression tests cover duplicate/invalid row IDs, modified cached APK rejection, exact release asset path and cancellation with an already-started failing future. No new feature or dependency added.

**Cumulative deep review: 97/203; remaining 106.** 32/32 local Python/source-hygiene checks passed; git diff --check passed. Added Dart regressions NOT RUN (Flutter SDK absent). Native install and backup recovery remain device acceptance tasks. CI not queried.

## Batch 8 — AI catalog/dispatch, usage, legacy migration and form bridges

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| services/universal_ai_catalog.dart | Validates serialized model identities, capabilities, unique target slots and provider mappings; rejects noncustom request path at export as well as import. | Reviewed/fixed |
| services/universal_ai_consensus.dart | Reciprocal unique identity correspondence, conflicting scalar omission, whole-person agreement and separate unmatched proposals; no automatic write. | Reviewed |
| services/universal_ai_usage.dart | Historical usage shapes, serialized counters, explicit review totals and privacy; new quota snapshots no longer combine with stale limits; bound review storage waits. | Reviewed/fixed |
| services/universal_ai_legacy_migration.dart | Existing key/model mapping, endpoint binding, repeat import and priority; do not reuse an incompatible custom mapping; clean newly orphaned key slots only if absent from stored catalog. | Reviewed/fixed |
| services/universal_ai_pairvi.dart | Form-specific request assembly, document limits, destination consent, multi-model execution, user cancellation and local fallback; isolate deduplication by transport/cancellation/account and avoid unattached error completer. | Reviewed/fixed |
| services/pairvi_ai_dispatch.dart | Local navigation/blank-form bypass, OCR review length check and explicit cloud intent. | Reviewed |
| services/pairvi_ai_errors.dart | Typed network, quota, storage and validation errors consumed by gateway/form. | Reviewed |
| services/pairvi_ai_transport.dart | Legacy Gemini explicit resource IDs, bounded response IO, disabled redirects, cancellation and client disposal. | Reviewed |
| services/pairvi_ai_form_policy.dart | Existing case/witness/event identity, selected-field subset, Dak category allowlist and explicit event-status compatibility. | Reviewed |
| services/pairvi_ai_context.dart | Immutable local-only form identity and missing-field composer suggestions; no current-value cloud inclusion. | Reviewed |
| services/pairvi_ai_registry.dart | Stable actions and field IDs, form-specific allowlists, normalized date/identity/options and explicit source phrase checks. | Reviewed |
| screens/pairvi_ai_form.dart | Receiving form review, final before/after confirmation, single witness identity replacement and no implicit save. | Reviewed |
| services/case_text_scalar_fields.dart | Source-preserving scalar normalization and conflict tracking; caller omits disputed fields. | Reviewed |
| services/case_text_learning_labels.dart | Safe generic labels and explicit ambiguity removal; enforce size cap only after checking conflicts in already accepted labels. | Reviewed/fixed |
| services/case_import_people.dart | Person-local PNO/phone normalization, ordinal alignment, no inferred phone and role-scoped spreadsheet import; caller preserves original text and conflict notes. | Reviewed |
| services/case_import_draft.dart | Incomplete identity draft projection, existing form fields, original people and supplementary source remarks; DB persists draft rather than active case. | Reviewed |
| services/ocr_workflow_error.dart | Shared typed OCR/cancellation errors without exposing unknown exception paths or source text. | Reviewed |
| utils/google_api_key.dart | Opaque key normalization, boundary clipboard marks and printable HTTP-header safety; explicit provider request determines validity. | Reviewed |

Targeted gateway/settings review (not counted as full-file review): the connection test and active batch now share the same per-store key health status, contradicted quota header pairs are ignored, secure storage waits for advisory health are bounded, and interrupted removal cannot revive a historical v3 credential. Added regression coverage for shared health, inconsistent quota headers, partial quota updates, independent cancellation and failed legacy migration. No monetary controls, new provider integration, or new feature added.

**Cumulative deep review: 115/203; remaining 88.** 32/32 Python/source-hygiene checks passed; git diff --check passed. Added Dart regression tests NOT RUN (Flutter SDK absent). CI not queried; live-provider/native testing remains separate.

## Batch 9 — OCR source handling, document upload and focused register UI

| File (under app/lib/) | Logic and integration review | Status |
|---|---|---|
| services/local_ocr.dart | Native channel response limits, coordinate validation, recognition readiness, self-test and per-scan cancellation/page count. | Reviewed |
| services/unified_ocr.dart | Independent local/cloud readings, explicit authorization, partial success and smart completeness; offline mode now discards a late result after cancellation. | Reviewed/fixed |
| services/cloud_vision_ocr.dart | Fixed TLS endpoint, bounded response, explicit credential, no redirects, valid text fallback and cancellation between connection/body/response stages; malformed geometry no longer loses valid text. | Reviewed/fixed |
| utils/scan_compression.dart | Dimensions, PNG transport copy, pixel equality, optional high-quality JPEG and bounded output; original file never modified. | Reviewed |
| utils/ocr_document_crop.dart | Bounded thumbnail, conservative paper rectangle, margin checks and explicit user acceptance. | Reviewed |
| utils/ocr_image_tools.dart | Bounded decode, resource disposal, quality/deskew heuristic, selected crop and opaque PNG; respect sampled byte-buffer offset. | Reviewed/fixed |
| services/pairvi_ai_scan_upload.dart | Explicit selected PDF pages, raster-only subset, shared page/byte budget, cancellation and native document disposal; original retains ownership. | Reviewed |
| utils/ocr_page_layout.dart | Stable line geometry, explicit table schema, conservative ambiguous-row handling and duplicate-highlight exclusion. | Reviewed |
| screens/ocr_session_access.dart | Independent cloud consent, key lookup, optional embedded PDF text, local mode fallback and disposed-context guards. | Reviewed |
| screens/local_ocr_setup.dart | Native status and synthetic recognition self-test, separate readiness versus quality, no remote operation. | Reviewed |
| screens/cloud_ocr_settings_screen.dart | Encrypted key read/save/remove, safe UI feedback and guarded repeated actions. | Reviewed/fixed |
| screens/unified_ocr_settings.dart | Persisted mode, explicit legacy OCR-model choice and permission reminder; mode selection does not grant network consent. | Reviewed |
| screens/ocr_photo_review.dart | Manual selected crop, bounded range sliders, rotation, quality warnings and image disposal. | Reviewed |
| utils/ocr_helper.dart | File picker ownership, source hash, bounded multi-page raster/text handling and original page positions; filesystem cleanup failure no longer masks recognition. | Reviewed/fixed |
| services/ocr_ai_evidence.dart | Per-page readings, exact source quote mapping, conflicts and local proposal constraints; image attachments preserve original PDF page numbers and cleanup cannot mask recognized evidence. | Reviewed/fixed |
| screens/dak_source_selection.dart | Selected source text, category allowlist, normalized value, explicit assignment and no direct DB write; guard duplicate assign and show declined assignment feedback. | Reviewed/fixed |
| screens/case_date_tile.dart | Controlled date picker/clear controls and ISO display; caller owns saved date. | Reviewed |
| screens/bulk_case_delete_screen.dart | Eligible immutable case snapshot, maximum selection cap and explicit return; register owns confirmation and transaction. | Reviewed |
| screens/case_form_drafts.dart | Witness retained ID, draft controller ownership, combined person details and injected read access; case form owns disposal and persistence. | Reviewed |
| screens/case_form_mapping.dart | Existing remark preservation, explicit new lines and saved learning-field projection. | Reviewed |
| screens/dak_form_mapping.dart | Active/storage-only fields and separation of hearing date from administrative deadline; retains existing historical 173(4) data. | Reviewed |
| screens/dak_document_card.dart | Staged versus saved attachment state, explicit scan/open and rename/discard callbacks. | Reviewed |
| screens/dak_case_picker.dart | Advisory match ranking, async generation checks and explicit link-only confirmation; disable stale results while search pending or failed. | Reviewed/fixed |
| screens/gd_ui.dart | Production repository/export binding, expected revision arguments and IST entered-time formatting. | Reviewed |
| screens/register_recovery_screen.dart | Staged backup inspection, explicit isolated-restore consent, password snapshot, mounted checks and committed publication callback; reject duplicate restore request. | Reviewed/fixed |
| screens/officer_report_column_picker.dart | User-selected export columns, group display and copied selection; parent prevents empty export. | Reviewed |
| screens/witness_summons_draft_screen.dart | Editable draft-only text, explicit PDF preview and no issuance/database update; prevent duplicate preview starts. | Reviewed/fixed |
| services/witness_summons_draft.dart | Selected witness belongs to case, valid hearing date, missing-field hints, shaped PDF and draft-only labeling. | Reviewed |
| services/gd_export.dart | Exact frozen report body, bounded line/character export, shaped PDF, explicit print/share/clipboard and no report mutation. | Reviewed |

Focused regressions added for malformed Cloud Vision geometry, offline cancellation after recognition, and physical PDF page numbers on raster image attachments. No additional OCR mode, new provider, dependency, or database column added. Explicit Cloud Vision-only scans still use existing review flow rather than automatically invoking another AI provider.

**Cumulative deep review: 144/203; remaining 59.** 32/32 local Python/source-hygiene checks passed; git diff --check passed. Added Flutter regressions NOT RUN (SDK absent). CI not queried; Android OCR/native and live-provider acceptance remain separate.
