import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/health_check_service.dart';

void main() {
  group('HealthCheckService', () {
    final checkedAt = DateTime.utc(2026, 12, 9);

    HealthCheckService service({
      List<String> integrity = const ['ok'],
      int relations = 0,
      int missingVaultFiles = 0,
      String? backupTimestamp = '2026-12-01T00:00:00.000Z',
      int? freeBytes = 200 * 1024 * 1024,
      int legacyAttachments = 0,
    }) {
      return HealthCheckService(
        integrityProbe: () async => integrity,
        foreignKeyViolationProbe: () async => relations,
        missingVaultFileProbe: () async => missingVaultFiles,
        backupTimestampProbe: () async => backupTimestamp,
        freeSpaceProbe: () async => freeBytes,
        legacyAttachmentCountProbe: () async => legacyAttachments,
      );
    }

    test('reports all checks healthy for clean data and recent backup', () async {
      final results = await service().runChecks(now: checkedAt);
      expect(results.map((item) => item.status), everyElement(HealthCheckStatus.healthy));
      expect(results.map((item) => item.id), [
        'database', 'relations', 'vault', 'backup', 'storage',
        'legacyAttachments',
      ]);
    });

    test('warns when legacy attachments remain without changing their files', () async {
      final result = (await service(legacyAttachments: 3).runChecks(now: checkedAt))
          .singleWhere((item) => item.id == 'legacyAttachments');

      expect(result.status, HealthCheckStatus.warning);
      expect(result.detail, contains('3'));
      expect(result.action, contains('backup'));
      expect(result.action, contains('स्वतः नहीं होगा'));
    });

    test('reports database integrity failures without exposing raw diagnostics', () async {
      final results = await service(integrity: const ['malformed record']).runChecks(now: checkedAt);
      expect(results.first.status, HealthCheckStatus.problem);
      expect(results.first.detail, isNot(contains('malformed record')));
      expect(results.first.action, contains('बैकअप'));
    });

    test('reports orphan relation and missing vault files as problems', () async {
      final results = await service(relations: 2, missingVaultFiles: 1).runChecks(now: checkedAt);
      expect(results[1].status, HealthCheckStatus.problem);
      expect(results[1].detail, contains('2'));
      expect(results[2].status, HealthCheckStatus.problem);
      expect(results[2].detail, contains('1'));
    });

    test('warns when no successful full backup has been recorded', () async {
      final results = await service(backupTimestamp: null).runChecks(now: checkedAt);
      expect(results[3].status, HealthCheckStatus.warning);
      expect(results[3].action, contains('backup'));
    });

    test('warns when backup is older than thirty days', () async {
      final results = await service(
        backupTimestamp: '2026-10-01T00:00:00.000Z',
      ).runChecks(now: checkedAt);
      expect(results[3].status, HealthCheckStatus.warning);
    });

    test('warns when available storage is below one hundred MB or unknown', () async {
      final low = await service(freeBytes: 20 * 1024 * 1024).runChecks(now: checkedAt);
      final unknown = await service(freeBytes: null).runChecks(now: checkedAt);
      expect(low[4].status, HealthCheckStatus.warning);
      expect(unknown[4].status, HealthCheckStatus.warning);
    });

    test('does not expose details when legacy attachment inventory fails', () async {
      final failing = HealthCheckService(
        integrityProbe: () async => ['ok'],
        foreignKeyViolationProbe: () async => 0,
        missingVaultFileProbe: () async => 0,
        backupTimestampProbe: () async => '2026-12-01T00:00:00Z',
        freeSpaceProbe: () async => 300 * 1024 * 1024,
        legacyAttachmentCountProbe: () async =>
            throw StateError('PRIVATE_DOCUMENT_PATH'),
      );
      final result = (await failing.runChecks(now: checkedAt))
          .singleWhere((item) => item.id == 'legacyAttachments');

      expect(result.status, HealthCheckStatus.problem);
      expect(result.detail, isNot(contains('PRIVATE_DOCUMENT_PATH')));
    });

    test('converts failed probes into a safe actionable problem result', () async {
      final failing = HealthCheckService(
        integrityProbe: () async => throw StateError('private path / secret'),
        foreignKeyViolationProbe: () async => 0,
        missingVaultFileProbe: () async => 0,
        backupTimestampProbe: () async => '2026-12-01T00:00:00Z',
        freeSpaceProbe: () async => 300 * 1024 * 1024,
      );
      final result = (await failing.runChecks(now: checkedAt)).first;
      expect(result.status, HealthCheckStatus.problem);
      expect(result.detail, isNot(contains('private path')));
    });
  });
}
