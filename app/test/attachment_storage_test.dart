import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/attachment_storage.dart';

void main() {
  group('AttachmentStorage.deleteManagedFile', () {
    late Directory documents;
    late Directory attachments;

    setUp(() async {
      documents = await Directory.systemTemp.createTemp('pairvi-documents-');
      attachments = Directory('${documents.path}/attachments');
      await attachments.create();
    });

    tearDown(() async {
      if (await documents.exists()) {
        await documents.delete(recursive: true);
      }
    });

    test('deletes a file inside the private attachments directory', () async {
      final file = File('${attachments.path}/photo.jpg');
      await file.writeAsBytes([1, 2, 3]);

      final deleted = await AttachmentStorage.deleteManagedFile(
        documentsDirectoryPath: documents.path,
        filePath: file.path,
      );

      expect(deleted, isTrue);
      expect(await file.exists(), isFalse);
    });

    test('does not delete a file outside the attachments directory', () async {
      final outside = File('${documents.path}/important.txt');
      await outside.writeAsString('keep this file');

      final deleted = await AttachmentStorage.deleteManagedFile(
        documentsDirectoryPath: documents.path,
        filePath: outside.path,
      );

      expect(deleted, isFalse);
      expect(await outside.readAsString(), 'keep this file');
    });

    test('does not delete a path outside the app documents directory', () async {
      final outsideDirectory =
          await Directory.systemTemp.createTemp('pairvi-outside-');
      try {
        final outside = File('${outsideDirectory.path}/important.txt');
        await outside.writeAsString('keep this file');

        final deleted = await AttachmentStorage.deleteManagedFile(
          documentsDirectoryPath: documents.path,
          filePath: outside.path,
        );

        expect(deleted, isFalse);
        expect(await outside.readAsString(), 'keep this file');
      } finally {
        await outsideDirectory.delete(recursive: true);
      }
    });

    test('a managed alias cannot delete another managed attachment', () async {
      final original = File('${attachments.path}/original.txt');
      await original.writeAsString('keep');
      final link = Link('${attachments.path}/alias.txt');
      try { await link.create(original.path); } on FileSystemException { return; }
      expect(await AttachmentStorage.deleteManagedFile(
        documentsDirectoryPath: documents.path, filePath: link.path), isFalse);
      expect(await original.readAsString(), 'keep');
    });

    test('does not follow a symlink from attachments to an outside file', () async {
      final outside = File('${documents.path}/outside.txt');
      await outside.writeAsString('keep this file');
      final link = Link('${attachments.path}/linked.txt');
      try {
        await link.create(outside.path);
      } on FileSystemException {
        return; // Symlink creation may be unavailable on a test host.
      }

      final deleted = await AttachmentStorage.deleteManagedFile(
        documentsDirectoryPath: documents.path,
        filePath: link.path,
      );

      expect(deleted, isFalse);
      expect(await outside.readAsString(), 'keep this file');
    });
  });
}
