import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:court_pairvi_register/utils/backup_manifest.dart';
import 'package:court_pairvi_register/utils/backup_stream_crypto.dart';
import 'package:court_pairvi_register/utils/portable_backup_service.dart';

class _CopyOnlyStreamingCrypto implements BackupStreamingCrypto {
  final decryptedPaths = <String>[];
  @override
  Future<String> createKeyset() async => 'synthetic-test-keyset';

  @override
  Future<void> encryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  }) async {
    await File(sourcePath).copy(destinationPath);
  }

  @override
  Future<void> decryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  }) async {
    decryptedPaths.add(destinationPath);
    await File(sourcePath).copy(destinationPath);
  }
}

void main() {
  const backupId = '0123456789abcdef0123456789abcdef';

  Future<Map<String, dynamic>> fixture() async {
    final tables = <String, dynamic>{
      for (final name in BackupManifest.tableNames)
        name: <Map<String, dynamic>>[
          if (!name.startsWith('dak_') && !name.startsWith('gd_'))
          name == 'case_attachments'
              ? {
                  'id': 1,
                  'label': 'synthetic-$name',
                  'content': base64Encode([1, 2, 3]),
                }
              : {'id': 1, 'label': 'synthetic-$name'},
        ],
    };
    final payload = <String, dynamic>{
      'format': 'court-pairvi-encrypted-backup',
      'version': 3,
      'backupId': backupId,
      'schemaVersion': 1,
      'createdAt': '2026-12-09T00:00:00.000Z',
      'auditKey': 'synthetic-only-test-key',
      'tables': tables,
    };
    payload['manifest'] = await BackupManifest.create(
      payload: payload,
      backupId: backupId,
      schemaVersion: 1,
    );
    return payload;
  }

  test('manifest round-trips all required table counts and hashes', () async {
    final payload = await fixture();
    final inspection = await BackupManifest.verify(
      payload: payload,
      expectedBackupId: backupId,
      maximumSchemaVersion: 14,
    );

    expect(inspection.formatVersion, 3);
    expect(inspection.schemaVersion, 1);
    expect(inspection.caseCount, 1);
    expect(inspection.hearingCount, 1);
    expect(inspection.attachmentCount, 1);
    expect(inspection.auditEventCount, 1);
  });

  test('CP-017 legacy raw learning field accepts the full learner size bound', () async {
    final payload = await fixture();
    payload['portableSettings'] = {'dakParserRules': ' ' * 16410};
    await BackupManifest.verify(payload: payload, expectedBackupId: backupId,
        maximumSchemaVersion: 21);
    payload['portableSettings'] = {'dakParserRules': ' ' * 64001};
    await expectLater(BackupManifest.verify(payload: payload,
        expectedBackupId: backupId, maximumSchemaVersion: 21),
        throwsA(isA<FormatException>()));
  });

  test('manifest rejects modified table data', () async {
    final payload = await fixture();
    (payload['tables'] as Map)['cases'] = [
      {'id': 1, 'label': 'tampered'},
    ];

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest rejects missing and unknown logical entries', () async {
    final payload = await fixture();
    (payload['tables'] as Map).remove('witnesses');

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );

    final unknownPayload = await fixture();
    (unknownPayload['tables'] as Map)['unexpected_table'] = <dynamic>[];
    await expectLater(
      BackupManifest.verify(
        payload: unknownPayload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest rejects empty attachment content even with a matching hash', () async {
    final payload = await fixture();
    final attachmentRows =
        (payload['tables'] as Map)['case_attachments'] as List;
    (attachmentRows.first as Map)['content'] = base64Encode(<int>[]);

    // Rebuild the manifest so the test proves the empty-content rule itself,
    // rather than merely detecting a table hash mismatch.
    payload['manifest'] = await BackupManifest.create(
      payload: payload,
      backupId: backupId,
      schemaVersion: 1,
    );

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest rejects malformed attachment content', () async {
    final payload = await fixture();
    final attachmentRows =
        (payload['tables'] as Map)['case_attachments'] as List;
    (attachmentRows.first as Map)['content'] = 'not-base64!';

    payload['manifest'] = await BackupManifest.create(
      payload: payload,
      backupId: backupId,
      schemaVersion: 1,
    );

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest enforces the cumulative attachment size limit', () async {
    final payload = await fixture();
    final attachmentRows =
        (payload['tables'] as Map)['case_attachments'] as List;
    attachmentRows.add({
      'id': 2,
      'label': 'synthetic-second-attachment',
      'content': base64Encode([4, 5, 6]),
    });
    payload['manifest'] = await BackupManifest.create(
      payload: payload,
      backupId: backupId,
      schemaVersion: 1,
    );

    // Two valid 3-byte attachments are accepted at the exact 6-byte limit.
    final atLimit = await BackupManifest.verify(
      payload: payload,
      expectedBackupId: backupId,
      maximumSchemaVersion: 14,
      maximumAttachmentBytes: 6,
    );
    expect(atLimit.attachmentCount, 2);

    // The same authenticated manifest is rejected when the aggregate limit
    // is one byte lower, before a verified preview can be returned.
    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
        maximumAttachmentBytes: 5,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest rejects future schema versions and wrong backup IDs', () async {
    final payload = await fixture();
    payload['schemaVersion'] = 99;
    (payload['manifest'] as Map)['schema_version'] = 99;

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );

    final wrongIdPayload = await fixture();
    await expectLater(
      BackupManifest.verify(
        payload: wrongIdPayload,
        expectedBackupId: 'ffffffffffffffffffffffffffffffff',
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('legacy backup inspection validates attachments before verified preview', () async {
    const password = 'synthetic-legacy-backup-password';
    final salt = List<int>.filled(16, 5);
    final wrappingKey = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 600000,
      bits: 256,
    ).deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final support = await Directory.systemTemp.createTemp('pairvi-legacy-support-');
    final temporary = await Directory.systemTemp.createTemp('pairvi-legacy-cache-');
    final outside = await Directory.systemTemp.createTemp('pairvi-legacy-input-');
    try {
      Future<File> createLegacyBackup({
        required String fileName,
        required String encodedContent,
        required int nonceSeed,
      }) async {
        final tables = <String, dynamic>{
          for (final table in BackupManifest.tableNames)
            table: table == 'case_attachments'
                ? <Map<String, dynamic>>[
                    {
                      'id': 1,
                      'case_id': 1,
                      'file_name': 'synthetic.jpg',
                      'file_type': 'image',
                      'content': encodedContent,
                    },
                  ]
                : <Map<String, dynamic>>[],
        };
        final payload = <String, dynamic>{
          'format': 'court-pairvi-encrypted-backup',
          'version': 2,
          'createdAt': '2026-12-09T00:00:00.000Z',
          'auditKey': 'synthetic-legacy-audit-key',
          'tables': tables,
        };
        final box = await AesGcm.with256bits().encrypt(
          utf8.encode(jsonEncode(payload)),
          secretKey: wrappingKey,
          nonce: List<int>.generate(12, (index) => nonceSeed + index),
        );
        final file = File(p.join(outside.path, fileName));
        await file.writeAsString(jsonEncode({
          'format': 'court-pairvi-encrypted-backup',
          'version': 1,
          'kdf': 'PBKDF2-HMAC-SHA256',
          'iterations': 600000,
          'cipher': 'AES-256-GCM',
          'salt': base64Encode(salt),
          'nonce': base64Encode(box.nonce),
          'mac': base64Encode(box.mac.bytes),
          'data': base64Encode(box.cipherText),
        }));
        return file;
      }

      final service = PortableBackupService(
        crypto: _CopyOnlyStreamingCrypto(),
        supportDirectory: support,
        temporaryDirectory: temporary,
      );

      final validBackup = await createLegacyBackup(
        fileName: 'legacy-valid.pairvi',
        encodedContent: base64Encode([1, 2, 3]),
        nonceSeed: 1,
      );
      final validInspection = await service.inspect(validBackup, password);
      expect(validInspection.formatVersion, 2);
      expect(validInspection.attachmentCount, 1);

      final emptyAttachmentBackup = await createLegacyBackup(
        fileName: 'legacy-empty-attachment.pairvi',
        encodedContent: '',
        nonceSeed: 20,
      );
      await expectLater(
        service.inspect(emptyAttachmentBackup, password),
        throwsA(isA<FormatException>()),
      );

      final malformedAttachmentBackup = await createLegacyBackup(
        fileName: 'legacy-malformed-attachment.pairvi',
        encodedContent: 'not-base64!',
        nonceSeed: 40,
      );
      await expectLater(
        service.inspect(malformedAttachmentBackup, password),
        throwsA(isA<FormatException>()),
      );
    } finally {
      await support.delete(recursive: true);
      await temporary.delete(recursive: true);
      await outside.delete(recursive: true);
    }
  });

  test('streamed container inspection authenticates wrapped key and manifest', () async {
    const password = 'synthetic-backup-password-123';
    final support = await Directory.systemTemp.createTemp('pairvi-support-test-');
    final temporary = await Directory.systemTemp.createTemp('pairvi-cache-test-');
    final outside = await Directory.systemTemp.createTemp('pairvi-import-test-');
    try {
      final payload = await fixture();
      final plain = File(p.join(support.path, 'payload.json'));
      await plain.writeAsString(jsonEncode(payload));

      const magic = [0x43, 0x50, 0x41, 0x49, 0x52, 0x56, 0x32, 0x0a];
      final salt = List<int>.filled(16, 9);
      final nonce = List<int>.filled(12, 7);
      final wrappingKey = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 600000,
        bits: 256,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(password)),
        nonce: salt,
      );
      const aadPrefix = 'court-pairvi:portable-backup:v2:keyset:';
      final wrapped = await AesGcm.with256bits().encrypt(
        utf8.encode('synthetic-test-keyset'),
        secretKey: wrappingKey,
        nonce: nonce,
        aad: utf8.encode(aadPrefix + backupId),
      );
      final header = utf8.encode(jsonEncode({
        'format': 'court-pairvi-encrypted-backup',
        'version': 2,
        'kdf': 'PBKDF2-HMAC-SHA256',
        'iterations': 600000,
        'cipher': 'TINK-AES128-GCM-HKDF-1MB',
        'backupId': backupId,
        'salt': base64Encode(salt),
        'wrapNonce': base64Encode(wrapped.nonce),
        'wrapMac': base64Encode(wrapped.mac.bytes),
        'wrappedKeyset': base64Encode(wrapped.cipherText),
      }));
      final container = File(p.join(outside.path, 'valid.pairvi'));
      final sink = container.openWrite();
      sink.add(magic);
      final headerLength = ByteData(4)..setUint32(0, header.length, Endian.big);
      sink.add(headerLength.buffer.asUint8List());
      sink.add(header);
      await sink.addStream(plain.openRead());
      await sink.flush();
      await sink.close();

      final crypto = _CopyOnlyStreamingCrypto();
      final service = PortableBackupService(
        crypto: crypto,
        supportDirectory: support,
        temporaryDirectory: temporary,
      );
      final inspections = await Future.wait([
        service.inspect(container, password),
        service.inspect(container, password),
      ]);
      expect(crypto.decryptedPaths.toSet(), hasLength(2));
      for (final path in crypto.decryptedPaths) {
        expect(await File(path).exists(), isFalse);
      }
      final inspection = inspections.first;
      expect(inspection.caseCount, 1);
      expect(inspection.backupId, backupId);

      await expectLater(
        service.inspect(container, 'incorrect-password-000'),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );

      final truncated = File(p.join(outside.path, 'truncated.pairvi'));
      await truncated.writeAsBytes(magic);
      await expectLater(
        service.inspect(truncated, password),
        throwsA(isA<FormatException>()),
      );
    } finally {
      await support.delete(recursive: true);
      await temporary.delete(recursive: true);
      await outside.delete(recursive: true);
    }
  });

  test('temporary cleanup removes only stale service-owned files', () async {
    final support = await Directory.systemTemp.createTemp('pairvi-cleanup-support-');
    final temporary = await Directory.systemTemp.createTemp('pairvi-cleanup-cache-');
    try {
      final work = Directory(p.join(support.path, 'court_pairvi_backup_work'));
      final retained = Directory(p.join(support.path, 'court_pairvi_backups'));
      await work.create(recursive: true);
      await retained.create(recursive: true);

      final exportTemp = File(p.join(work.path, 'export_interrupted.plain'));
      final importTemp = File(p.join(work.path, 'import_interrupted.tink'));
      final unrelated = File(p.join(work.path, 'notes.txt'));
      final localBackup = File(p.join(retained.path, 'court-pairvi-kept.pairvi'));
      final stagedBackup = File(p.join(retained.path, '.staging_interrupted.pairvi'));
      final restoreTemp = File(p.join(temporary.path, 'restore_stale.plain'));
      final legacyTemp = File(p.join(temporary.path, 'court-pairvi-stale.pairvi'));
      final payloadTemp = File(p.join(temporary.path, 'pairvi_payload_stale.json'));
      final tableTemp = Directory(p.join(temporary.path, 'pairvi_tables_stale'));
      final userFile = File(p.join(temporary.path, 'keep.txt'));

      await tableTemp.create(recursive: true);
      await File(p.join(tableTemp.path, 'cases.json')).writeAsString('synthetic');
      for (final file in [
        exportTemp,
        importTemp,
        unrelated,
        localBackup,
        stagedBackup,
        restoreTemp,
        legacyTemp,
        payloadTemp,
        userFile,
      ]) {
        await file.writeAsString('synthetic');
      }

      final service = PortableBackupService(
        crypto: _CopyOnlyStreamingCrypto(),
        supportDirectory: support,
        temporaryDirectory: temporary,
      );
      expect((await service.localBackups()).length, 1);
      await service.cleanupTemporaryFiles(olderThan: Duration.zero);

      expect(await exportTemp.exists(), isFalse);
      expect(await importTemp.exists(), isFalse);
      expect(await restoreTemp.exists(), isFalse);
      expect(await legacyTemp.exists(), isFalse);
      expect(await payloadTemp.exists(), isFalse);
      expect(await tableTemp.exists(), isFalse);
      expect(await unrelated.exists(), isTrue);
      expect(await localBackup.exists(), isTrue);
      expect(await stagedBackup.exists(), isFalse);
      expect(await userFile.exists(), isTrue);
    } finally {
      await support.delete(recursive: true);
      await temporary.delete(recursive: true);
    }
  });
}
