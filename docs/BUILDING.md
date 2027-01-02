# Canonical Android build

Use the existing CI-pinned Flutter 3.50.2 (Dart >=3.14), Java 21 and Android SDK/NDK 28.2.13676358 environment. No SDK is installed by the helper. The repository stores the Flutter source; its Android host is generated and then customized. Building only with `flutter pub get && flutter build` omits the native vault, OCR, voice, permissions and installer bridges.

From the repository root:

```sh
python3 .github/scripts/verify_build_inputs.py
python3 .github/scripts/bootstrap_android.py --print-only
python3 .github/scripts/bootstrap_android.py
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

The bootstrap executes the **Generate Android project** and **Configure Android build** blocks from `.github/workflows/main.yml`, the same canonical recipe CI uses. It never imports the release-signing block or secrets. `flutter create --no-pub` preserves the explicit dependency-resolution step. The existing SDK must already be installed; do not download it just for a source-only audit.

Hind Regular/SemiBold font bytes and their SIL OFL license are vendored. `app/assets/fonts/manifest.json` records immutable upstream commit URLs, byte lengths and SHA-256 checksums. Verification is offline; builds no longer fetch mutable font URLs.

## Dependency resolution still needs one pinned-toolchain run (CP-008)

The baseline did not contain `app/pubspec.lock`. This environment has no Flutter/Dart and cannot truthfully produce or validate the Flutter SDK's resolved transitive graph. Do not invent a lock or blindly pin a subset of dependencies.

On the pinned toolchain, resolve once, run analyze/tests/build, review and **commit `app/pubspec.lock`**. Thereafter use `flutter pub get --enforce-lockfile`, including in CI. A tagged publication is blocked while the reviewed lock is absent. Ordinary CI builds can resolve and upload their lock for review; they are not claimed reproducible until that lock is committed. No application features were removed to hide this gap.

Release signing and updater publication must follow [APP_UPDATES.md](APP_UPDATES.md). A local debug-signed build cannot replace an official release-signed APK in place. Never put real keys, databases, private attachments or signing files into Git.

## Local lightweight checks

```sh
python3 .github/scripts/run_audit_checks.py
```

This runs all Python regression scripts and source hygiene without downloading packages. It does not execute Flutter, native bridges, a device or any live provider. See [AUDIT_DEVICE_VERIFICATION.md](AUDIT_DEVICE_VERIFICATION.md) for the separate native acceptance matrix.
