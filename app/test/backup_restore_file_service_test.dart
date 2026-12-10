import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/backup_restore_file_service.dart';
import 'package:court_pairvi_register/utils/portable_backup_service.dart';

void main() {
  late Directory temporaryDirectory;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('pairvi-restore-test-');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('stages a picker stream without materializing all bytes', () async {
    final picked = PlatformFile(
      name: 'encrypted-backup',
      size: 6,
      readStream: Stream<List<int>>.fromIterable([
        [1, 2],
        [3, 4, 5],
        [6],
      ]),
    );

    final staged = await BackupRestoreFileService(
      temporaryDirectory: temporaryDirectory,
      maxBytes: 10,
    ).stage(picked);

    expect(await staged.readAsBytes(), [1, 2, 3, 4, 5, 6]);
    expect(staged.parent.path, temporaryDirectory.path);
  });

  test('rejects a provider-reported oversized file before opening its stream', () async {
    var streamOpened = false;
    final picked = PlatformFile(
      name: 'large-backup',
      size: 11,
      readStream: Stream<List<int>>.multi((controller) {
        streamOpened = true;
        controller.add(List<int>.filled(11, 1));
        controller.close();
      }),
    );

    await expectLater(
      BackupRestoreFileService(
        temporaryDirectory: temporaryDirectory,
        maxBytes: 10,
      ).stage(picked),
      throwsFormatException,
    );
    expect(streamOpened, isFalse);
    expect(await temporaryDirectory.list().isEmpty, isTrue);
  });

  test('enforces the limit while streaming and removes partial output', () async {
    final picked = PlatformFile(
      name: 'growing-backup',
      size: 6,
      readStream: Stream<List<int>>.fromIterable([
        [1, 2, 3],
        [4, 5, 6],
      ]),
    );

    await expectLater(
      BackupRestoreFileService(
        temporaryDirectory: temporaryDirectory,
        maxBytes: 5,
      ).stage(picked),
      throwsFormatException,
    );
    expect(await temporaryDirectory.list().isEmpty, isTrue);
  });

  test('uses a filesystem path when the picker cannot provide a stream', () async {
    final source = File('${temporaryDirectory.path}/provider-file.pairvi');
    await source.writeAsBytes([9, 8, 7], flush: true);
    final picked = PlatformFile(
      name: 'provider-file',
      size: 3,
      path: source.path,
    );

    final staged = await BackupRestoreFileService(
      temporaryDirectory: temporaryDirectory,
      maxBytes: 10,
    ).stage(picked);

    expect(staged.path, isNot(source.path));
    expect(await staged.readAsBytes(), [9, 8, 7]);
  });

  test('rejects truncated streams and removes staged output', () async {
    final picked = PlatformFile(
      name: 'truncated-backup',
      size: 5,
      readStream: Stream<List<int>>.value([1, 2, 3]),
    );

    await expectLater(
      BackupRestoreFileService(
        temporaryDirectory: temporaryDirectory,
        maxBytes: 10,
      ).stage(picked),
      throwsFormatException,
    );
    expect(await temporaryDirectory.list().isEmpty, isTrue);
  });

  test('rejects empty backup files', () async {
    final picked = PlatformFile(
      name: 'empty-backup',
      size: 0,
      readStream: const Stream<List<int>>.empty(),
    );

    await expectLater(
      BackupRestoreFileService(
        temporaryDirectory: temporaryDirectory,
        maxBytes: 10,
      ).stage(picked),
      throwsFormatException,
    );
    expect(await temporaryDirectory.list().isEmpty, isTrue);
  });
  test('startup cleanup removes interrupted staged restore files immediately', () async {
    final supportDirectory = Directory('${temporaryDirectory.path}/support');
    final cacheDirectory = Directory('${temporaryDirectory.path}/cache');
    await supportDirectory.create(recursive: true);
    await cacheDirectory.create(recursive: true);
    final interrupted = File('${cacheDirectory.path}/pairvi_restore_interrupted.pairvi');
    await interrupted.writeAsBytes([1, 2, 3], flush: true);
    final unrelated = File('${cacheDirectory.path}/user-document.bin');
    await unrelated.writeAsBytes([4, 5, 6], flush: true);

    final service = PortableBackupService(
      supportDirectory: supportDirectory,
      temporaryDirectory: cacheDirectory,
    );
    await service.cleanupTemporaryFiles();

    expect(await interrupted.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
  });

}
