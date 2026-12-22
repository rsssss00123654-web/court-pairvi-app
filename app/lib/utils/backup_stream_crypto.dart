import 'package:flutter/services.dart';
import 'tink_file_channel.dart';

/// Vetted native Google Tink Streaming AEAD bridge used only for portable
/// backup payload streams. The per-backup keyset is never persisted: it is
/// wrapped by the user's passphrase before it leaves this operation.
abstract interface class BackupStreamingCrypto {
  Future<String> createKeyset();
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
}

class MethodChannelBackupStreamingCrypto implements BackupStreamingCrypto {
  MethodChannelBackupStreamingCrypto({MethodChannel? channel})
      : _channel = channel ??
            const MethodChannel('com.pairvi.register/document_vault');

  final MethodChannel _channel;

  @override
  Future<String> createKeyset() async {
    final keyset = await _channel.invokeMethod<String>('createKeyset');
    if (keyset == null || keyset.trim().isEmpty) {
      throw StateError('Portable backup encryption key could not be created.');
    }
    return keyset;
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
}
