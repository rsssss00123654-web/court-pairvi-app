# Dak Blueprint V2 — local OCR integration

The existing Dak intake, attachment vault, category parser, source review and audit flows remain authoritative. Android uses the unbundled ML Kit Devanagari recognizer (Latin + Devanagari), not a bundled model or new Flutter SDK. The model is requested explicitly in the existing document-recognition settings; model-install request success is not model-readiness success. Local recognition is blocked until Play services confirms availability. No image is supplied to model installation. Cloud Vision and existing AI remain explicit, separately authorized fallbacks; no automatic upload.

## Verification before merging

- Build the same release ABI on baseline main and the feature commit. Record actual APK byte counts, delta and the existing 100 MB budget; the vendor's approximate 260 KB increase per architecture is not an APK measurement.
- Run the existing native bridge, permission, backup, migration, GD, Flutter analyzer and full test suite. Include the new local OCR bridge and Dart payload/cancellation tests.
- Use a test device with Google Play Services: install the model with network, confirm the ready state, disable network, scan a clear printed Hindi and mixed Hindi/English letter, and a scanned PDF. Confirm embedded PDF pages still work without a downloaded model.
- Test model not installed, installation in progress, no Play services, permission cancellation, corrupt image, original-source retention after process death, repeated PDF page selection, conflicting fields, and saving only reviewed records.
- Test handwritten letters independently. ML Kit's image recognizer is not a guaranteed handwriting model. Compare results from cropping/rotation, local recognition and the explicitly selected existing Cloud OCR/AI, without auto-filling uncertain identities or dates.
- Check that the current case-entry, CNR, spreadsheet import, signing, package ID, database schema, existing attachments and GD history remain unchanged. Test signed APK upgrade only with the trusted release configuration; feature-branch debug signing is not a substitute.

No claim of successful Android compilation, model download, handwriting accuracy or measured APK size is made by this document. Those require the CI and device tests above.
