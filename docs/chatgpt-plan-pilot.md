# ChatGPT plan integration

The original settings-only pilot could discover models and send a fixed synthetic
request. It did not persist an active model or connect ChatGPT to Pairvi AI.
This integration adds those paths using the existing on-device OAuth connection.

## User flow

1. Open Pairvi AI settings and **ChatGPT अकाउंट और मॉडल**. Continue with ChatGPT or
   select a connected account, then load that account's available models.
2. Choose a model and use **जाँचें और मॉडल सुरक्षित करें**. The app validates
   the account's catalog, completes one synthetic request and reads back the
   saved account/model before showing success. A failed test or unconfirmed
   storage write must not show a saved-success message.
3. In the AI mode editor, choose **ChatGPT (plan)** for a single request or
   saved default. It can also participate in automatic fallback, sequential
   combined and parallel combined modes. Existing combined selections are
   preserved; ChatGPT is not silently added to them.
4. Pairvi AI's **ChatGPT से बातचीत** menu opens a separate plain conversation.
   Its history exists only for that screen session; it does not read the local
   case database or the user's ChatGPT website history.

Changing an account/model in settings is an unsaved selection until the test and
save action succeeds. Reopening settings restores the saved selection without
claiming it has just been tested again. Saving it does not switch the AI mode.
An account/model change after the send confirmation invalidates that request.

## Existing engine integration

- Structured requests reuse the existing bounded prompt, attachment validation,
  form registry, evidence decoder, history rules and manual field review.
  The current Dak category fields and selected PDF page evidence use the same
  pipeline. The model cannot write records directly.
- Explicitly selected photos/PDFs are converted to inline Responses inputs.
  A successful text connection test does not verify every model's image/PDF
  capability; capability and real Android behavior still need device testing.
- The request confirmation names the chosen provider/model and documents.
  The local daily counter also counts synthetic tests and provider attempts.
  ChatGPT plan availability and subscription usage are controlled by OpenAI.
- There is no automatic conversion from a ChatGPT request to separately billed
  OpenAI API credentials. The app's existing fallback policy may try only the
  configured destinations shown for that request and only for eligible errors.
- OAuth tokens stay in protected settings. The selected registration ID/model
  contains no access token. These credentials are not added to case backups.

## Verification and delivery

Automated coverage includes callback/PKCE/scope primitives, visible model
discovery, complete versus failed SSE output, atomic tested saving and readback,
settings reopening and unsaved changes, provider routing, changed-selection
rejection, and shared Dak payload/decoder rules. CI runs the analyzer, full
Flutter suite, existing migration/backup checks, Android build and APK budget.
All test identities, tokens and document text are synthetic.

Live account eligibility, browser return, remote revocation, quota behavior and
image/PDF quality remain device checks. Cancelling a request prevents subsequent
inference, but an already running token-refresh operation may take time to end.

The integration must be merged into the branch used to build the installed APK.
Installing an APK from `main` while this PR remains unmerged still shows the old
pilot. PR APKs use the CI test signing configuration; trusted `main` builds use
the existing release signing path. Do not uninstall or clear app data to obtain
these options.

Official protocol references:

- [Sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in)
- [Models and inference](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)
- [Errors and recovery](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery)
