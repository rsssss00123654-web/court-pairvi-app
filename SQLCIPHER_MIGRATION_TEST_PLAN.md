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
