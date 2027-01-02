# Production source audit coverage

Baseline: PR #99 commit c9590b48fe69a66e48090119cb4770dfd8334984, plus the fixes in this checkpoint.

All 203 tracked Dart source files were read by the static scan (UTF-8, local import/export/part target existence, NULs, TODO/FIXME/UnimplementedError markers, and risk-pattern inventory). No missing local reference, NUL or listed incomplete marker was detected. This is a lightweight lexical scan, not a Dart compiler or a complete semantic review. External package imports are not resolved by this scan. A risk flag means a review area, not a confirmed defect.

## Confirmed fixes in this checkpoint

- Portable backup: unique per-attempt encrypted and decrypted scratch paths; cleanup also covers failed input copy; drain ciphertext chunks before reading the next. Concurrent inspection regression added.
- OCR evidence: ignore blank single-page readings and out-of-range/overflowed marker numbers. Regression added.
- Gateway: conflicting duplicate quota response headers no longer turn successful generation into a failure; ignore ambiguous numeric metadata. Loopback and parser regressions added.
- Startup: delete interrupted app-owned OCR scratch directories before register loading; no unrelated cache paths removed. Regression added.

## Validation and remaining work

- The 32 Python/source-hygiene checks passed. Dart/Flutter tests, native/device and live providers were not run in this workspace. CI was not tracked.
- Prior fixes in PR #99 are retained and database columns unchanged. This report does not assert that all files have received line-by-line semantic review or that all defects are closed.
- Detailed checks in this pass covered backup staging/restore, OCR workflow and evidence, startup/recovery, parser identity routines, recognition settings, gateway transport and quota headers, and witness/CSV models. The remaining source needs deeper review of control flow, error paths, lifecycle, persistence and cross-module integration.

## File-by-file static coverage

| File | Lines | Review areas detected |
|---|---:|---|
| app/lib/database/case_report_queries.dart | 92 | async, SQL |
| app/lib/database/dak_intake_repository.dart | 736 | file IO, async, SQL, decode |
| app/lib/database/dak_repository.dart | 674 | file IO, async, SQL, decode |
| app/lib/database/database_helper.dart | 3335 | file IO, async, SQL, decode |
| app/lib/database/gd_repository.dart | 612 | file IO, async, SQL |
| app/lib/database/related_record_schema.dart | 65 | async, SQL |
| app/lib/main.dart | 976 | async, UI |
| app/lib/models/case_audit_timeline_item.dart | 229 | decode |
| app/lib/models/case_checklist_item.dart | 51 | — |
| app/lib/models/case_draft.dart | 41 | decode |
| app/lib/models/case_model.dart | 326 | — |
| app/lib/models/case_register_tools.dart | 64 | — |
| app/lib/models/dak_intake.dart | 132 | decode |
| app/lib/models/dak_record.dart | 729 | decode |
| app/lib/models/gd_report.dart | 425 | decode |
| app/lib/models/ocr_source_audit.dart | 137 | — |
| app/lib/models/officer_report_columns.dart | 209 | async, decode |
| app/lib/models/pairvi_task.dart | 60 | — |
| app/lib/models/pending_summons_row.dart | 64 | — |
| app/lib/models/person_details.dart | 47 | — |
| app/lib/models/witness_edit_plan.dart | 20 | — |
| app/lib/models/witness_event.dart | 151 | decode |
| app/lib/models/witness_overview.dart | 130 | decode |
| app/lib/screens/backup_screen.dart | 935 | file IO, async, decode, UI |
| app/lib/screens/bulk_case_delete_screen.dart | 90 | UI |
| app/lib/screens/calendar_screen.dart | 462 | async, decode, UI |
| app/lib/screens/case_date_tile.dart | 30 | — |
| app/lib/screens/case_detail_screen.dart | 1666 | async, UI |
| app/lib/screens/case_form_drafts.dart | 56 | — |
| app/lib/screens/case_form_mapping.dart | 26 | — |
| app/lib/screens/case_form_screen.dart | 3106 | file IO, async, decode, UI |
| app/lib/screens/case_hearing_editor_dialog.dart | 227 | async, decode, UI |
| app/lib/screens/case_import_mapping_screen.dart | 161 | async, UI |
| app/lib/screens/case_import_review_screen.dart | 364 | async, UI |
| app/lib/screens/case_text_entry_dialog.dart | 153 | async, UI |
| app/lib/screens/case_witness_editor_dialog.dart | 223 | async, UI |
| app/lib/screens/chatgpt_conversation_screen.dart | 154 | async, UI |
| app/lib/screens/chatgpt_plan_settings_screen.dart | 311 | async, UI |
| app/lib/screens/cloud_ocr_settings_screen.dart | 137 | async, UI |
| app/lib/screens/cnr_lookup_screen.dart | 154 | network, async, decode, UI |
| app/lib/screens/dak_case_picker.dart | 109 | async, UI |
| app/lib/screens/dak_detail_screen.dart | 518 | async, UI |
| app/lib/screens/dak_document_card.dart | 60 | — |
| app/lib/screens/dak_export_screen.dart | 378 | async, UI |
| app/lib/screens/dak_form_mapping.dart | 26 | — |
| app/lib/screens/dak_form_screen.dart | 2463 | file IO, async, UI |
| app/lib/screens/dak_intake_screen.dart | 1217 | file IO, async, UI |
| app/lib/screens/dak_learning_screen.dart | 163 | async, UI |
| app/lib/screens/dak_person_editor.dart | 157 | — |
| app/lib/screens/dak_screen.dart | 847 | file IO, async, decode, UI |
| app/lib/screens/dak_smart_preview.dart | 134 | async, UI |
| app/lib/screens/dak_source_selection.dart | 165 | async, UI |
| app/lib/screens/dak_widgets.dart | 218 | async, decode, UI |
| app/lib/screens/gd_editor_screen.dart | 943 | async, UI |
| app/lib/screens/gd_screen.dart | 264 | async, UI |
| app/lib/screens/gd_sentence_template_editor.dart | 99 | async, UI |
| app/lib/screens/gd_source_picker.dart | 369 | async, UI |
| app/lib/screens/gd_ui.dart | 92 | — |
| app/lib/screens/home_screen.dart | 755 | async, decode, UI |
| app/lib/screens/local_ocr_setup.dart | 92 | async, UI |
| app/lib/screens/ocr_photo_review.dart | 280 | async, UI |
| app/lib/screens/ocr_session_access.dart | 60 | async, UI |
| app/lib/screens/officer_report_column_picker.dart | 71 | UI |
| app/lib/screens/officer_report_screen.dart | 400 | file IO, async, UI |
| app/lib/screens/pairvi_ai_fallback_settings.dart | 404 | async, UI |
| app/lib/screens/pairvi_ai_form.dart | 187 | async, UI |
| app/lib/screens/pairvi_ai_policy_editor.dart | 142 | async, UI |
| app/lib/screens/pairvi_ai_screen.dart | 2672 | file IO, async, UI |
| app/lib/screens/pairvi_ai_settings_screen.dart | 574 | async, UI |
| app/lib/screens/pairvi_task_editor_dialog.dart | 286 | async, UI |
| app/lib/screens/pending_summons_screen.dart | 389 | async, decode, UI |
| app/lib/screens/register_recovery_screen.dart | 63 | file IO, async, UI |
| app/lib/screens/register_screen.dart | 1931 | file IO, async, decode, UI |
| app/lib/screens/stats_screen.dart | 223 | async, UI |
| app/lib/screens/unified_ocr_settings.dart | 82 | async, UI |
| app/lib/screens/universal_ai_settings_screen.dart | 718 | file IO, async, SQL, UI |
| app/lib/screens/witness_history_screen.dart | 908 | async, decode, UI |
| app/lib/screens/witness_overview_screen.dart | 357 | file IO, async, UI |
| app/lib/screens/witness_summons_draft_screen.dart | 91 | async, UI |
| app/lib/services/app_access_guard.dart | 65 | async, UI |
| app/lib/services/app_update_service.dart | 316 | network, file IO, async, decode |
| app/lib/services/attachment_vault_service.dart | 76 | async |
| app/lib/services/audit_trail_service.dart | 249 | async, SQL |
| app/lib/services/backup_restore_file_service.dart | 108 | file IO, async |
| app/lib/services/case_import_document.dart | 237 | decode |
| app/lib/services/case_import_draft.dart | 57 | — |
| app/lib/services/case_import_merge.dart | 474 | — |
| app/lib/services/case_import_people.dart | 191 | — |
| app/lib/services/case_parser_learning.dart | 466 | async, decode |
| app/lib/services/case_spreadsheet_headers.dart | 50 | — |
| app/lib/services/case_spreadsheet_import.dart | 720 | decode |
| app/lib/services/case_spreadsheet_source.dart | 112 | — |
| app/lib/services/case_text_entry.dart | 1118 | async |
| app/lib/services/case_text_learning_labels.dart | 24 | — |
| app/lib/services/case_text_scalar_fields.dart | 30 | — |
| app/lib/services/chatgpt_plan_service.dart | 762 | network, file IO, async, decode |
| app/lib/services/cloud_vision_ocr.dart | 260 | network, file IO, async, decode |
| app/lib/services/cnr_case_import.dart | 638 | — |
| app/lib/services/cnr_dom_extract.dart | 202 | — |
| app/lib/services/dak_export_service.dart | 388 | async, decode |
| app/lib/services/dak_intake_service.dart | 981 | — |
| app/lib/services/dak_reminder_service.dart | 34 | async |
| app/lib/services/dak_witness_contact.dart | 62 | — |
| app/lib/services/document_vault_storage.dart | 508 | file IO, async |
| app/lib/services/gd_export.dart | 105 | async |
| app/lib/services/local_ocr.dart | 128 | async |
| app/lib/services/ocr_ai_evidence.dart | 374 | file IO, async |
| app/lib/services/ocr_workflow_error.dart | 19 | — |
| app/lib/services/officer_table_export.dart | 37 | — |
| app/lib/services/pairvi_ai.dart | 1024 | network, async, decode |
| app/lib/services/pairvi_ai_context.dart | 261 | — |
| app/lib/services/pairvi_ai_decoder.dart | 261 | decode |
| app/lib/services/pairvi_ai_dispatch.dart | 26 | — |
| app/lib/services/pairvi_ai_errors.dart | 33 | — |
| app/lib/services/pairvi_ai_fallback.dart | 628 | network, file IO, async, decode |
| app/lib/services/pairvi_ai_form_policy.dart | 138 | — |
| app/lib/services/pairvi_ai_fusion.dart | 407 | async, decode |
| app/lib/services/pairvi_ai_local_commands.dart | 205 | — |
| app/lib/services/pairvi_ai_registry.dart | 266 | — |
| app/lib/services/pairvi_ai_scan_upload.dart | 205 | async |
| app/lib/services/pairvi_ai_settings.dart | 249 | file IO, async |
| app/lib/services/pairvi_ai_transport.dart | 81 | network, async |
| app/lib/services/register_profile.dart | 47 | file IO, async |
| app/lib/services/register_recovery_service.dart | 53 | async, SQL |
| app/lib/services/reminder_lifecycle_service.dart | 41 | async |
| app/lib/services/reminder_reconciler.dart | 28 | async |
| app/lib/services/unified_ocr.dart | 181 | async |
| app/lib/services/universal_ai_catalog.dart | 275 | async, decode |
| app/lib/services/universal_ai_consensus.dart | 99 | — |
| app/lib/services/universal_ai_gateway.dart | 1540 | network, file IO, async, SQL, decode |
| app/lib/services/universal_ai_legacy_migration.dart | 116 | async |
| app/lib/services/universal_ai_pairvi.dart | 333 | async, SQL |
| app/lib/services/universal_ai_usage.dart | 193 | async, decode |
| app/lib/services/update_transfer.dart | 57 | async |
| app/lib/services/witness_contact.dart | 31 | network |
| app/lib/services/witness_reminder_service.dart | 23 | async |
| app/lib/services/witness_summons_draft.dart | 83 | async |
| app/lib/ui/app_action_tile.dart | 139 | — |
| app/lib/ui/app_actions.dart | 257 | — |
| app/lib/ui/app_choices.dart | 610 | async, UI |
| app/lib/ui/app_fields.dart | 170 | — |
| app/lib/ui/app_theme.dart | 401 | async, UI |
| app/lib/ui/confirm_delete.dart | 14 | async, UI |
| app/lib/ui/register_table.dart | 294 | async, decode, UI |
| app/lib/utils/attachment_storage.dart | 44 | file IO, async |
| app/lib/utils/backup_manifest.dart | 300 | async, decode |
| app/lib/utils/backup_stream_crypto.dart | 62 | async |
| app/lib/utils/bounded_csv.dart | 62 | — |
| app/lib/utils/case_extraction_identity.dart | 24 | — |
| app/lib/utils/case_identity.dart | 49 | — |
| app/lib/utils/constants.dart | 77 | — |
| app/lib/utils/dak_auto_learning.dart | 208 | async |
| app/lib/utils/dak_category_engine.dart | 204 | — |
| app/lib/utils/dak_court_match.dart | 29 | — |
| app/lib/utils/dak_fact_engine.dart | 540 | — |
| app/lib/utils/dak_field_policy.dart | 68 | — |
| app/lib/utils/dak_identity.dart | 318 | — |
| app/lib/utils/dak_identity_engine.dart | 444 | — |
| app/lib/utils/dak_learning.dart | 402 | async, decode |
| app/lib/utils/dak_mapping_engine.dart | 52 | — |
| app/lib/utils/dak_ocr_parser.dart | 478 | decode |
| app/lib/utils/dak_ocr_result.dart | 84 | — |
| app/lib/utils/dak_page_selection.dart | 35 | — |
| app/lib/utils/dak_paste_text.dart | 900 | — |
| app/lib/utils/dak_person_edit.dart | 102 | — |
| app/lib/utils/dak_person_identity.dart | 222 | — |
| app/lib/utils/dak_quick_edit.dart | 32 | — |
| app/lib/utils/dak_search.dart | 58 | — |
| app/lib/utils/diagnostics_service.dart | 221 | async |
| app/lib/utils/flexible_paste_text.dart | 374 | — |
| app/lib/utils/full_backup.dart | 1173 | file IO, async, SQL, decode |
| app/lib/utils/gd_sentence_templates.dart | 172 | async, decode |
| app/lib/utils/gd_text_builder.dart | 217 | — |
| app/lib/utils/google_api_key.dart | 22 | — |
| app/lib/utils/health_check_service.dart | 313 | async, SQL |
| app/lib/utils/legal_alias_parser.dart | 169 | — |
| app/lib/utils/ncrb_ocr_parser.dart | 717 | decode |
| app/lib/utils/notification_helper.dart | 264 | async |
| app/lib/utils/ocr_document_crop.dart | 146 | — |
| app/lib/utils/ocr_helper.dart | 372 | file IO, async |
| app/lib/utils/ocr_image_tools.dart | 228 | async |
| app/lib/utils/ocr_page_layout.dart | 447 | — |
| app/lib/utils/officer_report_pdf.dart | 169 | async |
| app/lib/utils/parser_conflicts.dart | 21 | — |
| app/lib/utils/parser_date_engine.dart | 44 | decode |
| app/lib/utils/parser_learning_queue.dart | 19 | async |
| app/lib/utils/parser_number_engine.dart | 30 | decode |
| app/lib/utils/parser_person_match.dart | 32 | — |
| app/lib/utils/paste_learning_label.dart | 34 | — |
| app/lib/utils/pdf_ocr_document.dart | 166 | file IO, async |
| app/lib/utils/pdf_typography.dart | 179 | async |
| app/lib/utils/pending_summons_pdf.dart | 50 | async |
| app/lib/utils/portable_backup_service.dart | 813 | file IO, async, decode |
| app/lib/utils/portable_preferences.dart | 120 | async, decode |
| app/lib/utils/printed_ocr_page_engine.dart | 453 | decode |
| app/lib/utils/printed_ocr_parser.dart | 680 | decode |
| app/lib/utils/register_csv_codec.dart | 37 | — |
| app/lib/utils/scan_compression.dart | 130 | — |
| app/lib/utils/secure_settings.dart | 88 | file IO, async |
| app/lib/utils/smart_parser_core.dart | 117 | — |
| app/lib/utils/tink_file_channel.dart | 16 | async |
| app/lib/utils/universal_parser_labels.dart | 130 | — |
| app/lib/widgets/app_update_card.dart | 245 | async, UI |
