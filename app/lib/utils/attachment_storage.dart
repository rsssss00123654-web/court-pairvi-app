import 'dart:io';

import 'package:path/path.dart' as p;

/// Restricts destructive attachment operations to the app's private folder.
class AttachmentStorage {
  AttachmentStorage._();

  static Future<bool> deleteManagedFile({
    required String documentsDirectoryPath,
    required String filePath,
  }) async {
    try {
      final documents = Directory(documentsDirectoryPath);
      final attachments = Directory(p.join(documents.path, 'attachments'));
      final file = File(filePath);
      if (!await documents.exists() ||
          !await attachments.exists() ||
          !await file.exists()) {
        return false;
      }

      // Check the supplied path before resolving links, so a path outside the
      // managed folder cannot target a managed file through an alias.
      final lexicalRoot = p.normalize(p.absolute(attachments.path));
      final lexicalFile = p.normalize(p.absolute(file.path));
      if (!p.isWithin(lexicalRoot, lexicalFile)) return false;

      // Resolve symlinks as well: a file inside attachments may point outside.
      final documentsReal = await documents.resolveSymbolicLinks();
      final attachmentsReal = await attachments.resolveSymbolicLinks();
      if (!p.isWithin(documentsReal, attachmentsReal)) return false;
      final fileReal = await file.resolveSymbolicLinks();
      if (!p.isWithin(attachmentsReal, fileReal) ||
          p.relative(fileReal, from: attachmentsReal) !=
              p.relative(lexicalFile, from: lexicalRoot) ||
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) return false;

      await File(fileReal).delete();
      return true;
    } on FileSystemException {
      return false;
    } on ArgumentError {
      return false;
    }
  }
}
