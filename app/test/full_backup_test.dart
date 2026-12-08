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
  });
}
