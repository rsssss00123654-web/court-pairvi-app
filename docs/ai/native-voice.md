# Native voice input

Pairvi AI's microphone button requests Android microphone permission and uses
`SpeechRecognizer.createOnDeviceSpeechRecognizer`. This API is available from
API 31 (Android 12), and the app checks local service availability before asking
for a recording session. Hindi (`hi-IN`) and Indian English (`en-IN`) are the
allowed input languages. Availability of either language depends on the phone.
See the [Android SpeechRecognizer contract](https://developer.android.com/reference/android/speech/SpeechRecognizer).

The generated host declares `RECORD_AUDIO` and the speech recognition service
query. It accepts one active session, bounds the wait to 45 seconds, cancels on
screen cancellation or Activity stop/destruction, and destroys the recognizer
when the session finishes. It has no network speech fallback or audio file
recording. A successful transcript is appended to the editable instruction;
no form or database save is triggered by recognition. Sending that text to
Gemini remains a separate action with the existing upload consent.

## Phone acceptance

Use synthetic instructions such as `रजिस्टर खोलें` and `Open register`.

- Grant microphone permission on the first attempt, dictate in each supported
  language, and verify the transcript before applying a command.
- Deny microphone permission and confirm that typing still works and no form
  values change. Allow permission in system settings and retry.
- Tap **सुनना बंद करें**, leave the AI screen, background the app and rotate the
  device during listening. Confirm the microphone indicator stops and no late
  result overwrites a later instruction.
- Try silence, an unavailable local language and a device without on-device
  recognition. Confirm a useful message and editable text entry remain.
- Repeat with airplane mode after the phone's local language support is already
  installed. This checks the selected device's offline speech capability;
  cloud document recognition and Gemini requests still require internet.
- Start a second attempt after cancellation/timeout and verify that a stale
  callback does not append the previous session's result.

## Validation scope

Widget tests mock native replies to check explicit Stop, permission refusal,
late-result rejection and leaving the screen. They do not use a microphone or
send a real cloud request. Python generator tests check the manifest's permission/query, idempotent native
host generation, foreground cancellation wiring, bounded result/timeout and
absence of generic network recognizer fallback. The Android CI build compiles
the generated Kotlin. Neither check substitutes for microphone permission,
language availability and actual dictation tests on a physical phone.
