import 'dart:io';
import 'register_profile.dart';
import 'package:open_filex/open_filex.dart';
import '../models/case_model.dart';

import 'document_vault_storage.dart';

/// Application-facing access to encrypted attachment files.
///
/// Existing attachment rows are marked as legacy and remain readable through
/// their original private path. New files use the authenticated Tink vault.
class AttachmentVaultService {
  AttachmentVaultService._();

  static final _profiles = <String, AttachmentVaultService>{};
  static AttachmentVaultService get instance => _profiles.putIfAbsent(
      RegisterProfile.current, AttachmentVaultService._);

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

  /// A private preview lives until startup cleanup so the viewer can read it.
  Future<OpenResult> openAttachment(AttachmentItem attachment) async {
    var path = attachment.filePath;
    if (attachment.storageKind == 'vault') {
      final preview = await createPreview(
        vaultPath: path, originalFileName: attachment.fileName);
      path = preview.file.path;
    } else if (!await File(path).exists()) {
      throw Exception('यह फ़ाइल फ़ोन में उपलब्ध नहीं है');
    }
    return OpenFilex.open(path);
  }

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
