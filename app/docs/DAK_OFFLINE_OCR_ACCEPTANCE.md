# Dak Blueprint V2 — bundled local OCR integration

Android uses ML Kit's bundled Devanagari/Latin recognizer (com.google.mlkit:text-recognition-devanagari:16.0.1), replacing the dynamically downloaded dependency. The existing native channel, parser, source review, attachment vault, table geometry and explicit consent paths are retained. No Play services module download, separate Latin model or new Flutter dependency. Status checks local client initialization, not actual accuracy. The settings self-test creates a small synthetic Hindi/Latin bitmap and runs the same inference and bounds checks. The result is checked against the expected Hindi phrase, FIR number and court label; no real document is read or uploaded for the test.

## Verification before merging

- Build the same release ABI on baseline main and the feature commit. Record actual APK byte counts and delta, checking the requested approximately 10 MB growth target and the existing hard 100 MB APK budget. The vendor's approximately 4 MB per script/architecture is not an actual APK measurement. A universal APK can grow more than a single ABI APK.
- Run the existing native bridge, permission, backup, migration, GD, Flutter analyzer and full test suite. Include the updated local OCR bridge, synthetic test, error/geometry/cancellation checks and widget test.
- Install the APK on a device without a previously prepared OCR module, switch to airplane mode, check model status and run the sample test. Scan a representative printed Hindi letter, mixed Hindi/English letter, multi-column table, and scanned PDF in case and Dak intake. Verify embedded PDF text also works offline.
- Test no Play services module, corrupt image, low memory, original-source retention, repeated PDF page selection, conflicting fields and saving reviewed records only. The sample test checks a single clear synthetic image; it is not a handwriting or document benchmark.
- Test handwriting separately. Use existing cropping, rotation, illumination correction and explicit Cloud Vision/AI alternatives; never auto-upload sensitive documents or guess legal fields. Compare field-level errors (especially names, FIR numbers and dates) on representative de-identified letters. A dedicated handwriting engine is not bundled.
- Verify case-entry, CNR, spreadsheet import, signing, package ID, existing attachments and GD history remain unchanged. Test signed APK upgrades only with the trusted release configuration.

No successful compilation, measured APK size, real phone inference or handwriting accuracy is claimed until CI and device acceptance are run.
