# Handwriting acceptance after offline OCR retirement

The application no longer bundles ML Kit OCR, ONNX Runtime, downloadable HTR
models or the previous handwriting evaluation screen. Earlier instructions to
install or run those models do not describe the current app.

Selected photos/PDFs use Google Cloud Vision OCR, or the separate Gemini proposal
flow in Pairvi AI, after the operator's upload consent. Local typed commands and
Android on-device dictation remain available; neither performs photo OCR.

## Repeatable sample evaluation

1. Use synthetic or de-identified pages with independently checked reference
   text. Include Hindi, English, mixed language, tables, rotated text, poor light,
   blank cells, unreadable words and similar names. Keep document boundaries.
2. Record which service/flow was selected and the date, app commit/APK, phone,
   Android version and network conditions. Use the same crop and reference for
   comparisons. Do not record API keys or real case records in logs/issues.
3. Review each proposed field against the visible source. For people, check
   name, father/relative name, complete address, PNO and mobile separately.
   Count omitted and false fields, mixed-person rows and unsupported invented
   values, in addition to transcription errors. An empty result and a service
   failure are different outcomes and should be recorded separately.
4. Measure elapsed time from the operator's send action to the reviewed result.
   Cloud response times include network/service latency. Do not compare these
   measurements to the previous desktop-only model timing as equivalent tests.
5. Cancel document review, deny upload consent, remove the API key and interrupt
   the network. Each path must leave existing form values and stored records
   unchanged. After applying a proposal, cancel the form and confirm that no
   record was saved. Apply and explicitly save a second attempt to check the
   normal flow.
6. Agree on the sample count and per-language acceptance criteria before using
   results to claim accuracy. Keep any real-document review outside the public
   repository and follow the upload consent shown by the selected service.

## Limits

Synthetic parser/widget fixtures verify mapping, validation and review behavior.
They do not prove cloud recognition accuracy, model availability or the user's
API account configuration. Physical-phone evaluation and separately authorized
live API checks are still required. No handwriting accuracy percentage is
claimed for this change.
