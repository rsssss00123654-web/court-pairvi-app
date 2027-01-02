#!/usr/bin/env python3
"""Fast source-contract regressions. These do not execute Flutter/native code."""
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
def source(path):
    return (ROOT / path).read_text()

class AuditFixContracts(unittest.TestCase):
    def test_isolated_restore_publication(self):
        s = source('app/lib/services/register_recovery_service.dart')
        prepare = s[s.index(' _prepare(File file, String password)') :]
        self.assertLess(prepare.index('.inspect('), prepare.index('final candidate'))
        self.assertLess(s.index('await _prepare(file, password)'), s.index('RegisterProfile.publish'))
        self.assertIn('restorePreferences: false', prepare)
        self.assertLess(s.index('RegisterProfile.publish'), s.index('restorePortableSettings'))
        self.assertIn('verifyAuditTrail', s)
        self.assertIn('RegisterProfile.run(candidate', s)
        self.assertNotIn('deleteDatabase', s)
        self.assertIn('RegisterRecoveryScreen', source('app/lib/main.dart'))
    def test_rename_preserves_paths(self):
        s = source('app/lib/screens/case_form_screen.dart')
        a = s.index('Future<void> _renamePendingAttachment')
        b = s.index('Future<void> _removeSavedAttachment', a)
        self.assertNotIn('.rename(', s[a:b])
    def test_restore_failure_owned_cleanup(self):
        s = source('app/lib/utils/full_backup.dart')
        self.assertLess(s.index('attemptVaultIds.add'), s.index('reservedVaultId: reservedId'))
        self.assertIn('rollbackRestoreAttachments(attemptVaultIds)', s)
        d = source('app/lib/database/database_helper.dart')
        a = d.index('Future<void> rollbackRestoreAttachments')
        b = d.index('getUnassignedVaultAttachments', a)
        self.assertIn("'dak_intake_sources'", d[a:b])
        self.assertIn('if (intent.isEmpty) return', d[a:b])
    def test_backup_bounds_preferences_health_retention(self):
        self.assertIn('DakLearning.maxEncodedLength', source('app/lib/utils/backup_manifest.dart'))
        s = source('app/lib/utils/portable_backup_service.dart')
        self.assertGreaterEqual(s.count('PortablePreferences.portableRules'), 4)
        a = s.index('Future<void> setRetentionCount')
        b = s.index('Future<List<File>> localBackups', a)
        self.assertNotIn('await _rotateBackups(', s[a:b])
        self.assertIn("'dak_intake_sources'", source('app/lib/utils/health_check_service.dart'))

    def test_fusion_and_ocr_share_complete_identity(self):
        for path in ['app/lib/services/pairvi_ai_fusion.dart', 'app/lib/services/ocr_ai_evidence.dart']:
            self.assertIn('CaseExtractionIdentity.matches', source(path))
        s = source('app/lib/utils/case_extraction_identity.dart')
        self.assertIn('SmartParserCore.cnr', s)
        self.assertIn("fields.skip(1).any", s)
        self.assertIn('CaseIdentity.matches', s)

    def test_startup_resume_reminder_lifecycle(self):
        s = source('app/lib/main.dart')
        self.assertIn('unawaited(_initializeOptionalReminders())', s)
        self.assertIn('unawaited(ReminderLifecycleService.reconcile())', s)
        s = source('app/lib/services/reminder_lifecycle_service.dart')
        self.assertIn('_tasks, WitnessReminderService.reconcile, DakReminderService.reconcile', s)
        self.assertNotIn('requestNotificationPermission', s)
        home = source('app/lib/screens/home_screen.dart')
        self.assertEqual(home.count('ReminderLifecycleService.reconcileTasks()'), 3)
        self.assertNotIn('NotificationHelper.scheduleTaskReminder(', home)
        self.assertNotIn('NotificationHelper.cancelTaskReminder(', home)
        s = source('app/lib/utils/notification_helper.dart')
        self.assertNotIn('$todayCaseCount', s)
        self.assertGreaterEqual(s.count('ReminderReconciler.reconcile('), 3)
        self.assertIn('future.containsKey(id)', source('app/lib/services/reminder_reconciler.dart'))

    def test_csv_and_audit_are_bounded_and_roundtrip_marked(self):
        s = source('app/lib/services/case_spreadsheet_source.dart')
        self.assertIn('BoundedCsv.rows', s)
        self.assertNotIn('CsvToListConverter', s)
        s = source('app/lib/screens/backup_screen.dart')
        a, b = s.index('Future<void> _exportCsv'), s.index('Future<void> _exportSelectedTable')
        self.assertNotIn('getAllCases', s[a:b])
        self.assertIn('RegisterCsvCodec.encode', s[a:b])
        self.assertIn('limit: 128', s[a:b])
        self.assertIn('archived_at_utc IS NULL', s[a:b])
        s = source('app/lib/services/audit_trail_service.dart')
        self.assertIn('await for (final row in rows)', s)
        self.assertIn("orderBy: 'id ASC', limit: size", s)

    def test_updater_bounds_all_body_reads_and_supports_cancel(self):
        s = source('app/lib/services/app_update_service.dart')
        self.assertEqual(s.count('transfer.read(response)'), 2)
        self.assertNotIn('response.drain', s)
        self.assertIn('activeRequest?.abort()', s)
        self.assertIn('received != response.contentLength', s)
        s = source('app/lib/services/update_transfer.dart')
        self.assertIn('totalTimeout - _elapsed.elapsed', s)
        self.assertIn('cancellation?._remove(cancel)', s)
        self.assertIn('_cancellation?.cancel()', source('app/lib/widgets/app_update_card.dart'))

    def test_acceptance_wiring_and_restart_adoption(self):
        self.assertIn('sdk: flutter', source('app/pubspec.yaml').split('integration_test:', 1)[1])
        s = source('app/integration_test/audit_acceptance_test.dart')
        self.assertIn('duplicateAttachmentId: true', s)
        self.assertIn('RegisterRecoveryService.prepare', s)
        self.assertIn('FullBackup.export(password)', s)
        s = source('app/lib/services/register_profile.dart')
        self.assertNotIn('active = id', s[s.index('static Future<void> publish'):])
        self.assertIn('SystemNavigator.pop()', source('app/lib/main.dart'))
        self.assertIn('canPop: !_busy', source('app/lib/screens/register_recovery_screen.dart'))
        self.assertIn('native_audit_acceptance:', source('.github/workflows/main.yml'))

if __name__ == '__main__':
    unittest.main()
