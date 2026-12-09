# V2.3 S04 - Screen privacy

## Scope

This change implements the S04 screen-privacy controls from Development Blueprint V1.1:

- Android `FLAG_SECURE` is applied to the generated `MainActivity` before the first app frame.
- Android task snapshots / recent-app previews and normal screenshots or screen recordings are blocked by the secure-window flag.
- Local reminder notifications use private lock-screen visibility.
- Notification title, body and ticker are generic; case counts and case-specific details are not included in notification previews.

## Implementation notes

The Android project is generated during CI, so `.github/scripts/configure_screen_privacy.py` applies the flag after Flutter creates the host activity and after the vault bridge is configured. The script is idempotent and has Python regression tests in the build workflow.

The existing notification channel ID is retained so the privacy setting also applies to the app's established reminder channel. Both scheduled reminders and the instant test reminder use the same privacy-safe notification details.

## Verification

CI validates the generated Kotlin host patch, runs its idempotence / guard tests, runs Flutter analysis and tests, and builds the release APK.

Physical-device acceptance remains required for:
- Opening Recents while the app is visible, unlocked, and locked
- Attempting screenshots and screen recording
- Receiving a scheduled reminder and an instant test reminder on the lock screen
- Confirming normal reminder operation after unlocking

## Security boundary

`FLAG_SECURE` is a platform screen-capture control, not protection against a rooted or otherwise compromised device, a modified operating system, external cameras, or privileged system components. Lock-screen notification rendering can also vary with Android version, OEM customizations, and user notification settings. This feature does not claim complete protection on a compromised device.
