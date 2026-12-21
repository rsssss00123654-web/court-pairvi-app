# AUD follow-up — device-test checklist

The register has no app-lock or screenshot blocking feature. Local operator
names are voluntary attribution, not authenticated accounts or role controls.
Database encryption and backup authentication remain unchanged.

- Verify case text, OCR, reviewed AI, eCourts and spreadsheet extraction using
  original court documents; compare missing and conflicting fields before save.
- Verify 173(4) parties/addresses, BW/NBW/arrest and accused summons, bail
  verification, witness summons, vehicle/mobile release and disposal notices.
- Scan a mixed-case PDF: select only one case's pages and ensure the original
  page mapping is preserved. Retry a source crop locally; do not auto-overwrite.
- Save several Dak drafts with one failed commit; retry only the failed draft.
- Verify reviewed spreadsheet import learns only generic matching labels.
- Check register paging with more than 200 cases, incomplete filters, exports,
  archive/recycle-bin lists and bulk actions over the full filtered scope.
- Test upgrade from the previously installed APK, backup/restore with documents
  and preference conflicts, interrupted restore/recovery and weak-memory device.
- Run the synthetic parser throughput test alongside real device OCR accuracy,
  latency and peak-memory measurements; synthetic timings are not mobile timings.

Portable preference migration uses an explicit allowlist and never carries
credentials, operator identity, device permissions or cloud activation policy.
