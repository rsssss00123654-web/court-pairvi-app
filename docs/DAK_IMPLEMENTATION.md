# डाक मॉड्यूल: implementation and validation

## Scope and refined order

This change adds an independent Hindi correspondence register to Court Pairvi
Register. The implementation shares the existing SQLCipher connection, document
vault, recovery journals, OCR/PDF utilities, AI execution policy, Hindi PDF
typography and password-protected backup container.

The ten planning stages are delivered together, with storage/recovery and backup
validation established before the new screens write records. A DAK record does
not require creating a case. Linking it to a case does not change case facts,
hearing history or the case's next date.

| Stage | Implemented behavior | Main integration |
| --- | --- | --- |
| DAK-01 | Separate bottom-navigation destination, dashboard, paged register, clear empty/error/retry states | `MainShell`, `DakScreen`, global feature search |
| DAK-02 | Schema 18 → 19, independent records/documents, annual serial allocation, stale-edit detection | `DatabaseHelper`, `DakRepository`, SQLCipher |
| DAK-03 | Ten category schemas, optional source fields, manual correction, status/date/case/reminder controls | `DakRecord`, `DakFormScreen` |
| DAK-04 | Camera/photos/PDF, rename/view/remove, encrypted originals, recovery of interrupted files, bounded PDF page selection | Existing attachment vault/journals, image picker, PDF reader, crop review |
| DAK-05 | Conservative category/field proposals, source evidence, original PDF page numbers, category ambiguity and field-conflict review | `DakOcrParser`, existing `PrintedOcrParser` and `OcrHelper` |
| DAK-06 | DAK receiving form in the existing single/fallback/combined and parallel AI workflow | Existing `PairviAiRegistry`, provider clients, consent, policy, fusion and form review |
| DAK-07 | Optional case link in both directions, active DAK dates in calendar, explicit reminders | Case detail, calendar, existing notification plugin |
| DAK-08 | Text/category/status/received-date/due-date/case filters, duplicate advisory, filtered Hindi PDF and Excel-readable CSV | Existing PDF shaping and share services |
| DAK-09 | Transactional audit, journal-aware document cleanup, backup/restore of all DAK data and serial watermarks | Existing HMAC audit and authenticated portable backup |
| DAK-10 | SQL migration/lifecycle, model/backup, parser/AI isolation, selected-page, notification, export and narrow-phone widget regression tests | Existing CI; device acceptance below remains separate |

## Data and lifecycle

- `dak_records` stores receipt date, category, status, validated category fields,
  due date, optional case ID, notes, optional UTC reminder and timestamps.
- `dak_attachments` owns encrypted documents independently of `case_attachments`.
  A vault file cannot be committed to both a case and a DAK record. Existing
  unassigned staging entries are consumed in the same transaction as the record,
  attachment and audit entry.
- `dak_sequences` allocates `DAK/YYYY/000001` numbers transactionally. Deleting
  the last record does not reset its year counter. Counters are included in
  backups, so restore cannot reuse previously allocated numbers.
- Restore also retains the ID watermarks of audited records using current rows,
  existing SQLite sequences and canonical IDs from the authenticated append-only
  audit history. A new record must not inherit a deleted record's audit view.
  Unrecorded historical IDs in legacy backups are not guessed.
- Statuses are प्राप्त, लंबित, कार्रवाई पूर्ण and निस्तारित. Completed/disposed
  records are excluded from pending reminders and active calendar items.
- Permanent case purge detaches its DAK references while retaining correspondence
  and its documents. Deleting DAK does not delete its linked case.
- Document and record deletion require a user confirmation. File deletion is
  queued transactionally and retried through the existing deletion journal.
- The existing connection does not globally enable `PRAGMA foreign_keys`.
  This change preserves that behavior. Repository checks, explicit lifecycle
  operations, and restore validation enforce DAK relationships. SQL tests cover
  both enabled foreign keys and the explicit production lifecycle with them off.

## Category rules

Categories have stable internal IDs, separate Hindi labels and their own allowed
field sets. In particular:

- **प्रार्थना पत्र आत्मसमर्पण / आत्मसमर्पण** has exactly अपराध संख्या, धारा,
  आवेदक का नाम, न्यायालय का नाम and तारीख पेशी. Crime number and sections may
  remain blank when absent; they are never invented to make a form valid.
- **सूचना आत्मसमर्पण / आत्मसमर्पण सूचना** remains a distinct category.
- **उच्च न्यायालय से संबंधित** has अपील नंबर, वादी बनाम, visible विपक्षी का नाम
  and तारीख पेशी. The form identifies CJM-18 as the receiving court; it does not
  insert that as an OCR-derived issuing-court value.
- **मध्यस्थता केन्द्र के नोटिस** visibly defaults the court field to ADR and
  provides recipient, father, address and date fields. A default is not treated
  as source evidence.
- Surety verification, witness summons, anticipatory bail, section 173(4)
  application, vehicle release and other correspondence have independent forms.

Changing category asks before excluding existing nonempty fields. Manual values
remain editable. OCR and AI proposals do not overwrite existing values by default.
The optional work due date remains editable even for categories without a hearing
date field and survives category changes. Creating DAK from a linked case's list
prefills that case link; it can still be changed or removed before saving.

## OCR and AI behavior

The feature adds interpretation and review to the existing engine; it does not
add another OCR client, provider credential store or AI execution scheduler.

1. Add a source document, or paste source text. The original attachment is retained
   in the encrypted vault.
2. For PDF OCR, select original page numbers (for example `1-2, 21`). At most 20
   selected pages are processed per operation. Large multipage files can therefore
   be handled in explicit subsets without changing their original page numbers.
3. Embedded PDF text and pasted text can be parsed locally. Image/scanned-PDF
   recognition uses the configured existing OCR/AI services after their consent
   flow. Selecting a file alone never sends it to a provider.
4. Each proposed page/record is reviewed separately. Unclear categories need a
   manual selection, conflicting values remain unresolved and a generic issue
   date must not become a hearing date.
5. Review the source/evidence, choose fields, edit the form and press Save.

An existing DAK attachment has its own **AI से पढ़ें** action. It decrypts a
temporary local preview and prepares the chosen image or PDF pages for the shared
AI composer. The composer still requires an explicit send and its usual provider
consent. DAK PDF selection can use pages from a source larger than 20 pages while
keeping the existing processing budgets. The transport PDF contains only the
selected visible pages; the encrypted original is retained. Review labels come
from the exact submitted attachment snapshot and display original page numbers,
including when attachments are changed in the composer.

Name evidence must identify the proposed person's role, such as applicant,
recipient, father or surety. Merely finding a name in the same quote cannot assign
it to a different role. Hearing-date evidence must identify the proposed date as
a hearing/appearance date; ambiguous or past/cancelled dates remain review-only.
The shared PDF renderer supplies both output dimensions and the full-page render
extent. Pixel regressions cover enlargement and reduction so scaled pages retain
their content across the canvas instead of acquiring blank padding.

The existing Gemini, Groq, OpenRouter, Cloudflare and two custom provider slots
share their configured models and single/fallback/combined/parallel policies with
DAK. Existing provider capabilities and limits still apply. A provider that does
not support the selected document is not silently treated as vision-capable.
The unrelated draft ChatGPT integration in PR #84 is not merged by this change.

Current form contents and database records are not automatically cloud context.
AI returns proposals, not database actions. DAK category and field allowlists are
checked again at the local receiving form.

## Limits and exports

- At most 20 attachments belong to one DAK record, with a 20 MB intake limit per
  file. The database enforces the record attachment count inside its transaction.
- PDF OCR keeps the existing 20-page-per-operation and text-size limits; selecting
  a subset does not increase those processing budgets.
- AI uploads retain the existing provider-specific limits, including the shared
  total upload budget. DAK does not relax them.
- DAK PDF preparation accepts a source up to 20 MB, creates a local selected-page
  copy, and validates the existing shared 7 MB, 20-page and six-file AI request
  budgets before any send.
- Filtered report export is bounded at 5,000 records. Its filter values are
  snapshotted before paginated reads. UTF-8 CSV has a BOM for Excel, Hindi headers
  and spreadsheet-formula neutralization. This is a CSV export, not an XLSX file.
- Hindi PDF reports reuse `PdfTypography`. Original source attachments are not
  embedded in reports.
- Portable backups include DAK records, document bytes and serial counters in
  the existing authenticated container. The existing **40 MB combined attachment
  backup limit** still applies to case and DAK documents together.
- Restore accepts pre-DAK backups, validates new DAK manifests/links/counters,
  re-encrypts documents for this device and checks counts and relationships before
  committing. Restore is limited to the existing empty-register workflow.
  Restored attachment names use the vault's canonical staged names so older
  filenames with surrounding spaces still agree with the recovery journal.

## Reminders

Reminders are optional and require an explicit future time and Android permission.
Notification IDs have a separate DAK range. Notification content contains no
names, case numbers, addresses or document text. Save, edit, completion, deletion,
restore and app resume reconcile the schedule from saved state. Reconciliation
does not itself prompt for permission or create a reminder from an OCR date.

## Validation boundaries

Repository tests exercise logic and SQL invariants. They cannot prove Android
SQLCipher/Tink behavior, camera lifecycle, OS notifications, or cloud model
accuracy on a physical phone.

### Recognition acceptance

Automated OCR/AI regressions use synthetic correspondence fixtures. Passing these
tests verifies parsing and review safeguards; it does not establish production
CloudVision/AI Vision or handwriting accuracy. Production recognition remains a
device/API acceptance gate, with every accepted value checked against its source.

### Device acceptance before release

1. Update an existing schema-18 installation; verify existing cases, witnesses,
   attachments and backups, then create/reopen/edit DAK with and without a case.
2. Exercise all category forms, including blank optional surrender fields, ADR
   default, High Court fields, category changes and duplicate advisories.
3. Camera/photo/PDF intake, crop, rename, view, remove, cancel a draft, interrupt
   attachment writes, restart, and explicitly recover remaining unassigned files.
4. On representative scanned documents, run configured production OCR/AI with consent;
   compare every accepted field against the source. Test poor handwriting,
   rotated pages, multiple letters, ambiguous dates and conflicting models.
5. Process a multipage PDF in two explicit subsets; verify review
   retains original PDF page numbers. Cancel processing and ensure no result is
   applied or saved after cancellation.
   Repeat through the attachment's AI action and the shared AI PDF picker; verify
   original page labels after changing the composer attachments.
6. Exercise single, fallback, sequential combined and parallel AI, including
   unsupported vision input, unavailable model, timeout and quota rejection.
7. Link/unlink cases and open DAK from case details. Verify calendar dates, remind
   permission denied/granted/revoked, edits, completion, deletion and restart.
8. Export filtered Hindi PDF/CSV, including multiline addresses and long notes.
9. Create a full backup containing both case and DAK attachments; inspect counts,
   restore into a fresh installation, reopen every document and verify numbering.
   Repeat with an old pre-DAK backup and a corrupted new manifest.

## Automated verification

Run the existing Python CI checks, including `test_dak_migration.py`, followed by
the normal Flutter analyzer and test suite. New focused tests are `dak_storage`,
`dak_ocr_ai`, `dak_pdf_subset`, `dak_pdf_ai`, `dak_reminder`, `dak_export_service` and `dak_ui`;
the existing narrow-screen navigation regression now covers the separate DAK tab.

Validation results and any remaining CI/device gates are recorded in the PR.
