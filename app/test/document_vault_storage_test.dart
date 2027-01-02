import 'package:court_pairvi_register/services/register_profile.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/document_vault_storage.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';

class _MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};
  int writeCount = 0;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    writeCount++;
    values[key] = value;
  }
}

class _FakeVaultCryptoBridge implements VaultCryptoBridge {
  int createKeysetCount = 0;
  int validateKeysetCount = 0;
  bool rejectKeyset = false;
  String? lastAssociatedData;

  @override
  Future<String> createKeyset() async {
    createKeysetCount++;
    return 'test-keyset';
  }

  @override
  Future<void> validateKeyset(String keyset) async {
    validateKeysetCount++;
    if (rejectKeyset) {
      throw const FormatException('Invalid fake Tink keyset.');
    }
  }

  @override
  Future<void> encryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  }) async {
    lastAssociatedData = associatedData;
    final source = await File(sourcePath).readAsBytes();
    await File(destinationPath).writeAsBytes([0xC7, ...source], flush: true);
  }

  @override
  Future<void> decryptFile({
    required String sourcePath,
    required String destinationPath,
    required String keyset,
    required String associatedData,
  }) async {
    lastAssociatedData = associatedData;
    final encrypted = await File(sourcePath).readAsBytes();
    if (encrypted.isEmpty || encrypted.first != 0xC7) {
      throw const FormatException('Invalid fake ciphertext.');
    }
    await File(destinationPath).writeAsBytes(encrypted.sublist(1), flush: true);
  }

  @override
  Future<void> verifyFile({
    required String sourcePath,
    required String keyset,
    required String associatedData,
  }) async {
    lastAssociatedData = associatedData;
    final encrypted = await File(sourcePath).readAsBytes();
    if (encrypted.isEmpty || encrypted.first != 0xC7) {
      throw const FormatException('Invalid fake ciphertext.');
    }
  }
}

void main() {
  group('VaultKeysetManager', () {
    test('creates a keyset once and reuses the protected stored value', () async {
      final store = _MemorySecureValueStore();
      var generationCount = 0;
      final manager = VaultKeysetManager(
        store: store,
        hasVaultArtifacts: () async => false,
        generateKeyset: () async {
          generationCount++;
          return 'protected-test-keyset';
        },
      );

      final first = await manager.loadOrCreate();
      final second = await manager.loadOrCreate();

      expect(first, 'protected-test-keyset');
      expect(second, first);
      expect(generationCount, 1);
      expect(store.writeCount, 1);
    });

    test('refuses to rotate a missing keyset when vault files exist', () async {
      final store = _MemorySecureValueStore();
      var generationCount = 0;
      final manager = VaultKeysetManager(
        store: store,
        hasVaultArtifacts: () async => true,
        generateKeyset: () async {
          generationCount++;
          return 'replacement-keyset';
        },
      );

      await expectLater(
        manager.loadOrCreate(),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('existing encrypted files were preserved'),
        )),
      );

      expect(generationCount, 0);
      expect(store.values, isEmpty);
      expect(store.writeCount, 0);
    });

    test('does not accept an empty stored keyset as a new key', () async {
      final store = _MemorySecureValueStore()
        ..values[VaultKeysetManager.storageKey] = ' ';
      final manager = VaultKeysetManager(
        store: store,
        hasVaultArtifacts: () async => false,
        generateKeyset: () async => 'replacement-keyset',
      );

      await expectLater(manager.loadOrCreate(), throwsStateError);
      expect(store.writeCount, 0);
      expect(store.values[VaultKeysetManager.storageKey], ' ');
    });
  });

  group('DocumentVaultStorage staging contract', () {
    late Directory root;
    late Directory temporary;
    late Directory sourceDirectory;
    late _MemorySecureValueStore store;
    late _FakeVaultCryptoBridge bridge;
    late DocumentVaultStorage vault;

    setUp(() async {
      final base = await Directory.systemTemp.createTemp('pairvi-vault-test-');
      root = Directory('${base.path}/vault');
      temporary = Directory('${base.path}/temporary');
      sourceDirectory = Directory('${base.path}/source');
      await root.create();
      await temporary.create();
      await sourceDirectory.create();
      store = _MemorySecureValueStore();
      bridge = _FakeVaultCryptoBridge();
      vault = DocumentVaultStorage(
        vaultDirectory: root,
        temporaryDirectory: temporary,
        secureStore: store,
        cryptoBridge: bridge,
      );
    });

    tearDown(() async {
      final base = root.parent;
      if (await base.exists()) await base.delete(recursive: true);
    });

    test('uses an opaque name and creates a disposable decrypted preview', () async {
      final source = File('${sourceDirectory.path}/court-order.pdf');
      await source.writeAsBytes([1, 2, 3, 4]);

      final stored = await vault.encryptFile(source.path);
      expect(stored.filePath, startsWith(root.path));
      expect(stored.filePath, endsWith('.cpv'));
      expect(stored.filePath, isNot(contains('court-order')));
      expect(await File(stored.filePath).exists(), isTrue);
      expect(await source.exists(), isTrue);
      expect(
        bridge.lastAssociatedData,
        'court-pairvi:document-vault:v1:${stored.id}',
      );

      final preview = await vault.decryptToTemporaryFile(
        vaultPath: stored.filePath,
        originalFileName: 'court-order.pdf',
      );
      expect(preview.file.path, startsWith(temporary.path));
      expect(preview.file.path, endsWith('.pdf'));
      expect(await preview.file.readAsBytes(), [1, 2, 3, 4]);

      await preview.dispose();
      expect(await preview.file.exists(), isFalse);
    });

    test('health availability authenticates ciphertext without staging plaintext', () async {
      final source = File('${sourceDirectory.path}/auth-check.pdf');
      await source.writeAsBytes([9, 8, 7, 6]);
      final stored = await vault.encryptFile(source.path);

      expect(await vault.isAvailableVaultFile(stored.filePath), isTrue);
      final previewDirectory = Directory(
        '${temporary.path}/court_pairvi_vault_previews',
      );
      expect(await previewDirectory.exists(), isFalse);

      // The fake authenticated bridge rejects this corrupted ciphertext. This
      // mirrors Tink's authenticated stream failure for truncated/tampered data.
      await File(stored.filePath).writeAsBytes([0x00, 1, 2, 3], flush: true);
      expect(await vault.isAvailableVaultFile(stored.filePath), isFalse);
      expect(await previewDirectory.exists(), isFalse);
    });

    test('health availability rejects missing and out-of-vault files', () async {
      expect(
        await vault.isAvailableVaultFile('${root.path}/v_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.cpv'),
        isFalse,
      );
      final outside = File('${sourceDirectory.path}/outside.cpv');
      await outside.writeAsBytes([0xC7, 1, 2]);
      expect(await vault.isAvailableVaultFile(outside.path), isFalse);
    });

    test('vault aliases cannot redirect health checks or deletion to another attachment', () async {
      final stored = await vault.encryptBytes([1, 2, 3], fileExtension: '.pdf');
      final differentId = stored.id == 'a' * 32 ? 'b' * 32 : 'a' * 32;
      final alias = Link(await vault.finalPathFor(differentId));
      final outsideAlias = Link('${sourceDirectory.path}/v_${stored.id}.cpv');
      try {
        await alias.create(stored.filePath);
        await outsideAlias.create(stored.filePath);
      } on FileSystemException {
        return;
      }
      for (final link in [alias, outsideAlias]) {
        expect(await vault.isAvailableVaultFile(link.path), isFalse);
        await expectLater(vault.deleteEncryptedFile(link.path), throwsA(isA<FileSystemException>()));
      }
      expect(await vault.isAvailableVaultFile(stored.filePath), isTrue);
    });

    test('encryptBytes removes temporary plaintext after committing ciphertext', () async {
      final stored = await vault.encryptBytes([8, 7, 6, 5], fileExtension: '.pdf');
      expect(await File(stored.filePath).exists(), isTrue);

      final previewDirectory = Directory(
        '${temporary.path}/court_pairvi_vault_previews',
      );
      final remaining = await previewDirectory
          .list()
          .where((entity) => entity is File)
          .toList();
      expect(remaining, isEmpty);
    });

    test('candidate initialization does not delete the active register preview', () async {
      final previewFolder = await Directory(
        '${temporary.path}/court_pairvi_vault_previews').create(recursive: true);
      final activePreview = await File('${previewFolder.path}/preview_active.pdf')
          .writeAsBytes([1, 2, 3]);
      await RegisterProfile.run(RegisterProfile.newId(), () => vault.initialize());
      expect(await activePreview.readAsBytes(), [1, 2, 3]);
    });

    test('startup preserves interrupted staging for database reconciliation', () async {
      store.values[VaultKeysetManager.storageKey] = 'existing-test-keyset';
      final opaque = 'a' * 32;
      final committed = File('${root.path}/v_$opaque.cpv');
      await committed.writeAsBytes([1]);
      final staging = Directory('${root.path}/.staging');
      await staging.create();
      final pending = File('${staging.path}/interrupted.pending');
      await pending.writeAsBytes([2]);

      await vault.initialize();

      expect(await committed.exists(), isTrue);
      expect(await pending.exists(), isTrue);
    });

    test('promotes an interrupted authenticated staging file idempotently', () async {
      store.values[VaultKeysetManager.storageKey] = 'existing-test-keyset';
      final id = 'b' * 32;
      final staged = File(await vault.stagingPathFor(id));
      await staged.parent.create(recursive: true);
      await staged.writeAsBytes([0xC7, 3, 4, 5], flush: true);

      expect(await vault.promoteStagedFile(id), isTrue);
      final finalFile = File(await vault.finalPathFor(id));
      expect(await finalFile.exists(), isTrue);
      expect(await finalFile.readAsBytes(), [0xC7, 3, 4, 5]);
      expect(await staged.exists(), isFalse);
      expect(await vault.promoteStagedFile(id), isTrue);
      expect(await vault.isAvailableVaultFile(finalFile.path), isTrue);
    });

    test('refuses to overwrite when both staged and final vault files exist', () async {
      final id = 'c' * 32;
      final staged = File(await vault.stagingPathFor(id));
      final finalFile = File(await vault.finalPathFor(id));
      await staged.parent.create(recursive: true);
      await staged.writeAsBytes([0xC7, 1]);
      await finalFile.writeAsBytes([0xC7, 2]);

      await expectLater(vault.promoteStagedFile(id), throwsStateError);
      expect(await staged.readAsBytes(), [0xC7, 1]);
      expect(await finalFile.readAsBytes(), [0xC7, 2]);
    });

    test('deletes only ID-derived staging and final vault artifacts', () async {
      final id = 'd' * 32;
      final staged = File(await vault.stagingPathFor(id));
      final finalFile = File(await vault.finalPathFor(id));
      await staged.parent.create(recursive: true);
      await staged.writeAsBytes([0xC7, 1]);
      await finalFile.writeAsBytes([0xC7, 2]);

      await vault.deleteVaultArtifacts(id);
      expect(await staged.exists(), isFalse);
      expect(await finalFile.exists(), isFalse);
    });

    test('startup preserves staging artifacts when a non-empty keyset is malformed', () async {
      store.values[VaultKeysetManager.storageKey] = 'malformed-but-non-empty';
      bridge.rejectKeyset = true;
      final staging = Directory('${root.path}/.staging');
      await staging.create();
      final pending = File('${staging.path}/possibly-complete.pending');
      await pending.writeAsBytes([0xC7, 1, 2, 3]);
      final previewDirectory = Directory('${temporary.path}/court_pairvi_vault_previews');
      await previewDirectory.create(recursive: true);
      final stalePreview = File('${previewDirectory.path}/preview_stale.pdf');
      await stalePreview.writeAsBytes([1, 2, 3]);

      await expectLater(
        vault.initialize(),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('keyset is invalid'),
        )),
      );

      expect(bridge.validateKeysetCount, 1);
      expect(await pending.exists(), isTrue);
      expect(await stalePreview.exists(), isFalse);
    });

    test('startup blocks when committed vault files exist but protected keyset is missing', () async {
      final id = 'e' * 32;
      final committed = File('${root.path}/v_$id.cpv');
      await committed.writeAsBytes([0xC7, 1, 2, 3], flush: true);

      await expectLater(
        vault.initialize(),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('keyset is missing'),
        )),
      );

      expect(bridge.createKeysetCount, 0);
      expect(await committed.exists(), isTrue);
      expect(store.values, isEmpty);
    });

    test('startup preserves staging artifacts when protected keyset is missing', () async {
      final staging = Directory('${root.path}/.staging');
      await staging.create();
      final pending = File('${staging.path}/possibly-complete.pending');
      await pending.writeAsBytes([0xC7, 1, 2, 3]);

      await vault.initialize();

      expect(await pending.exists(), isTrue);
      final source = File('${sourceDirectory.path}/new.pdf');
      await source.writeAsBytes([4, 5, 6]);
      await expectLater(
        vault.encryptFile(source.path),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('existing encrypted files were preserved'),
        )),
      );
      expect(bridge.createKeysetCount, 0);
      expect(await pending.exists(), isTrue);
    });

    test('rejects arbitrary paths outside the vault', () async {
      final outside = File('${sourceDirectory.path}/not-a-vault-file.cpv');
      await outside.writeAsBytes([1]);

      await expectLater(
        vault.decryptToTemporaryFile(
          vaultPath: outside.path,
          originalFileName: 'evidence.pdf',
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });
}