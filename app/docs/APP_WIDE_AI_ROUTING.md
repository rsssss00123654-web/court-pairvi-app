# Shared AI and OCR routing

All existing AI-enabled forms use the existing PairviAiScreen and PairviAiPolicySettings: the main assistant, case entry, witness editor, hearing editor, witness history, tasks, and Dak individual/intake forms. The saved provider/model, Single/Fallback/Combined policy, parallel mode and usage limit remain shared. No new provider credentials or parallel settings store are introduced.

- Explicit AI review and per-request provider selection no longer allow a recognized local extraction to silently substitute for the selected AI. Navigation, blank forms and ordinary local parsing remain local. The explicit Dak AI action uses the configured AI policy.
- Case and Dak OCR share OcrSessionAccess and the existing model preparation/Cloud Vision settings. Local is the default on case entry, Cloud Vision requires separate consent, and embedded PDF text remains available without the downloaded model.
- Both OCR review screens can open the same AI composer with the selected, bounded recognized text. No automatic upload. Cancelling the composer returns to local OCR review; existing form confirmation and save continue to control writes.
- Standalone ChatGPT conversation remains intentionally ChatGPT-only. CNR import, spreadsheet import, register search, GD reports, reminders, backup and export remain deterministic/offline where applicable.

Before release: run Flutter analyze and tests, verify configured models and device OCR, and compare actual release APK size. Source changes alone do not establish a working provider login or passing build.
