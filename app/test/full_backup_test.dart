import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';
import 'package:court_pairvi_register/utils/full_backup.dart';

void main() {
  test('restore rejects non-positive and duplicate row IDs before database I/O', () async {
    Map<String, dynamic> payload(List<Map<String, dynamic>> witnesses) => {
      'format': 'court-pairvi-encrypted-backup', 'version': 1,
      'tables': {
        'cases': [{'id': 1}], 'hearing_history': [], 'accused': [],
        'case_attachments': [], 'witnesses': witnesses,
      },
    };
    await expectLater(FullBackup.restorePayload(payload([{'id': 0, 'case_id': 1}])),
        throwsFormatException);
    await expectLater(FullBackup.restorePayload(payload([
      {'id': 1, 'case_id': 1}, {'id': 1, 'case_id': 1},
    ])), throwsFormatException);
  });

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

    test('restore rejects a wrong password using authenticated AES-GCM data', () async {
      const password = 'correct-test-password-123';
      final salt = List<int>.generate(16, (index) => index + 1);
      final key = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 600000,
        bits: 256,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(password)),
        nonce: salt,
      );
      final box = await AesGcm.with256bits().encrypt(
        utf8.encode(jsonEncode({
          'format': 'court-pairvi-encrypted-backup',
          'version': 2,
          'auditKey': 'test-key',
          'tables': <String, dynamic>{},
        })),
        secretKey: key,
      );
      final directory = await Directory.systemTemp.createTemp('pairvi-backup-auth-test-');
      try {
        final file = File('${directory.path}/wrong-password.pairvi');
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
        await expectLater(
          FullBackup.restore(file, 'incorrect-test-password-456'),
          throwsA(isA<SecretBoxAuthenticationError>()),
        );
      } finally {
        await directory.delete(recursive: true);
      }
    });

    test('correct password decrypts ciphertext and reaches payload validation', () async {
      const password = 'correct-test-password-123';
      final salt = List<int>.generate(16, (index) => index + 1);
      final key = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 600000,
        bits: 256,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(password)),
        nonce: salt,
      );
      final clearPayload = utf8.encode(jsonEncode({
        'format': 'court-pairvi-encrypted-backup',
        'version': 2,
        'auditKey': 'synthetic-test-key',
        // Deliberately incomplete tables: after successful decryption the
        // restore validator must reject this before opening the database.
        'tables': <String, dynamic>{},
      }));
      final box = await AesGcm.with256bits().encrypt(
        clearPayload,
        secretKey: key,
      );
      final directory = await Directory.systemTemp.createTemp('pairvi-backup-correct-password-');
      try {
        final file = File('${directory.path}/correct-password.pairvi');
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

        await expectLater(
          FullBackup.restore(file, password),
          throwsA(isA<FormatException>()),
        );
      } finally {
        await directory.delete(recursive: true);
      }
    });

  });
}
