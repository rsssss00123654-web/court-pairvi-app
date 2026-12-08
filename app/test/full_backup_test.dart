import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/full_backup.dart';

void main() {
  group('FullBackup password validation', () {
    test('export rejects passwords shorter than 12 characters', () async {
      await expectLater(
        FullBackup.export('short'),
        throwsArgumentError,
      );
    });

    test('restore rejects short passwords before reading a file', () async {
      await expectLater(
        FullBackup.restore(
          // This path is intentionally absent: password validation must run first.
          File('/path/that/does/not/exist.pairvi'),
          'short',
        ),
        throwsArgumentError,
      );
    });
    test('restore rejects malformed encoded ciphertext before database access', () async {
      final directory = await Directory.systemTemp.createTemp('pairvi-backup-test-');
      try {
        final file = File('${directory.path}/tampered.pairvi');
        await file.writeAsString(jsonEncode({
          'format': 'court-pairvi-encrypted-backup',
          'version': 1,
          'kdf': 'PBKDF2-HMAC-SHA256',
          'iterations': 600000,
          'cipher': 'AES-256-GCM',
          'salt': base64Encode(List<int>.filled(16, 1)),
          'nonce': base64Encode(List<int>.filled(12, 2)),
          'mac': base64Encode(List<int>.filled(16, 3)),
          'data': '%%%not-base64%%%',
        }));

        await expectLater(
          FullBackup.restore(file, 'a-strong-test-password'),
          throwsA(isA<FormatException>()),
        );
      } finally {
        await directory.delete(recursive: true);
      }
    });

    test('restore rejects an unsupported backup envelope before database access', () async {
      final directory = await Directory.systemTemp.createTemp('pairvi-backup-test-');
      try {
        final file = File('${directory.path}/unsupported.pairvi');
        await file.writeAsString(jsonEncode({
          'format': 'court-pairvi-encrypted-backup',
          'version': 99,
          'kdf': 'PBKDF2-HMAC-SHA256',
          'iterations': 600000,
          'cipher': 'AES-256-GCM',
          'salt': base64Encode(List<int>.filled(16, 1)),
          'nonce': base64Encode(List<int>.filled(12, 2)),
          'mac': base64Encode(List<int>.filled(16, 3)),
          'data': base64Encode([4, 5, 6]),
        }));

        await expectLater(
          FullBackup.restore(file, 'a-strong-test-password'),
          throwsA(isA<FormatException>()),
        );
      } finally {
        await directory.delete(recursive: true);
      }
    });
  });
}
