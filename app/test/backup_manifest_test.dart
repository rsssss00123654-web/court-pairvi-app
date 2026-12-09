import 'package:flutter_test/flutter_test.dart';

import 'package:court_pairvi_register/services/audit_trail_service.dart';
import 'package:court_pairvi_register/utils/backup_manifest.dart';

void main() {
  const backupId = '0123456789abcdef0123456789abcdef';

  Future<Map<String, dynamic>> fixture() async {
    final tables = <String, dynamic>{
      for (final name in BackupManifest.tableNames)
        name: <Map<String, dynamic>>[
          {'id': 1, 'label': 'synthetic-$name'},
        ],
    };
    final payload = <String, dynamic>{
      'format': 'court-pairvi-encrypted-backup',
      'version': 3,
      'backupId': backupId,
      'schemaVersion': 1,
      'createdAt': '2026-12-09T00:00:00.000Z',
      'auditKey': 'synthetic-only-test-key',
      'tables': tables,
    };
    payload['manifest'] = await BackupManifest.create(
      payload: payload,
      backupId: backupId,
      schemaVersion: 1,
    );
    return payload;
  }

  test('manifest round-trips all required table counts and hashes', () async {
    final payload = await fixture();
    final inspection = await BackupManifest.verify(
      payload: payload,
      expectedBackupId: backupId,
      maximumSchemaVersion: 14,
    );

    expect(inspection.formatVersion, 3);
    expect(inspection.schemaVersion, 1);
    expect(inspection.caseCount, 1);
    expect(inspection.hearingCount, 1);
    expect(inspection.attachmentCount, 1);
    expect(inspection.auditEventCount, 1);
  });

  test('manifest rejects modified table data', () async {
    final payload = await fixture();
    (payload['tables'] as Map)['cases'] = [
      {'id': 1, 'label': 'tampered'},
    ];

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest rejects missing and unknown logical entries', () async {
    final payload = await fixture();
    (payload['tables'] as Map).remove('witnesses');

    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );

    final unknownPayload = await fixture();
    (unknownPayload['tables'] as Map)['unexpected_table'] = <dynamic>[];
    await expectLater(
      BackupManifest.verify(
        payload: unknownPayload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('manifest rejects future schema versions and wrong backup IDs', () async {
    final payload = await fixture();
    payload['schemaVersion'] = 99;
    (payload['manifest'] as Map)['schema_version'] = 99;
    await expectLater(
      BackupManifest.verify(
        payload: payload,
        expectedBackupId: backupId,
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );

    final wrongIdPayload = await fixture();
    await expectLater(
      BackupManifest.verify(
        payload: wrongIdPayload,
        expectedBackupId: 'ffffffffffffffffffffffffffffffff',
        maximumSchemaVersion: 14,
      ),
      throwsA(isA<FormatException>()),
    );
  });
}
