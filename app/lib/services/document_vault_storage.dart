import 'dart:io';
import 'register_profile.dart';
import 'dart:math';

import 'package:flutter/services.dart';
import '../utils/tink_file_channel.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/secure_settings.dart';

abstract interface class VaultCryptoBridge {
  Future<String> createKeyset();
  Future<void> validateKeyset(String keyset);
  Future<void> encryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  });
  Future<void> decryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  });
  Future<void> verifyFile({
    required String sourcePath,
    required String keyset,
    required String associatedData,
  });
}

class _PlatformVaultCryptoBridge implements VaultCryptoBridge {
  static const MethodChannel _channel =
      MethodChannel('com.pairvi.register/document_vault');

  @override
  Future<String> createKeyset() async {
    final value = await _channel.invokeMethod<String>('createKeyset');
    if (value == null || value.isEmpty) {
      throw StateError('Encrypted vault keyset could not be created.');
    }
    return value;
  }

  @override
  Future<void> validateKeyset(String keyset) async {
    await _channel.invokeMethod<void>('validateKeyset', {'keyset': keyset});
  }

  @override
  Future<void> encryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  }) async {
    await TinkFileChannel.crypt(_channel, encrypt: true,
      sourcePath: sourcePath, destinationPath: destinationPath,
      keyset: keyset, associatedData: associatedData);
  }

  @override
  Future<void> decryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  }) async {
    await TinkFileChannel.crypt(_channel, encrypt: false,
      sourcePath: sourcePath, destinationPath: destinationPath,
      keyset: keyset, associatedData: associatedData);
  }

  @override
  Future<void> verifyFile({
    required String sourcePath,
    required String keyset,
    required String associatedData,
  }) async {
    await _channel.invokeMethod<void>('verifyFile', {
      'sourcePath': sourcePath,
      'keyset': keyset,
      'associatedData': associatedData,
    });
  }
}

/// A missing keyset is generated only when no encrypted vault artifacts exist.
class VaultKeysetManager {
  VaultKeysetManager({
    required SecureValueStore store,
    required Future<bool> Function() hasVaultArtifacts,
    required Future<String> Function() generateKeyset,
    Future<void> Function(String keyset)? validateKeyset,
  })  : _store = store,
        _hasVaultArtifacts = hasVaultArtifacts,
        _generateKeyset = generateKeyset,
        _validateKeyset = validateKeyset;

  static const String storageKey = 'document_vault_tink_keyset_v1';

  final SecureValueStore _store;
  final Future<bool> Function() _hasVaultArtifacts;
  final Future<String> Function() _generateKeyset;
  final Future<void> Function(String keyset)? _validateKeyset;
  Future<String>? _pendingLoad;

  Future<String> loadOrCreate() {
    final pending = _pendingLoad;
    if (pending != null) return pending;
    final operation = _loadOrCreate();
    _pendingLoad = operation;
    return operation.whenComplete(() => _pendingLoad = null);
  }

  Future<String> _loadOrCreate() async {
    final stored = await _store.read(storageKey);
    if (stored != null) {
      if (stored.trim().isEmpty) {
        throw StateError(
          'Stored document vault keyset is invalid; restore from a verified backup.',
        );
      }
      await _validateKeyset?.call(stored);
      return stored;
    }
    if (await _hasVaultArtifacts()) {
      throw StateError(
        'Document vault keyset is missing; existing encrypted files were preserved.',
      );
    }

    final generated = await _generateKeyset();
    if (generated.trim().isEmpty) {
      throw StateError('Document vault keyset generation returned no key material.');
    }
    await _validateKeyset?.call(generated);
    await _store.write(storageKey, generated);
    if (await _store.read(storageKey) != generated) {
      throw StateError('Document vault keyset could not be persisted safely.');
    }
    return generated;
  }
}

class VaultStoredFile {
  const VaultStoredFile({required this.id, required this.filePath});
  final String id;
  final String filePath;
}

class VaultPreviewFile {
  const VaultPreviewFile(this.file);
  final File file;

  Future<void> dispose() async {
    if (await file.exists()) await file.delete();
  }
}

/// Uses Google's Tink Streaming AEAD bridge. Segment ordering and authenticity
/// are provided by Tink; the random file ID is bound as associated data.
class DocumentVaultStorage {
  DocumentVaultStorage({
    Directory? vaultDirectory,
    Directory? temporaryDirectory,
    SecureValueStore? secureStore,
    VaultCryptoBridge? cryptoBridge,
  })  : _vaultDirectoryOverride = vaultDirectory,
        _temporaryDirectoryOverride = temporaryDirectory,
        _secureStore = secureStore ?? SecureSettings.valueStore,
        _cryptoBridge = cryptoBridge ?? _PlatformVaultCryptoBridge();

  static const String _aadPrefix = 'court-pairvi:document-vault:v1:';
  static const String _vaultExtension = '.cpv';

  final Directory? _vaultDirectoryOverride;
  final Directory? _temporaryDirectoryOverride;
  final SecureValueStore _secureStore;
  final VaultCryptoBridge _cryptoBridge;

  VaultKeysetManager? _keysetManager;
  bool _initialized = false;

  Future<Directory> _vaultRoot() async {
    final override = _vaultDirectoryOverride;
    if (override != null) return override;
    // Android maps getApplicationSupportDirectory() to context.filesDir,
    // which is the private root explicitly allow-listed by the native bridge.
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'court_pairvi_vault',
        RegisterProfile.current == RegisterProfile.legacy ? '' : RegisterProfile.current));
  }

  Future<Directory> _temporaryRoot() async =>
      _temporaryDirectoryOverride ?? await getTemporaryDirectory();

  Future<Directory> _stagingDirectory() async =>
      Directory(p.join((await _vaultRoot()).path, '.staging'));

  Future<Directory> _previewDirectory() async =>
      Directory(p.join((await _temporaryRoot()).path, 'court_pairvi_vault_previews'));

  VaultKeysetManager _manager() {
    return _keysetManager ??= VaultKeysetManager(
      store: _secureStore,
      hasVaultArtifacts: _hasVaultArtifacts,
      generateKeyset: _cryptoBridge.createKeyset,
      validateKeyset: _cryptoBridge.validateKeyset,
    );
  }

  Future<bool> _hasCommittedVaultArtifacts() async {
    final root = await _vaultRoot();
    if (!await root.exists()) return false;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is File && entity.path.endsWith(_vaultExtension)) return true;
    }
    return false;
  }

  Future<bool> _hasVaultArtifacts() async {
    if (await _hasCommittedVaultArtifacts()) return true;
    final staging = await _stagingDirectory();
    if (!await staging.exists()) return false;
    await for (final entity in staging.list(followLinks: false)) {
      if (entity is File) return true;
    }
    return false;
  }

  /// Call once during startup. Removes incomplete staging and old preview
  /// files, but never removes completed encrypted vault files.
  Future<void> initialize() async {
    if (_initialized) return;
    final root = await _vaultRoot();
    final staging = await _stagingDirectory();
    await root.create(recursive: true);
    await staging.create(recursive: true);
    // Remove stale plaintext previews even if key validation below blocks
    // vault recovery. Preview cleanup is independent of encrypted staging.
    final previews = await _previewDirectory();
    // Candidate recovery runs while the active register may still be
    // displaying or exporting a preview. Only actual startup of the active
    // generation may remove shared stale plaintext previews.
    if (RegisterProfile.current == RegisterProfile.active && await previews.exists()) {
      await for (final entity in previews.list(followLinks: false)) {
        if (entity is File && p.basename(entity.path).startsWith('preview_')) {
          await entity.delete();
        }
      }
    }

    // A pending file may already contain a complete authenticated ciphertext
    // if the process crashed after encryption but before the final rename.
    // Never discard it while the protected keyset is missing: the keyset
    // manager must see the artifact and fail closed rather than rotate keys.
    final storedKeyset = await _secureStore.read(VaultKeysetManager.storageKey);
    if (storedKeyset != null && storedKeyset.trim().isEmpty) {
      throw StateError(
        'Stored document vault keyset is invalid; staging files were preserved.',
      );
    }
    if (storedKeyset != null) {
      try {
        // A non-empty string is not proof that Tink can recover the vault key.
        // Validate the actual StreamingAead primitive before deleting any
        // pending ciphertext, otherwise preserve it for recovery.
        await _cryptoBridge.validateKeyset(storedKeyset);
      } catch (_) {
        throw StateError(
          'Stored document vault keyset is invalid; staging files were preserved.',
        );
      }
      // Preserve encrypted staging files for the database-backed S08 reconciler.
      // A completed authenticated ciphertext may exist here after process death.
    } else if (await _hasCommittedVaultArtifacts()) {
      // The write journal may be empty after all attachments were committed.
      // Never allow the register to open with saved ciphertext but no keyset:
      // a later attachment preview would otherwise fail after startup.
      throw StateError(
        'Document vault keyset is missing; existing encrypted files were preserved.',
      );
    }

    _initialized = true;
  }

  /// Reserve an opaque ID before the database write-intent is committed.
  String newVaultId() => _newOpaqueId();

  static void _validateVaultId(String id) {
    if (id.length != 32) throw ArgumentError('Invalid opaque vault identifier.');
    for (final unit in id.codeUnits) {
      final isDigit = unit >= 48 && unit <= 57;
      final isLowerHex = unit >= 97 && unit <= 102;
      if (!isDigit && !isLowerHex) {
        throw ArgumentError('Invalid opaque vault identifier.');
      }
    }
  }

  Future<String> stagingPathFor(String id) async {
    _validateVaultId(id);
    final staging = await _stagingDirectory();
    return p.join(staging.path, '$id.pending');
  }

  Future<String> finalPathFor(String id) async {
    _validateVaultId(id);
    final root = await _vaultRoot();
    return p.join(root.path, 'v_$id$_vaultExtension');
  }

  /// Atomically promotes a staged encrypted file. Never overwrites collisions.
  Future<bool> promoteStagedFile(String id) async {
    final stage = File(await stagingPathFor(id));
    final target = File(await finalPathFor(id));
    final hasStage = await stage.exists();
    final hasTarget = await target.exists();
    if (hasStage && hasTarget) {
      throw StateError('Both staged and final vault artifacts exist.');
    }
    if (hasTarget) return true;
    if (!hasStage) return false;
    if (await stage.length() == 0) {
      throw StateError('Staged vault artifact is empty.');
    }
    await stage.rename(target.path);
    return true;
  }

  /// Deletes only exact app-private artifact paths derived from the opaque ID.
  Future<void> deleteVaultArtifacts(String id) async {
    final stage = File(await stagingPathFor(id));
    final targetPath = await finalPathFor(id);
    if (await stage.exists()) await stage.delete();
    final target = File(targetPath);
    if (await target.exists()) await deleteEncryptedFile(targetPath);
  }

  /// Encrypts to staging and atomically renames into the vault. The source is
  /// never deleted or modified. The caller may supply a journaled opaque ID.
  Future<VaultStoredFile> encryptFile(
    String sourcePath, {String? vaultId}
  ) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected attachment does not exist.', sourcePath);
    }

    final id = vaultId ?? _newOpaqueId();
    _validateVaultId(id);
    final root = await _vaultRoot();
    final staging = await _stagingDirectory();
    await root.create(recursive: true);
    await staging.create(recursive: true);

    final stageFile = File(p.join(staging.path, '$id.pending'));
    final finalFile = File(p.join(root.path, 'v_$id$_vaultExtension'));
    if (await stageFile.exists() || await finalFile.exists()) {
      throw StateError('Opaque vault identifier is already in use.');
    }
    final keyset = await _manager().loadOrCreate();
    final aad = '$_aadPrefix$id';

    try {
      await _cryptoBridge.encryptFile(
        sourcePath: source.path,
        destinationPath: stageFile.path,
        keyset: keyset,
        associatedData: aad,
      );
      if (!await stageFile.exists() || await stageFile.length() == 0) {
        throw StateError('Encrypted vault staging file was not produced.');
      }
      if (await finalFile.exists()) {
        throw StateError('Opaque vault identifier collision; source was preserved.');
      }
      final committed = await stageFile.rename(finalFile.path);
      return VaultStoredFile(id: id, filePath: committed.path);
    } catch (_) {
      // On an in-process write failure the source remains intact and the
      // incomplete stage is removed. If the process is killed, catch does not
      // run; the durable SQLCipher intent lets startup reconcile the artifact.
      if (await stageFile.exists()) await stageFile.delete();
      rethrow;
    }
  }

  /// Encrypts restored bytes through a short-lived app-cache source file.
  /// The temporary plaintext is deleted even when encryption fails.
  Future<VaultStoredFile> encryptBytes(
    List<int> bytes, {
    String fileExtension = '',
    String? vaultId,
  }) async {
    if (bytes.isEmpty) {
      throw const FormatException('Attachment data is empty.');
    }
    final extension = fileExtension
        .replaceAll(RegExp(r'[^A-Za-z0-9.]'), '');
    final previews = await _previewDirectory();
    await previews.create(recursive: true);
    final temporary = File(
      p.join(previews.path, 'preview_restore_${_newOpaqueId()}$extension'),
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      return await encryptFile(temporary.path, vaultId: vaultId);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  /// Decrypts only a vault-owned file into app cache. The caller must dispose
  /// the preview after the receiving viewer/export operation finishes.
  Future<VaultPreviewFile> decryptToTemporaryFile({
    required String vaultPath,
    required String originalFileName,
  }) async {
    final source = await _requireVaultFile(vaultPath);
    final keyset = await _manager().loadOrCreate();
    final id = p.basenameWithoutExtension(source.path).substring(2);
    final extension = p
        .extension(originalFileName)
        .replaceAll(RegExp(r'[^A-Za-z0-9.]'), '');
    final previews = await _previewDirectory();
    await previews.create(recursive: true);
    final preview = File(
      p.join(previews.path, 'preview_${id}_${_newOpaqueId()}$extension'),
    );

    try {
      await _cryptoBridge.decryptFile(
        sourcePath: source.path,
        destinationPath: preview.path,
        keyset: keyset,
        associatedData: '$_aadPrefix$id',
      );
      if (!await preview.exists()) {
        throw StateError('Decrypted preview was not produced.');
      }
      return VaultPreviewFile(preview);
    } catch (_) {
      if (await preview.exists()) await preview.delete();
      rethrow;
    }
  }

  /// Authenticates the complete encrypted stream using Tink without writing
  /// decrypted bytes to disk. Memory use is bounded by the native stream buffer.
  /// Paths and crypto errors are intentionally not returned to callers.
  Future<bool> isAvailableVaultFile(String vaultPath) async {
    if (vaultPath.isEmpty) return false;
    try {
      final source = await _requireVaultFile(vaultPath);
      final keyset = await _manager().loadOrCreate();
      final id = p.basenameWithoutExtension(source.path).substring(2);
      await _cryptoBridge.verifyFile(
        sourcePath: source.path,
        keyset: keyset,
        associatedData: '$_aadPrefix$id',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Call after the database row is removed or updated.
  Future<void> deleteEncryptedFile(String vaultPath) async {
    final file = await _requireVaultFile(vaultPath);
    await file.delete();
  }

  Future<File> _requireVaultFile(String path) async {
    final root = await _vaultRoot();
    final supplied = File(path);
    final name = p.basename(path);
    if (!await supplied.exists() ||
        !RegExp(r'^v_[a-f0-9]{32}\.cpv$').hasMatch(name)) {
      throw FileSystemException('Encrypted vault file is unavailable.', path);
    }

    final lexicalRoot = p.normalize(p.absolute(root.path));
    final lexicalPath = p.normalize(p.absolute(supplied.path));
    final rootReal = await root.resolveSymbolicLinks();
    final fileReal = await supplied.resolveSymbolicLinks();
    // A metadata path must point to its own opaque file, never another
    // attachment via an alias (including links inside the same vault).
    if (p.dirname(lexicalPath) != lexicalRoot ||
        !p.isWithin(rootReal, fileReal) ||
        p.dirname(fileReal) != rootReal ||
        p.basename(fileReal) != name ||
        await FileSystemEntity.type(supplied.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw FileSystemException('Attachment path is outside the private vault.', path);
    }
    return File(fileReal);
  }

  static String _newOpaqueId() {
    final random = Random.secure();
    return List<int>.generate(16, (_) => random.nextInt(256))
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}