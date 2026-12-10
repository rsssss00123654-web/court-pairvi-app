# In-App APK Updates

Court Pairvi Register checks its public GitHub Releases manifest from the **रिपोर्ट व बैकअप** screen. The check is online-only; the register itself remains usable offline.

## How an update is published

1. Set a new semantic version and monotonically increasing Android build number in `app/pubspec.yaml`, for example `version: 2.2.0+4`.
2. Merge the release-ready source into `main`.
3. Create and push the matching version tag, for example:
   `git tag v2.2.0 && git push origin v2.2.0`.
4. Before any signing secret is made available, a secret-free validation job confirms that the tagged commit is already reachable from `main` and that the tag exactly matches the version in `app/pubspec.yaml`. Only then does the release build receive the Android keystore and publish `court-pairvi-register.apk` plus `latest.json` as GitHub Release assets.

Restrict creation of `v*` tags to trusted maintainers with a GitHub tag ruleset. Manual signing builds are also limited to the `main` branch.

Do not reuse a published version tag. Increase the semantic version and Android build number for each release.

## Initial installation of the updater

The currently installed 2.1.0 build does not contain this updater. After this change is merged and the first `v2.2.0` release is published, install that APK once using the normal GitHub download/install process. Later releases can be checked, downloaded and handed to Android Installer from inside the app.

## Device update flow

- The update card checks `https://github.com/rsssss00123654-web/court-pairvi-app/releases/latest/download/latest.json`.
- The app only accepts the APK URL under this repository's GitHub Releases download path.
- The APK is streamed to the app cache with a 150 MiB cap and its SHA-256 must exactly match the release manifest before it can be passed to Android.
- The Android installer receives the file through a private cache-only FileProvider. It does not receive access to the database, attachment vault, or other app files.
- Android may ask the user to allow installs from this app. The user must explicitly allow it and confirm the Android install prompt.
- Android enforces package identity and signing-certificate compatibility when installing over an existing copy. A different signing key or package identity will be rejected by Android; never uninstall the existing app as a workaround because that could delete its private data.

## Distribution notes

This updater downloads a **complete APK**, not a binary delta. Android's own package installer applies the update while preserving the app's private data only when Android accepts it as an update to the same package signed with the same certificate.

The `REQUEST_INSTALL_PACKAGES` permission is used for direct GitHub/sideload distribution. Google Play policy restricts this permission; before publishing through Google Play, replace this distribution flow with Play's supported update mechanism and remove the permission.
