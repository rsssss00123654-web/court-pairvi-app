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
| ocr_source_audit.dart | Draft hash, page/line validation, saved/accepted evidence and correction projection; inspected case form source-document lookup. Original selected PDF page mapping needs further tracing through OCR/parser before closure. | In review |

**Coverage:** 15/203 domain source files reviewed in this ledger, 1 in review, remaining 187 not yet logged as deep reviewed. A reviewed model is not a claim that every calling module or device behavior has passed.

### Source regressions

- Fullwidth FIR slash and normalized Hindi digits cannot bypass year consistency when separate year is supplied (`case_register_tools_test.dart`).
- Impossible historic dates are not silently normalized in audit timeline (`case_transfer_reopen_test.dart`).
- Invalid hearing date remains raw in pending summons table/PDF cells (`pending_summons_row_test.dart`).

No schema changes, Self-Learning changes, new dependencies or unrelated features. CI intentionally not queried. Flutter/Dart, device and live checks remain separate.
- Batch 1 local verification: 32/32 Python/source-hygiene checks passed; git diff --check passed. New Dart regressions added but not executed (Flutter SDK absent).
