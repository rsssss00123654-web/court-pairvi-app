import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:court_pairvi_register/database/database_helper.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/services/attachment_vault_service.dart';
import 'package:court_pairvi_register/services/register_profile.dart';
import 'package:court_pairvi_register/services/register_recovery_service.dart';
import 'package:court_pairvi_register/utils/backup_manifest.dart';
import 'package:court_pairvi_register/utils/full_backup.dart';
import 'package:court_pairvi_register/utils/portable_backup_service.dart';

/// Dedicated disposable Android audit device only. Every database/vault used
/// here has a fresh generation ID; the active-register pointer is never changed.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const password = 'synthetic-audit-backup-password';
  Map<String, dynamic> fixture({bool duplicateAttachmentId = false}) {
    const item = CaseModel(id: 1, thana: 'Synthetic Station', mukadmaNo: '1/2026',
      crimeNo: '2', year: 2026, sections: 'Synthetic', parties: 'Synthetic',
      courtName: 'Synthetic Court', caseStage: 'हाज़िरी', nextDate: '2027-01-01', fileCategory: 'Regular');
    final attachment = <String, dynamic>{'id': 1, 'case_id': 1,
      'file_name': 'synthetic.pdf', 'file_type':'pdf', 'file_path':'',
      'storage_kind':'vault','vault_id':'old-device-id',
      'content':base64Encode(utf8.encode('%PDF-1.4\nsynthetic-audit-only\n%%EOF'))};
    return {'format':'court-pairvi-encrypted-backup','version':2,
      'auditKey':base64UrlEncode(List<int>.generate(32, (i) => i)),
      'tables': {for (final table in BackupManifest.tableNames) table: <Map<String, dynamic>>[
        if (table == 'cases') item.toMap(),
        if (table == 'case_attachments') ...[
          {...attachment}, if (duplicateAttachmentId) {...attachment},
        ],
      ]},
    };
  }
  Future<T> inProfile<T>(String profile, Future<T> Function() action) =>
    RegisterProfile.run(profile, () async {
      try { return await action(); } finally { await DatabaseHelper.instance.close(); }
    });

  testWidgets('CP-001/011/014 SQLCipher rollback cleans only failed restore staging and permits retry', (_) async {
    await inProfile(RegisterProfile.newId(), () async {
      await AttachmentVaultService.instance.initialize();
      await expectLater(FullBackup.restorePayload(fixture(duplicateAttachmentId: true)), throwsA(anything));
      final db = await DatabaseHelper.instance.database;
      expect(await db.query(DatabaseHelper.tableAttachments), isEmpty);
      expect(await db.query(DatabaseHelper.tableAttachmentWriteJournal), isEmpty);
      expect(await FullBackup.isRegisterEmpty(), isTrue);
      await FullBackup.restorePayload(fixture());
      expect(await db.query(DatabaseHelper.tableCases), hasLength(1));
      expect(await DatabaseHelper.instance.verifyAuditTrail(), isTrue);
      final attachment = (await db.query(DatabaseHelper.tableAttachments)).single;
      expect(await AttachmentVaultService.instance.isAvailableVaultFile(attachment['file_path'] as String), isTrue);
    });
  });

  testWidgets('CP-001/017/018 native streamed backup prepares a separate verified register', (_) async {
    final originalActive = RegisterProfile.active;
    final source = RegisterProfile.newId();
    late File backup;
    late String originalPath;
    await inProfile(source, () async {
      await AttachmentVaultService.instance.initialize();
      await FullBackup.restorePayload(fixture());
      originalPath = ((await (await DatabaseHelper.instance.database)
          .query(DatabaseHelper.tableAttachments)).single['file_path']) as String;
      backup = await PortableBackupService.instance.export(password);
    });
    final candidate = await RegisterRecoveryService.prepare(backup, password);
    expect(RegisterProfile.active, originalActive);
    expect(candidate, isNot(source));
    await inProfile(candidate, () async {
      final db = await DatabaseHelper.instance.database;
      expect(await db.query(DatabaseHelper.tableCases), hasLength(1));
      final path = (await db.query(DatabaseHelper.tableAttachments)).single['file_path'] as String;
      expect(path, isNot(originalPath));
      expect(await AttachmentVaultService.instance.isAvailableVaultFile(path), isTrue);
      expect(await DatabaseHelper.instance.verifyAuditTrail(), isTrue);
    });
    expect(await File(originalPath).exists(), isTrue);
    await expectLater(RegisterRecoveryService.prepare(backup, 'wrong-password-long-enough'), throwsA(anything));
    expect(RegisterProfile.active, originalActive);
  });

  testWidgets('CP-001 legacy encrypted backups retain cross-device restore compatibility', (_) async {
    late File backup;
    await inProfile(RegisterProfile.newId(), () async {
      await AttachmentVaultService.instance.initialize();
      await FullBackup.restorePayload(fixture());
      backup = await FullBackup.export(password);
    });
    await inProfile(RegisterProfile.newId(), () async {
      await AttachmentVaultService.instance.initialize();
      await PortableBackupService.instance.restore(backup, password);
      expect(await DatabaseHelper.instance.getAllCases(), hasLength(1));
      expect(await DatabaseHelper.instance.verifyAuditTrail(), isTrue);
    });
  });
}
