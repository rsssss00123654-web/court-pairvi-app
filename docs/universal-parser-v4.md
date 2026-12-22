# Universal smart parser V4 — implementation and acceptance matrix

Case and Dak remain separate domain adapters. The common layer reads structure,
normalizes generic identifiers and recognizes reviewed multilingual labels; it
does not transfer person fields or case identifiers across document boundaries.
No SQL migration, new columns, App Lock or screenshot restriction.

| Scope | Code path / acceptance |
| --- | --- |
| TXT-01, 03, 16, 18, 19 | FlexiblePasteText, SmartParserCore: Markdown/TSV/CSV, semicolon grids, explicit scalar vertical layouts, preserved source quotations; existing paragraph and bullet handling. |
| TXT-02, 04–09 | CaseTextEntry, DakOcrParser, UniversalParserLabels: explicit Hindi/English/Hinglish vocabulary, existing contextual clauses and bounded fuzzy scalar labels; ambiguous labels stay unresolved. |
| TXT-10–12 | DakPersonIdentity / DakPersonEdit / CaseTextEntry: role-specific fields, multiple names, independent relationships and locations. |
| TXT-13–15 | SmartParserCore: validated dates, numeric identifiers and existing sections parser. Named month abbreviations and supported Unicode numerals. |
| TXT-17 | DakIntakeService existing multi-letter intake; CaseTextEntry.splitRecords offers selection of explicitly titled blocks with verified identifying fields. A single Case form never saves multiple cases. |
| TXT-20–26 | Existing source evidence, conflicts, duplicate and reviewed merges, unmatched text retained; confidence is evidence strength, not a calibrated probability. |
| TXT-27–31 | DakAutoLearning and CaseTextEntry.learnReviewed: always-on local learning from a confirmed save, bounded generic case and Dak aliases, safe hearing labels, no personal values stored. New unknown format support comes through approved generic label mappings, not arbitrary model retraining. |
| TXT-32 | PortablePreferences validates the three generic learning stores; restore only when the device has no current value. Invalid or potentially personal rules are not transferred. |
| TXT-33 | Shared lexical/date/structure layer, existing OCR and reviewed AI adapters. |
| TXT-34 | Case paste review can open the existing AI screen with unrecognized text; Dak uses existing reviewed route. Neither automatically transmits text. |
| TXT-35–36 | Existing warnings/evidence and bounded input limits; no phone performance claims without measurement. |
| TXT-37 | Numbered legacy identity clearing uses coverage rather than contiguous substring. Witness/notice roles are editable. Both vehicle and mobile release applications accept applicants. |
| TXT-38 | universal_parser_v4_test.dart plus all pre-existing parser and CI tests. |

The parser cannot guarantee correct extraction from every arbitrary format or
unlabelled narrative. If there are competing values, preserve review and do not
guess. Verify a clean synthetic and older backup on Android, multiple court
letter layouts, mixed Hindi-English, ambiguous dates, and runtime latency.
The app must not automatically send confidential text to any AI provider.
