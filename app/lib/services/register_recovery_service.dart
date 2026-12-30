import 'dart:io';

import '../database/database_helper.dart';
import '../utils/portable_backup_service.dart';
import 'attachment_vault_service.dart';
import 'register_profile.dart';

/// Restore into an isolated generation. Nothing in the old register is cleared,
/// including its audit history, unassigned documents and protected keys.
class RegisterRecoveryService {
  static bool _busy = false;
  static Future<void> restore(File file, String password) async {
    if (_busy) throw StateError('Restore is already running');
    _busy = true;
    try {
      // Password/manifest failures must not even create a candidate DB.
      await PortableBackupService.instance.inspect(file, password);
      final candidate = RegisterProfile.newId();
      await RegisterProfile.run(candidate, () async {
        try {
          await AttachmentVaultService.instance.initialize();
          await PortableBackupService.instance.restore(file, password);
          final db = await DatabaseHelper.instance.database;
          final integrity = await db.rawQuery('PRAGMA integrity_check');
          if (integrity.length != 1 || integrity.single.values.single != 'ok' ||
              !await DatabaseHelper.instance.verifyAuditTrail()) {
            throw StateError('Restored register did not pass integrity checks');
          }
        } finally {
          await DatabaseHelper.instance.close();
        }
      });
      // The candidate has committed rows, authenticated vault files and a
      // verified audit chain. Only now may subsequent startup select it.
      await RegisterProfile.publish(candidate);
    } finally {
      _busy = false;
    }
  }
}
