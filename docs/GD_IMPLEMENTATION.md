# रोज़नामचा आम (GD): डाक की दैनिक रिपोर्ट

## Purpose and integration

The GD feature prepares a plain Hindi report from received correspondence in the
existing DAK module. The operator's **सूचना (GD विवरण)** is the canonical text.
Selecting several records joins their information as separate paragraphs. The
operator can review and edit the combined report before copying or exporting it.

GD has its own branch and pull request based on `feat/dak-register` (DAK PR #85).
This keeps the GD changes reviewable independently of the DAK implementation.
The parent DAK change must be integrated before the GD change is targeted at main.

| Stage | Implementation | Integration |
| --- | --- | --- |
| GD-01 | GD report history and editor within DAK; global feature search | Existing DAK destination, no additional bottom tab |
| GD-02 | Canonical editable information and category-based Hindi fallback | `DakRecord`, `GdTextBuilder`, existing category fields |
| GD-03 | Today/date-range, pending/entered/all, search and paginated source selection | `GdRepository`, received date filters |
| GD-04 | Combined plain prose, source snapshots, editable drafts and retained entered reports | `GdReport`, `GdReportItem`, GD editor |
| GD-05 | Exact text copy, Hindi PDF preview, print and explicit PDF sharing | Existing `PdfTypography`, clipboard and printing services |
| GD-06 | Optional GD number/time, explicit local entered marker, history and correction workflow | Draft, entered and voided states |
| GD-07 | Duplicate source detection and acknowledgement of specific existing reports | Transactional repository checks |
| GD-08 | Schema 19 → 20, authenticated backup/restore and audit integration | Existing SQLCipher, HMAC audit and portable backup |
| GD-09 | Model, text, export, widget and actual SQLite lifecycle regressions | Existing Flutter/Python CI |

## Information and generated wording

- A nonblank `informationText` is copied exactly, including names, punctuation,
  internal spaces and paragraph breaks. It is never paraphrased by an AI model.
- **फ़ील्ड से तैयार करें** creates editable Hindi wording from fields that are
  actually filled. Replacing existing manual information requires confirmation.
  Changing a category or field does not silently rewrite saved information.
- Blank information can use the category builder as a previewable fallback.
  Missing fields do not produce invented names, addresses, dates or case facts.
  A category without details produces only a short category description.
- Separate father-name fields use neutral wording. The builder does not infer
  gender or alter relational wording already written in canonical information.
- Multiple opponents or witnesses can be entered in multiline fields and the
  full information text. There is no fixed two-person or four-person structure.
  Text-size limits still apply.
- Section 173(4) applications also expose optional father and hearing-date fields;
  witness summons expose optional parties and father fields. Existing surrender
  categories keep their five-field schema.
- A generic work deadline is not automatically described as a hearing date.
  The explicit hearing-date field supplies generated **तारीख पेशी** wording.
- Vehicle-release wording stays neutral when only the category is known. The
  operator can specify application/order wording in the information field.
- Internal notes, linked-case details and source attachment contents are not
  automatically copied into the GD body.

GD text generation and export run locally. They do not call an OCR or AI provider.
Optional OCR/AI assistance while filling DAK continues to use the existing DAK
review and consent flows, provider models and execution policy.

## Operator workflow

1. Add or open DAK, fill its information and save. Review generated wording against
   the original document when using the field builder.
2. Open **रोज़नामचा आम (GD)** inside DAK, or find it through global feature search.
3. Create a report, select received-date filters and choose source records.
   Pending means the source is not included in an active entered GD report;
   DAK's own work status is independent.
4. Review the selected source paragraphs and combined report. Editing the report
   changes that report only, not the underlying DAK information.
5. Save a draft, copy text, preview the plain PDF, print or share the PDF.
6. After the real GD entry has been made, explicitly mark the saved report as
   entered. An optional GD number and entry time can be recorded separately.

Copying, previewing, printing or sharing never marks the report entered. The app
does not connect to or write into an external police GD system. The entered state
is an operator-maintained record of work done outside the app.

## Status, sources and duplicate behavior

`gd_reports` stores the editable body, report date, source-selection date range,
state, optional GD metadata, timestamps and revision. `gd_report_items` stores the
ordered source identity, serial, category, receipt date, original updated time and
exact information snapshot.

- **Draft:** may be edited or deleted. A stale editor cannot overwrite a newer
  save. Saving validates newly selected source identities and their versions;
  previously verified historical snapshots may be retained deliberately.
- **Entered:** its body and source snapshots are retained. Merely changing the
  original DAK later cannot rewrite the historical report.
- **Voided marker:** reversing an entered marker needs an explicit reason and
  retains the report, original text and audit events. It does not erase or cancel
  an entry in the actual police GD.
- Corrections use a new draft. The previous record stays available for review.
  The operator decides explicitly whether the previous local marker is voided.
- Deleting source DAK clears only the live link. Its serial and information
  snapshot remain available in the GD report.
- Before entered marking, a read-only comparison identifies source records that
  have since changed or disappeared. Their serials appear in the confirmation;
  the operator reviews the retained snapshot without an automatic rewrite.
- Repeated selection within one report is rejected. A source already present in
  an entered report triggers duplicate review before another report is marked.
  Matching uses retained source identity/serial, including history whose source
  record has been deleted.
- A duplicate acknowledgement names the actual conflicting reports. The marking
  transaction checks conflicts again, so a newly entered conflicting report
  cannot be bypassed by an earlier blanket confirmation.

The existing DAK duplicate advisory remains useful for separate DAK rows that may
represent the same incoming document. GD duplicate checks do not infer identity
from common names or similar wording alone.

## Migration, backup and audit

Schema 20 adds canonical DAK information and GD tables/indexes to the existing
encrypted database. Old DAK records start with empty canonical information and
remain editable. The migration preserves existing DAK serials, documents and case
relationships.

GD mutations participate in the existing audit transaction. Source deletion,
draft saves, explicit entered marking and voiding preserve the relevant history.
The audited-record ID watermark logic also covers GD reports, so a restored
database does not assign a deleted audited report's identity to a new report.

Portable backups include canonical information, report bodies, ordered snapshots,
status metadata and audit records in the existing authenticated container. Restore
validates table counts, typed values, source/report links, source ordering and
state invariants before committing. Pre-GD backups remain accepted without GD
tables; schema-20 backups require them. A register containing GD history is not
treated as empty even if its original DAK records have been deleted.

The existing database connection does not globally enable SQLite foreign keys.
Explicit repository operations therefore unlink/delete dependent rows, and restore
validation checks relationships. SQLite regression tests exercise this production
behavior as well as declared constraints.

## Limits and export behavior

- One DAK information field: 20,000 characters.
- One report: up to 100 selected DAK records and 200,000 body characters.
- GD number: up to 100 characters; marker-void reason: up to 2,000 characters.
- PDF export has additional bounded layout limits and reports an error rather
  than silently dropping content when a bound is exceeded.
- The default PDF is white A4 with black Hindi prose. It has no table, app banner,
  automatic report heading, date, serial or GD number in its body.
- Copy/export use the report's current reviewed body. Paragraph wrapping and
  page breaks are layout; source wording is retained. PDF line endings are
  normalized for rendering while clipboard text remains exact.
- Hindi PDF output reuses the existing grapheme-aware shaping and multipage
  renderer. Original document images are not embedded in the GD report.

## Validation and device acceptance

Automated coverage includes canonical-text fidelity, all category fallbacks,
optional/multiple-person details, generic-deadline handling, bounds, Hindi PDF
shaping, multipage output, draft/save/entered UI lifecycles, duplicate review,
navigation, migration, backup compatibility, retained history and audit identity.
Fixtures are synthetic.

Local validation on 12 December 2026:

| Check | Result |
| --- | --- |
| Complete Flutter test suite | 518 passed |
| Python regression scripts | 25 of 25 passed |
| Dart analyzer | 0 errors, 0 warnings; 70 framework-deprecation informational messages |
| Builder and real Hindi PDF checks | All 13 passed, also included in the full suite |
| Whitespace/diff validation | Clean |

The separate PR's GitHub Actions run builds the Android APK. Local Flutter tests
and SQLite migration regressions do not substitute for the Android checks below.

Before release, test the combined APK on an Android phone with Hindi input and
the operator's normal workflow: create several DAK records, review plain output,
copy, print/share, mark entered, correct a report, inspect history and restore a
password-protected backup onto an empty test installation. Android share targets,
printers, platform storage and physical-device rendering still require this check.
