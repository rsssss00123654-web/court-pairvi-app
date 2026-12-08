# SQLCipher migration device acceptance plan

Do not use real judicial records for initial validation. Use a disposable test device or emulator and synthetic cases only. Keep a separate portable backup before upgrading any existing installation.

## Upgrade from the current plaintext database
1. Install the existing app and create synthetic cases with hearing history, accused, witnesses and attachments.
2. Record the row counts and verify every attachment opens.
3. Install the SQLCipher build as an in-place update using the same application ID and signing key. Do not uninstall or clear app data.
4. Open the register and verify all case and related-record counts, IDs, dates, and attachment references.
5. Confirm the original plaintext database still exists and its file hash is unchanged by migration.
6. Close and relaunch the app; verify the encrypted database opens and the records remain available.

## Failure and retry cases
1. Terminate the app during staging migration, relaunch, and confirm it discards only the incomplete staging file and retries from the untouched plaintext source.
2. Test an older schema missing one or more related tables; those tables should be empty after migration while cases remain intact.
3. Remove the SQLCipher key from a disposable test installation while retaining the encrypted database. The app must show a recovery error and must not silently create a new database or open the plaintext source.
4. Corrupt a copy of the encrypted database. The app must fail closed and preserve the original plaintext source.
5. Confirm the old plaintext database is not deleted automatically. Delete it only after a separate portable backup has been exported and independently verified.

## Scope limits
- This plan has not yet been executed on a physical Android device.
- CI analysis, unit tests and APK compilation do not prove SQLCipher encryption or migration safety.
- Attachment files and shared reports are not encrypted by this change.
- Do not publish a release or migrate production records until every test above passes.


## Attachment-at-rest encryption follow-up (not yet implemented)
- Current SQLCipher protection covers database pages only; files in the private attachments directory remain readable as ordinary files to code running with app access.
- Do not simply encrypt existing files in place or change database paths before a verified copy exists.
- A future attachment-encryption change must use a versioned file envelope, a random nonce per file, authenticated AES-GCM, and an installation key held by Android secure storage.
- Migrate each attachment by writing an encrypted staging file, reopening and authenticating it, verifying the decrypted byte length/hash against the source, updating the database path transactionally, and retaining the plaintext source until the new path is confirmed readable.
- Include interruption/retry, duplicate filenames, missing key, corrupted ciphertext, PDF/image opening, backup export/restore, and rollback tests. Never silently treat an encrypted file as a missing attachment.
- The encrypted full-backup format already embeds attachment bytes inside the authenticated encrypted payload; this is separate from encrypting the live attachment directory.

## Additional CI and device checks
- Unit tests cover Devanagari digit normalization in OCR extraction and rejection of unsupported backup envelope versions.
- The camera lost-data recovery path is exercised only when Android returns a lost picker result after activity recreation; this requires a physical device/emulator scenario and cannot be simulated by ordinary host unit tests.
- Keep the existing plaintext database and attachment originals until the encrypted copies and a portable backup have both been verified.
