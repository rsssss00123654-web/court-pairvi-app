# ChatGPT plan pilot

Optional local open-source OAuth integration. Uses system browser, loopback, PKCE, state, nonce, protected storage, model discovery and a fixed fictional Responses API test. Existing API keys, OCR and modes are unchanged. No automatic API billing fallback or case data transmission.

## Release gates

- Confirm official OSS token sharing eligibility and Android browser loopback on a real device. Native partner callbacks may differ.
- Run CI, dependency resolution, analyzer and tests. Review JOSE verification, refresh and revocation behavior with mocked and live accounts before release.
- Verify denied scope, quota exhaustion, profile switching, cancellation, expiry and remote disconnect. Add full authentication and widget coverage before merge.
- No OCR, vision, chat, or actual court records in this pilot. Obtain explicit data handling approval before enabling these.

Official documentation: https://developers.openai.com/siwc/token-sharing-open-source/sign-in
