import 'dart:io';

import '../database/database_helper.dart';
import '../utils/portable_backup_service.dart';
import 'attachment_vault_service.dart';
import 'register_profile.dart';

/// Restore into an isolated generation. Nothing in the old register is cleared,
/// including its audit history, unassigned documents and protected keys.
class RegisterRecoveryService {
  static bool _busy = false;
  static Future<T> _exclusive<T>(Future<T> Function() action) async {
    if (_busy) throw StateError('Restore is already running');
    _busy = true;
    try { return await action(); } finally { _busy = false; }
  }

  /// Prepare and verify without publishing; useful for acceptance verification
  /// and keeps activation a separately reviewable step after a durable restore.
  static Future<String> prepare(File file, String password) =>
      _exclusive(() async => (await _prepare(file, password)).id);

  static Future<void> restore(File file, String password) => _exclusive(() async {
    final candidate = await _prepare(file, password);
    // Only a completely committed and verified generation can become active.
    await RegisterProfile.publish(candidate.id);
    try { await PortableBackupService.instance.restorePortableSettings(candidate.settings); }
    catch (_) { /* Register publication succeeded; settings remain optional. */ }
  });

  static Future<({String id, Object? settings})> _prepare(File file, String password) async {
    // Password/manifest failures must not even create a candidate DB.
    await PortableBackupService.instance.inspect(file, password);
    final candidate = RegisterProfile.newId();
    Object? settings;
    await RegisterProfile.run(candidate, () async {
      try {
        await AttachmentVaultService.instance.initialize();
        await PortableBackupService.instance.restore(file, password,
            restorePreferences: false, onPreferencesReady: (value) => settings = value);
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
    return (id: candidate, settings: settings);
  }
}
