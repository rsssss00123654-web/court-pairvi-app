import 'package:flutter/services.dart';

/// Only the native encrypt/decrypt call shape is shared. Callers independently
/// own keysets, associated data, storage paths and their key lifecycle.
abstract final class TinkFileChannel {
  static Future<void> crypt(MethodChannel channel, {required bool encrypt,
    required String sourcePath, required String destinationPath,
    required String keyset, required String associatedData}) async {
    await channel.invokeMethod<void>(encrypt ? 'encryptFile' : 'decryptFile', {
      'sourcePath': sourcePath,
      'destinationPath': destinationPath,
      'keyset': keyset,
      'associatedData': associatedData,
    });
  }
}
