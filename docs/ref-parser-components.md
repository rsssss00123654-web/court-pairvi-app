# REF-01–20 follow-up

This refactor changes code ownership and shared helpers, not the database
schema, navigation, provider consent, learning settings or form keys.

| ID | Implementation |
|---|---|
| REF-01 | Dak category classification and scoring engine |
| REF-02 | Dak labelled fact/table extraction and printed OCR page engine |
| REF-03 | Subject mapping and field policy engine; dedicated form projection |
| REF-04 | Scoped Dak identity engine using existing shared LegalAliasParser; case identity remains role-specific |
| REF-05 | Shared date engine with existing strict role checks |
| REF-06 | Shared number and CNR engine; existing sections policies retained |
| REF-07 | Shared deterministic conflict grouping for text, Dak and AI |
| REF-08 | Shared per-namespace serialized rule mutation queue |
| REF-09 | Shared date/number/conflict primitives without merging domain-specific scopes |
| REF-10 | Shared conflict grouping in provider fusion; OCR evidence constraints preserved |
| REF-11 | Dak mapping and attachment presentation extracted; scan, review and save lifecycle remain coordinated by screen |
| REF-12 | Case text review/learning projection extracted; OCR and CNR lifecycle remain in screen |
| REF-13 | Separate read-only report queries from encrypted DB helper |
| REF-14 | Separate registry, settings, transport, errors, decoder and local commands |
| REF-15 | Separate spreadsheet byte decoding and header extraction from row mapping |
| REF-16 | Separate date tile and attachment card widgets, same actions/keys |
| REF-17 | Eliminate duplicate learning queues, conflict grouping and OCR error dispatch |
| REF-18 | Common privacy-safe OCR workflow error policy |
| REF-19 | Independent conflict, queue, date/number, error and parser adapter tests |
| REF-20 | Retain existing regression fixtures and actual SQLite assertions; add cross-adapter tests |

The remaining large UI coordinators intentionally continue to own lifecycle,
mounted checks, cancellation, and transactional save calls. They can be
partitioned further, but splitting every method is not a functional requirement.
The mobile and full Flutter CI verification are separate from the source changes.
