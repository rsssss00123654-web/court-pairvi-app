# S06 — Permissions and Network/SDK Audit

**Scope:** Blueprint V1.1, S06. This audit does not implement or reopen S04.

## Permission inventory

| Capability | Android access path / declared permission | Runtime permission requested by this app | Denial/cancellation behavior |
|---|---|---:|---|
| Camera capture / OCR image | Android image-capture intent through `image_picker` | None declared by the app | Picker returns no file or throws; the form stays open and no attachment is committed. |
| Photo selection | Android Photo Picker / system content intent | No broad photo/storage permission | Cancelled selection leaves the form unchanged. |
| PDF / backup / CSV selection | Android system document picker (Storage Access Framework) via `file_picker` | No broad storage permission | Cancelled selection does not import or restore a file. |
| Notifications | `flutter_local_notifications` | `POST_NOTIFICATIONS` on supported Android versions | Reminder scheduling returns false; the case/task data is already stored and remains available. |
| Reminder restore after reboot | Local notification boot receiver | `RECEIVE_BOOT_COMPLETED` (non-runtime) | Only automatic reminder delivery is affected. |
| Device unlock | `local_auth`; manifest declaration `USE_BIOMETRIC` | No separate runtime prompt from the app; the OS controls PIN/biometric authentication | App remains locked; no record is deleted or replaced. |

The generated/effective Android manifest is restricted to the required S06 set plus narrowly reviewed optional camera/vibration/legacy-fingerprint entries. Broad storage, media-library, location, contacts, microphone, phone-state, exact-alarm and Internet permissions are not approved. The CI audit reads the **merged release manifest**, so permissions introduced by plugin manifests are checked too.

## Denial and data-safety behavior

- No notification permission prompt is requested from `main()` or app startup.
- Task create/update completes in SQLite before notification permission is checked. A denied or unavailable notification permission produces a “task saved, reminder not set” result; it does not roll back the task.
- Camera and file/document pickers are user-invoked. A cancelled or empty picker result returns without adding a pending attachment or starting an import/restore.
- Notification status is resolved from the final OS notification-enabled state. Unknown status fails closed instead of being treated as granted.
- Permission prompts are not a substitute for the app lock; denied device authentication leaves the register locked.

## Network and third-party SDK review

The app-side Dart source is statically checked for direct HTTP/Dio clients, Firebase/Sentry/analytics/crash-reporting/ad SDK imports and unreviewed URL hosts. No such network client or telemetry/advertising SDK is approved.

The OCR Android build uses the bundled Devanagari ML Kit artifact `com.google.mlkit:text-recognition-devanagari:16.0.1`. The bundled ML Kit model is packaged with the app; it does not require a first-use model download. Do not replace it with the Play-services unbundled artifact without a new offline/network review.

Explicit user-initiated external handoffs found in the current code:

- `services.ecourts.gov.in`: opens the public eCourts page in an external browser. The app copies the CNR to the clipboard; it does not insert the CNR into the URL.
- `wa.me`: opens WhatsApp with the witness phone number and a pre-filled hearing message. The app now previews the exact message and asks for confirmation first. WhatsApp does not send it until the user presses Send there.
- `tel:`: opens the system dialer from the witness call action; this is an OS handoff initiated by the user.

The Hindi font files are downloaded during the GitHub Actions build only; that build-time fetch is not an app runtime request.

## Automated checks and limits

`.github/scripts/test_s06_permissions_audit.py` checks the effective release manifest, the direct dependency list, Dart network API/SDK usage, literal external hosts, startup permission prompts, task-save ordering, picker cancellation handling and WhatsApp disclosure ordering.

This is a static source/manifest audit. It is **not** a packet-capture certification of every Android OS or third-party native-library behavior. A physical-device G3 network-egress check in airplane mode / traffic inspection remains a separate release acceptance item.
