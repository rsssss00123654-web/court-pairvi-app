# S03 - Encrypted document vault foundation

## Implemented in this change

- Uses Google's Tink StreamingAead primitive with AES128_GCM_HKDF_1MB.
- Encrypts/decrypts through file channels with a bounded 1 MiB buffer; Dart does not load full attachment bytes into memory.
- Uses an opaque random 128-bit file ID and authenticates the vault version and file ID as associated data.
- Stores the Tink keyset using the existing Android-protected SecureValueStore; the keyset is not written to an ordinary file or logged.
- A missing keyset with an existing encrypted file or interrupted staging artifact fails closed and never generates a replacement key.
- Startup validates that a stored keyset can actually provide Tink's StreamingAead primitive before deleting staging files; malformed or incompatible keysets preserve pending ciphertext and fail closed.
- Stores the vault under Android app-private filesDir (via getApplicationSupportDirectory), matching the native bridge path allow-list.
- Writes encrypted output to .staging, then renames it into the private vault directory.
- Decryption is restricted to vault files and writes to an app-cache preview that the caller must explicitly dispose.
- Startup cleanup removes incomplete staging files only after a stored keyset passes native Tink primitive validation; old preview files are cleaned separately, and completed vault files are never removed.

## Deliberately not migrated in this foundation PR

Existing attachment rows still refer to the existing private attachments/ directory. This change does not rewrite those database paths, delete legacy plaintext attachments, or change the current case screens and backup/restore flows. That avoids making old attachments unreadable before a verified migration and backup format are available.

The next integration change must connect create/open/rename/delete and backup/restore to this service, add a DB/file journal and startup reconciliation for completed-but-unreferenced vault files, then migrate legacy attachments one-by-one. Plaintext sources must remain until ciphertext and metadata have been read back and verified and recovery is proven.

## Verification boundary

Unit tests cover keyset non-rotation, opaque path generation, staging, and disposable previews using a fake bridge. Android CI builds the actual Tink bridge. A device-level test is still required for wrong-key, truncated ciphertext, altered tags, app termination during staging, low-storage behavior, and preview cleanup after external viewers return.
