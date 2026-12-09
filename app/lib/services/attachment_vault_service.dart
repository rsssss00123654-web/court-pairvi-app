import 'dart:io';

import 'document_vault_storage.dart';

/// Application-facing access to encrypted attachment files.
///
/// Existing attachment rows are marked as legacy and remain readable through
/// their original private path. New files use the authenticated Tink vault.
class AttachmentVaultService {
  AttachmentVaultService._();

  static final AttachmentVaultService instance = AttachmentVaultService._();

  final DocumentVaultStorage _storage = DocumentVaultStorage();

  Future<void> initialize() => _storage.initialize();

  String newVaultId() => _storage.newVaultId();
  Future<String> stagingPathFor(String id) => _storage.stagingPathFor(id);
  Future<String> finalPathFor(String id) => _storage.finalPathFor(id);
  Future<bool> promoteStagedFile(String id) => _storage.promoteStagedFile(id);
  Future<void> deleteVaultArtifacts(String id) => _storage.deleteVaultArtifacts(id);

  Future<VaultStoredFile> storeFile(String sourcePath, {String? vaultId}) =>
      _storage.encryptFile(sourcePath, vaultId: vaultId);

  Future<VaultPreviewFile> createPreview({
    required String vaultPath,
    required String originalFileName,
  }) =>
      _storage.decryptToTemporaryFile(
        vaultPath: vaultPath,
        originalFileName: originalFileName,
      );

  Future<bool> isAvailableVaultFile(String vaultPath) =>
      _storage.isAvailableVaultFile(vaultPath);

  /// Deletion is idempotent so a durable database cleanup journal can retry it.
  Future<void> deleteVaultFile(String vaultPath) async {
    if (vaultPath.isEmpty) return;
    if (!await File(vaultPath).exists()) return;
    await _storage.deleteEncryptedFile(vaultPath);
  }

  /// Portable backups contain plaintext only inside their own authenticated,
  /// password-protected envelope. Restored bytes are encrypted into this
  /// device's vault before attachment metadata is committed.
  Future<VaultStoredFile> storeBytes(
    List<int> bytes, {
    String fileExtension = '',
    String? vaultId,
  }) async {
    return _storage.encryptBytes(
      bytes, fileExtension: fileExtension, vaultId: vaultId,
    );
  }
}
