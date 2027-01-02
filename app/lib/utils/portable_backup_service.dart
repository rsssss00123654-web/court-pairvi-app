import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../database/database_helper.dart';
import 'backup_manifest.dart';
import 'backup_stream_crypto.dart';
import 'full_backup.dart';
import 'secure_settings.dart';
import 'portable_preferences.dart';
import 'dak_learning.dart';
import '../services/case_parser_learning.dart';

/// Password-wrapped Tink Streaming AEAD container for portable backups.
///
/// V1 JSON/AES-GCM backups remain importable through [FullBackup.restore].
/// New exports use a per-backup Tink Streaming AEAD keyset wrapped by the
/// user's passphrase. The keyset is never stored in Android secure storage.
class PortableBackupService {
  PortableBackupService({
    BackupStreamingCrypto? crypto,
    Directory? supportDirectory,
    Directory? temporaryDirectory,
  }) : _crypto = crypto ?? MethodChannelBackupStreamingCrypto(),
       _supportOverride = supportDirectory,
       _temporaryOverride = temporaryDirectory;

  static final PortableBackupService instance = PortableBackupService();

  static const int _iterations = 600000;
  static const int _maxPayloadBytes = 64 * 1024 * 1024;
  static const int _maxAttachmentBytes = BackupManifest.maxAttachmentBytes;
  static const int maxContainerBytes = 128 * 1024 * 1024;
  static const int _maxHeaderBytes = 32 * 1024;
  static const String _format = 'court-pairvi-encrypted-backup';
  static const String _kdf = 'PBKDF2-HMAC-SHA256';
  static const String _cipher = 'TINK-AES128-GCM-HKDF-1MB';
  static const List<int> _magic = [
    0x43,
    0x50,
    0x41,
    0x49,
    0x52,
    0x56,
    0x32,
    0x0a,
  ];

  final BackupStreamingCrypto _crypto;
  final Directory? _supportOverride;
  final Directory? _temporaryOverride;

  Future<Directory> _supportDirectory() async =>
      _supportOverride ?? await getApplicationSupportDirectory();

  Future<Directory> _temporaryDirectory() async =>
      _temporaryOverride ?? await getTemporaryDirectory();

  Future<Directory> _backupDirectory() async {
    final directory = Directory(
      p.join((await _supportDirectory()).path, 'court_pairvi_backups'),
    );
    await directory.create(recursive: true);
    return directory;
  }

  Future<Directory> _workDirectory() async {
    final directory = Directory(
      p.join((await _supportDirectory()).path, 'court_pairvi_backup_work'),
    );
    await directory.create(recursive: true);
    return directory;
  }

  Future<String?> lastSuccessfulBackupAt() =>
      SecureSettings.read('backup_last_success_utc');

  Future<String?> lastBackupErrorAt() =>
      SecureSettings.read('backup_last_error_utc');

  Future<int> retentionCount() async {
    final raw = await SecureSettings.read('backup_retention_count');
    final parsed = int.tryParse(raw ?? '');
    return (parsed ?? 3).clamp(1, 10).toInt();
  }

  Future<void> setRetentionCount(int value) async {
    if (value < 1 || value > 10) {
      throw ArgumentError.value(
        value,
        'value',
        'Backup retention must be 1..10.',
      );
    }
    await SecureSettings.write('backup_retention_count', '$value');
    // Prune only after the next successful, authenticated export.
  }

  Future<List<File>> localBackups() async {
    final directory = await _backupDirectory();
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        if (name.startsWith('court-pairvi-') &&
            name.toLowerCase().endsWith('.pairvi')) {
          files.add(entity);
        }
      }
    }
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return files;
  }

  /// Creates, authenticates, verifies, and retains a private encrypted copy.
  /// The returned file is the verified local copy intended for sharing.
  Future<File> export(String password) async {
    _validatePassword(password);
    File? plaintextFile;
    File? ciphertextFile;
    File? stagedContainer;
    final work = await _workDirectory();
    final backupDirectory = await _backupDirectory();
    final backupId = _newId();

    try {
      // Serialize table pages and attachment bytes to an app-private payload
      // file without building a large in-memory JSON/base64 object.
      plaintextFile = await FullBackup.exportPayload(
        password,
        backupId: backupId,
        portableSettings: {
          'backupRetentionCount': await retentionCount(),
          'caseParserRules': PortablePreferences.portableRules(
              CaseParserLearning.storageKey, jsonEncode(await CaseParserLearning.read())),
          'dakParserRules': PortablePreferences.portableRules(
              DakLearning.storageKey, (await DakLearning.load()).encode()),
          'preferences': await PortablePreferences.capture(),
        },
      );
      final clearLength = await plaintextFile.length();
      if (clearLength == 0 || clearLength > _maxPayloadBytes) {
        throw StateError('बैकअप का कुल आकार 64 MiB से अधिक है।');
      }

      final keyset = await _crypto.createKeyset();
      final salt = _randomBytes(16);
      final wrapNonce = _randomBytes(12);
      final wrapAad = _wrapAssociatedData(backupId);
      final wrappingKey = await _deriveKey(password, salt);
      final wrapped = await AesGcm.with256bits().encrypt(
        utf8.encode(keyset),
        secretKey: wrappingKey,
        nonce: wrapNonce,
        aad: wrapAad,
      );

      ciphertextFile = File(p.join(work.path, 'export_$backupId.tink'));
      await _crypto.encryptFile(
        sourcePath: plaintextFile.path,
        destinationPath: ciphertextFile.path,
        keyset: keyset,
        associatedData: _streamAssociatedData(backupId),
      );
      final encryptedLength = await ciphertextFile.length();
      if (encryptedLength == 0 || encryptedLength > maxContainerBytes) {
        throw StateError('एन्क्रिप्टेड बैकअप का आकार अमान्य है।');
      }

      final header = jsonEncode({
        'format': _format,
        'version': 2,
        'kdf': _kdf,
        'iterations': _iterations,
        'cipher': _cipher,
        'backupId': backupId,
        'salt': base64Encode(salt),
        'wrapNonce': base64Encode(wrapped.nonce),
        'wrapMac': base64Encode(wrapped.mac.bytes),
        'wrappedKeyset': base64Encode(wrapped.cipherText),
      });
      final headerBytes = utf8.encode(header);
      if (headerBytes.length > _maxHeaderBytes) {
        throw StateError('बैकअप header का आकार अमान्य है।');
      }

      stagedContainer = File(
        p.join(backupDirectory.path, '.staging_$backupId.pairvi'),
      );
      final output = stagedContainer.openWrite();
      var outputClosed = false;
      try {
        output.add(_magic);
        final lengthBytes = ByteData(4)
          ..setUint32(0, headerBytes.length, Endian.big);
        output.add(lengthBytes.buffer.asUint8List());
        output.add(headerBytes);
        await output.addStream(ciphertextFile.openRead());
        await output.flush();
        await output.close();
        outputClosed = true;
      } finally {
        if (!outputClosed) {
          try {
            await output.close();
          } catch (_) {
            // Preserve the original stream/write failure.
          }
        }
      }

      // Verify the exact bytes that will be retained/shared before rotating
      // any older verified backups.
      await inspect(stagedContainer, password);
      final finalFile = File(
        p.join(
          backupDirectory.path,
          'court-pairvi-${DateTime.now().toUtc().microsecondsSinceEpoch}-$backupId.pairvi',
        ),
      );
      await stagedContainer.rename(finalFile.path);
      stagedContainer = null;

      final successAt = DateTime.now().toUtc().toIso8601String();
      await SecureSettings.write('health_last_full_backup_utc', successAt);
      await SecureSettings.write('backup_last_success_utc', successAt);
      await SecureSettings.write('backup_last_error_utc', '');
      await _rotateBackups(finalFile);
      return finalFile;
    } catch (_) {
      try {
        await SecureSettings.write(
          'backup_last_error_utc',
          DateTime.now().toUtc().toIso8601String(),
        );
      } catch (_) {
        // Do not mask the original backup error with metadata storage failure.
      }
      rethrow;
    } finally {
      for (final file in [plaintextFile, ciphertextFile, stagedContainer]) {
        if (file != null && await file.exists()) {
          try {
            await file.delete();
          } catch (_) {
            // The next cleanup pass retries stale app-private temporary files.
          }
        }
      }
    }
  }

  /// Authenticates and validates a backup without changing the destination DB.
  Future<BackupInspection> inspect(File file, String password) async {
    _validatePassword(password);
    if (!await file.exists()) {
      throw const FormatException('बैकअप फ़ाइल उपलब्ध नहीं है।');
    }
    final length = await file.length();
    if (length == 0 || length > maxContainerBytes) {
      throw const FormatException('बैकअप फ़ाइल का आकार अमान्य है।');
    }

    final prefix = await _readPrefix(file, _magic.length);
    if (!_sameBytes(prefix, _magic)) {
      final payload = await _decryptLegacyEnvelope(file, password);
      return _legacyInspection(payload);
    }

    final opened = await _decryptV2Payload(file, password);
    try {
      return await _validateManifestPayload(
        opened.payload,
        expectedBackupId: opened.backupId,
      );
    } finally {
      await _deleteQuietly(opened.plaintextFile);
      await _deleteQuietly(opened.ciphertextFile);
      await _deleteQuietly(opened.importCopy);
    }
  }

  /// Restores legacy V1 backups or V2 streamed backups. V2 is first fully
  /// decrypted and manifest-checked, then adapted to the existing transactional
  /// restore engine which performs row/link checks and durable vault staging.
  Future<void> restore(File file, String password, {
    bool restorePreferences = true,
    void Function(Object? settings)? onPreferencesReady,
  }) async {
    _validatePassword(password);
    final prefix = await _readPrefix(file, _magic.length);
    if (!_sameBytes(prefix, _magic)) {
      await FullBackup.restore(file, password);
      return;
    }

    final opened = await _decryptV2Payload(file, password);
    try {
      await _validateManifestPayload(
        opened.payload,
        expectedBackupId: opened.backupId,
      );
      final payload = Map<String, dynamic>.from(opened.payload);
      // The manifest is authenticated and verified; pass the decoded payload
      // directly to the shared row/link validator and atomic DB transaction.
      payload['version'] = 2;
      await FullBackup.restorePayload(payload);
      final portableSettings = opened.payload['portableSettings'];
      if (restorePreferences) await restorePortableSettings(portableSettings);
      onPreferencesReady?.call(portableSettings);
    } finally {
      await _deleteQuietly(opened.plaintextFile);
      await _deleteQuietly(opened.ciphertextFile);
      await _deleteQuietly(opened.importCopy);
    }
  }

  /// Applied only after a recovered generation is published. Optional settings
  /// never make a committed restore report failure or overwrite local choices.
  Future<void> restorePortableSettings(Object? portableSettings) async {
      if (portableSettings is Map) {
        final retention = portableSettings['backupRetentionCount'];
        String? localRetention;
        try { localRetention = await SecureSettings.read('backup_retention_count').timeout(const Duration(seconds:1)); } catch (_) { localRetention = 'unavailable'; }
        if (localRetention == null &&
            retention is int &&
            retention >= 1 &&
            retention <= 10) {
          try { await setRetentionCount(retention).timeout(const Duration(seconds: 1)); } catch (_) {}
        }
        // Settings are optional; never report that committed register rows
        // were lost if secure storage fails. Do not replace existing learning.
        try {
          final caseRules = portableSettings['caseParserRules'];
          if (caseRules is String) {
            await PortablePreferences.restore({CaseParserLearning.storageKey:
              PortablePreferences.portableRules(CaseParserLearning.storageKey, caseRules)});
          }
          final dakRules = portableSettings['dakParserRules'];
          if (dakRules is String) {
            await PortablePreferences.restore({DakLearning.storageKey:
                PortablePreferences.portableRules(DakLearning.storageKey, dakRules)});
          }
        } catch (_) { /* database restore already succeeded */ }
        await PortablePreferences.restore(portableSettings['preferences']);
      }
  }

  /// Removes only stale files created by this service in its private work area.
  Future<void> cleanupTemporaryFiles({
    Duration olderThan = const Duration(days: 1),
  }) async {
    final now = DateTime.now();
    final work = await _workDirectory();
    await for (final entity in work.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      // Only remove temporary files owned by this service; never touch retained
      // *.pairvi backups, arbitrary user files, or vault content.
      if (!(name.startsWith('export_') || name.startsWith('import_'))) {
        continue;
      }
      final modified = await entity.lastModified();
      if (now.difference(modified) >= olderThan) {
        await _deleteQuietly(entity);
      }
    }

    final backupDirectory = await _backupDirectory();
    await for (final entity in backupDirectory.list(followLinks: false)) {
      if (entity is! File ||
          !p.basename(entity.path).startsWith('.staging_') ||
          !entity.path.toLowerCase().endsWith('.pairvi')) {
        continue;
      }
      final modified = await entity.lastModified();
      if (now.difference(modified) >= olderThan) {
        await _deleteQuietly(entity);
      }
    }

    final temporary = await _temporaryDirectory();
    await for (final entity in temporary.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is Directory && name.startsWith('pairvi_tables_')) {
        final modified = await entity.stat();
        if (now.difference(modified.modified) >= olderThan) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {
            // Retry this app-owned plaintext table folder on the next cleanup.
          }
        }
        continue;
      }
      if (entity is! File) continue;
      // A staged Android document-picker file is encrypted input, not a
      // retained backup. cleanupTemporaryFiles runs during startup recovery,
      // so remove these leftovers immediately after an interrupted restore.
      final ownedStagedRestore =
          name.startsWith('pairvi_restore_') && name.endsWith('.pairvi');
      if (ownedStagedRestore) {
        await _deleteQuietly(entity);
        continue;
      }
      final ownedPlaintext =
          name.startsWith('restore_') &&
          (name.endsWith('.plain') || name.endsWith('.pairvi'));
      final ownedLegacyExport =
          name.startsWith('court-pairvi-') && name.endsWith('.pairvi');
      final ownedPayload =
          name.startsWith('pairvi_payload_') && name.endsWith('.json');
      if (!ownedPlaintext && !ownedLegacyExport && !ownedPayload) continue;
      final modified = await entity.lastModified();
      if (now.difference(modified) >= olderThan) {
        await _deleteQuietly(entity);
      }
    }
  }

  Future<_OpenedPayload> _decryptV2Payload(File input, String password) async {
    final inputLength = await input.length();
    if (inputLength < _magic.length + 4 || inputLength > maxContainerBytes) {
      throw const FormatException('बैकअप container का आकार अमान्य है।');
    }

    final work = await _workDirectory();
    final temp = await _temporaryDirectory();
    final attemptId = _newId();
    final importCopy = File(p.join(work.path, 'import_$attemptId.pairvi'));
    final ciphertextFile = File(p.join(work.path, 'import_$attemptId.tink'));
    File? plaintextFile;

    try {
      await input.copy(importCopy.path);
      final copiedLength = await importCopy.length();
      if (copiedLength != inputLength || copiedLength > maxContainerBytes) {
        throw const FormatException('बैकअप container बदल गया है।');
      }
      final headerInfo = await _readHeader(importCopy);
      final header = headerInfo.header;
      final backupId = _readString(header, 'backupId');
      if (!_isBackupId(backupId) ||
          header['format'] != _format ||
          header['version'] != 2 ||
          header['kdf'] != _kdf ||
          header['iterations'] != _iterations ||
          header['cipher'] != _cipher) {
        throw const FormatException(
          'यह समर्थित streamed backup फ़ाइल नहीं है।',
        );
      }

      final salt = _readBase64(header, 'salt');
      final nonce = _readBase64(header, 'wrapNonce');
      final mac = _readBase64(header, 'wrapMac');
      final wrappedKeyset = _readBase64(header, 'wrappedKeyset');
      if (salt.length != 16 ||
          nonce.length != 12 ||
          mac.length != 16 ||
          wrappedKeyset.isEmpty) {
        throw const FormatException('Backup key envelope अमान्य है।');
      }

      final wrappingKey = await _deriveKey(password, salt);
      final keysetBytes = await AesGcm.with256bits().decrypt(
        SecretBox(wrappedKeyset, nonce: nonce, mac: Mac(mac)),
        secretKey: wrappingKey,
        aad: _wrapAssociatedData(backupId),
      );
      final keyset = utf8.decode(keysetBytes);
      if (keyset.trim().isEmpty) {
        throw const FormatException('Backup keyset अमान्य है।');
      }

      final raf = await importCopy.open(mode: FileMode.read);
      IOSink? sink;
      var sinkClosed = false;
      try {
        await raf.setPosition(headerInfo.payloadOffset);
        sink = ciphertextFile.openWrite();
        while (true) {
          final chunk = await raf.read(64 * 1024);
          if (chunk.isEmpty) break;
          sink.add(chunk);
          await sink.flush();
        }
        await sink.flush();
        await sink.close();
        sinkClosed = true;
      } finally {
        if (sink != null && !sinkClosed) {
          try {
            await sink.close();
          } catch (_) {
            // Preserve the original stream/read failure.
          }
        }
        await raf.close();
      }
      if (await ciphertextFile.length() == 0) {
        throw const FormatException('Backup ciphertext उपलब्ध नहीं है।');
      }

      plaintextFile = File(p.join(temp.path, 'restore_$attemptId.plain'));
      await _crypto.decryptFile(
        sourcePath: ciphertextFile.path,
        destinationPath: plaintextFile.path,
        keyset: keyset,
        associatedData: _streamAssociatedData(backupId),
      );
      final clearLength = await plaintextFile.length();
      if (clearLength == 0 || clearLength > _maxPayloadBytes) {
        throw const FormatException('बैकअप का खुला हुआ आकार सीमा से अधिक है।');
      }
      final decoded = jsonDecode(await plaintextFile.readAsString());
      if (decoded is! Map) {
        throw const FormatException('बैकअप payload अमान्य है।');
      }
      return _OpenedPayload(
        payload: Map<String, dynamic>.from(decoded),
        backupId: backupId,
        plaintextFile: plaintextFile,
        ciphertextFile: ciphertextFile,
        importCopy: importCopy,
      );
    } catch (_) {
      await _deleteQuietly(plaintextFile);
      await _deleteQuietly(ciphertextFile);
      await _deleteQuietly(importCopy);
      rethrow;
    }
  }

  Future<BackupInspection> _validateManifestPayload(
    Map<String, dynamic> payload, {
    required String expectedBackupId,
  }) {
    return BackupManifest.verify(
      payload: payload,
      expectedBackupId: expectedBackupId,
      maximumSchemaVersion: DatabaseHelper.schemaVersion,
    );
  }

  Future<Map<String, dynamic>> _decryptLegacyEnvelope(
    File file,
    String password,
  ) async {
    final length = await file.length();
    if (length == 0 || length > maxContainerBytes) {
      throw const FormatException('पुरानी backup फ़ाइल का आकार अमान्य है।');
    }
    final envelope = jsonDecode(await file.readAsString());
    if (envelope is! Map ||
        envelope['format'] != _format ||
        envelope['version'] != 1 ||
        envelope['kdf'] != _kdf ||
        envelope['iterations'] != _iterations ||
        envelope['cipher'] != 'AES-256-GCM') {
      throw const FormatException('पुराना backup envelope अमान्य है।');
    }
    final salt = _readBase64(envelope, 'salt');
    final nonce = _readBase64(envelope, 'nonce');
    final mac = _readBase64(envelope, 'mac');
    final cipherText = _readBase64(envelope, 'data');
    if (salt.length != 16 || nonce.length != 12 || mac.length != 16) {
      throw const FormatException('पुराने backup key parameters अमान्य हैं।');
    }
    final clearBytes = await AesGcm.with256bits().decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: await _deriveKey(password, salt),
    );
    if (clearBytes.length > _maxPayloadBytes) {
      throw const FormatException('बैकअप का खुला हुआ आकार सीमा से अधिक है।');
    }
    final decoded = jsonDecode(utf8.decode(clearBytes));
    if (decoded is! Map ||
        decoded['format'] != _format ||
        (decoded['version'] != 1 && decoded['version'] != 2) ||
        decoded['tables'] is! Map) {
      throw const FormatException('पुराना backup payload अमान्य है।');
    }
    return Map<String, dynamic>.from(decoded);
  }

  BackupInspection _legacyInspection(Map<String, dynamic> payload) {
    final tables = payload['tables'] as Map;
    List rows(String table) =>
        tables[table] is List ? tables[table] as List : const [];
    final attachmentCount = _validateLegacyAttachments(payload);
    final created = payload['createdAt'];
    return BackupInspection(
      backupId: 'legacy',
      createdAtUtc: created is String ? created : 'पुराना backup',
      schemaVersion: 0,
      formatVersion: (payload['version'] as int?) ?? 1,
      caseCount: rows('cases').length,
      hearingCount: rows('hearing_history').length,
      witnessCount: rows('witnesses').length,
      accusedCount: rows('accused').length,
      attachmentCount: attachmentCount,
      dakCount: rows('dak_records').length,
      dakBatchCount: rows('dak_intake_batches').length,
      dakDraftCount: rows('dak_intake_drafts').length,
      dakSourceCount: rows('dak_intake_sources').length,
      dakAttachmentCount: rows('dak_attachments').length,
      gdReportCount: rows('gd_reports').length,
      gdItemCount: rows('gd_report_items').length,
      taskCount: rows('pairvi_tasks').length,
      auditEventCount: rows('audit_events').length,
    );
  }

  /// Validate legacy attachment bytes before presenting a backup as verified.
  /// Restore uses the same non-empty/base64 requirements before vault staging.
  int _validateLegacyAttachments(Map<String, dynamic> payload) {
    final tables = payload['tables'];
    if (tables is! Map || tables['case_attachments'] is! List) {
      throw const FormatException(
        'पुराने backup में attachment सूची उपलब्ध नहीं है।',
      );
    }
    if (tables['dak_attachments'] != null &&
        tables['dak_attachments'] is! List) {
      throw const FormatException(
        'पुराने backup में डाक attachment सूची अमान्य है।',
      );
    }
    if (tables['dak_intake_sources'] != null &&
        tables['dak_intake_sources'] is! List) {
      throw const FormatException(
        'पुराने backup में डाक स्रोत सूची अमान्य है।',
      );
    }
    final attachments = [
      ...tables['case_attachments'] as List,
      ...?(tables['dak_attachments'] as List?),
      ...?(tables['dak_intake_sources'] as List?),
    ];
    var totalBytes = 0;
    for (final attachment in attachments) {
      if (attachment is! Map || attachment['content'] is! String) {
        throw const FormatException(
          'पुराने backup में attachment डेटा अमान्य है।',
        );
      }
      late final List<int> content;
      try {
        content = base64Decode(attachment['content'] as String);
      } on FormatException {
        throw const FormatException(
          'पुराने backup में attachment encoding अमान्य है।',
        );
      }
      if (content.isEmpty) {
        throw const FormatException(
          'पुराने backup में खाली attachment डेटा मिला।',
        );
      }
      totalBytes += content.length;
      if (totalBytes > _maxAttachmentBytes) {
        throw const FormatException(
          'पुराने backup में attachment का कुल आकार 40 MB से अधिक है।',
        );
      }
    }
    return attachments.length;
  }

  /// [newestFirst] is ordered by modification time, which can go backwards
  /// when the device clock changes. Always keep the newly verified export.
  static List<File> backupsToPrune(List<File> newestFirst, File verified, int keep) {
    if (keep < 1 || !newestFirst.any((file) => file.path == verified.path)) {
      return [];
    }
    return newestFirst.where((file) => file.path != verified.path)
        .skip(keep - 1).toList();
  }

  Future<void> _rotateBackups(File verified) async {
    final backups = await localBackups();
    final keep = await retentionCount();
    if (!await verified.exists()) {
      throw StateError('Verified backup is no longer available.');
    }
    for (final old in backupsToPrune(backups, verified, keep)) {
      await _deleteQuietly(old);
    }
  }

  Future<_HeaderInfo> _readHeader(File file) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      final magic = await raf.read(_magic.length);
      if (!_sameBytes(magic, _magic)) {
        throw const FormatException('Backup container signature अमान्य है।');
      }
      final lengthBytes = await raf.read(4);
      if (lengthBytes.length != 4) {
        throw const FormatException('Backup header अधूरा है।');
      }
      final headerLength = ByteData.sublistView(Uint8List.fromList(lengthBytes))
          .getUint32(0, Endian.big);
      if (headerLength == 0 || headerLength > _maxHeaderBytes) {
        throw const FormatException('Backup header का आकार अमान्य है।');
      }
      final headerBytes = await raf.read(headerLength);
      if (headerBytes.length != headerLength) {
        throw const FormatException('Backup header अधूरा है।');
      }
      final decoded = jsonDecode(utf8.decode(headerBytes));
      if (decoded is! Map) {
        throw const FormatException('Backup header अमान्य है।');
      }
      return _HeaderInfo(
        header: Map<String, dynamic>.from(decoded),
        payloadOffset: _magic.length + 4 + headerLength,
      );
    } finally {
      await raf.close();
    }
  }

  Future<List<int>> _readPrefix(File file, int count) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      return await raf.read(count);
    } finally {
      await raf.close();
    }
  }

  Future<SecretKey> _deriveKey(String password, List<int> salt) {
    return Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
  }

  List<int> _readBase64(Map envelope, String key) {
    final value = envelope[key];
    if (value is! String) throw FormatException('Backup field $key अमान्य है।');
    try {
      return base64Decode(value);
    } on FormatException {
      throw FormatException('Backup field $key का encoding अमान्य है।');
    }
  }

  String _readString(Map envelope, String key) {
    final value = envelope[key];
    if (value is! String || value.isEmpty) {
      throw FormatException('Backup field $key अमान्य है।');
    }
    return value;
  }

  List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }

  String _newId() =>
      _randomBytes(16)
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();

  bool _isBackupId(String value) => RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

  List<int> _wrapAssociatedData(String backupId) =>
      utf8.encode('court-pairvi:portable-backup:v2:keyset:$backupId');

  String _streamAssociatedData(String backupId) =>
      'court-pairvi:document-vault:v1:portable-backup:$backupId';

  bool _sameBytes(List<int> first, List<int> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }

  Future<void> _deleteQuietly(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // A later private-cache cleanup may retry.
    }
  }

  void _validatePassword(String password) {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
  }
}

class _HeaderInfo {
  const _HeaderInfo({required this.header, required this.payloadOffset});
  final Map<String, dynamic> header;
  final int payloadOffset;
}

class _OpenedPayload {
  const _OpenedPayload({
    required this.payload,
    required this.backupId,
    required this.plaintextFile,
    required this.ciphertextFile,
    required this.importCopy,
  });
  final Map<String, dynamic> payload;
  final String backupId;
  final File plaintextFile;
  final File ciphertextFile;
  final File importCopy;
}
