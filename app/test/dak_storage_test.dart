import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/utils/backup_manifest.dart';
import 'package:court_pairvi_register/utils/full_backup.dart';

void main() {
  const day = '2026-12-12';
  const time = '2026-12-12T10:00:00.000Z';
  const record = DakRecord(
    id: 7,
    serialNumber: 'DAK/2026/000007',
    receivedDate: day,
    category: DakCategory.surrenderApplication,
    fields: {
      'applicant_name': 'परीक्षण',
      'court_name': 'CJM',
      'next_date': '2026-12-20',
    },
    createdAt: time,
    updatedAt: time,
  );

  test('surrender form preserves absent crime number and sections', () {
    expect(DakCategory.surrenderApplication.fieldKeys, [
      'crime_no',
      'sections',
      'applicant_name',
      'court_name',
      'next_date',
    ]);
    expect(() => record.validate(), returnsNormally);
    final decoded = DakRecord.fromMap(record.toMap());
    expect(decoded.value('crime_no'), isEmpty);
    expect(decoded.value('sections'), isEmpty);
    expect(decoded.effectiveDueDate, '2026-12-20');
    expect(decoded.fields, record.fields);
    expect(() => decoded.fields['crime_no'] = '1', throwsUnsupportedError);
  });

  test('category schemas stay independent and ADR is a visible default', () {
    expect(DakCategory.mediation.defaultFields, {'court_name': 'ADR'});
    expect(DakCategory.highCourt.fieldKeys, [
      'court_name',
      'appeal_no',
      'parties',
      'opponent_name',
      'next_date',
    ]);
    final high = record.copyWith(
      category: DakCategory.highCourt,
      fields: {'court_name': 'ACJM-12', 'appeal_no': '1/2026'},
    );
    expect(() => high.validate(), returnsNormally);
    expect(DakRecord.fromMap(high.toMap()).value('court_name'), 'ACJM-12');
    expect(DakCategory.highCourt.defaultFields, isEmpty);
    expect(
      () => record.copyWith(fields: {'appeal_no': '1'}).validate(),
      throwsFormatException,
    );
    expect(
      DakCategory.surrenderNotice,
      isNot(DakCategory.surrenderApplication),
    );
  });

  test('invalid dates and contradictory hearing dates fail before writes', () {
    for (final bad in ['2026-02-30', '2026-13-01', '12/12/2026', '2026-1-01']) {
      expect(
        () => record.copyWith(receivedDate: bad).validate(),
        throwsFormatException,
      );
    }
    expect(
      () => record.copyWith(dueDate: '2026-12-21').validate(),
      throwsFormatException,
    );
    expect(DakRecord.validDate('2028-02-29'), isTrue);
  });

  test('clear flags detach case/reminder without changing other metadata', () {
    final linked = record.copyWith(
      caseId: 99,
      reminderAtUtc: DateTime.utc(2026, 12, 19),
    );
    final cleared = linked.copyWith(clearCase: true, clearReminder: true);
    expect(cleared.caseId, isNull);
    expect(cleared.reminderAtUtc, isNull);
    expect(cleared.serialNumber, linked.serialNumber);
    expect(cleared.fields, linked.fields);
  });

  Map<String, List<Map<String, dynamic>>> validRows() => {
    'dak_records': [Map<String, dynamic>.from(record.toMap())],
    'dak_sequences': [
      {'id': 2026, 'next_value': 8},
    ],
    'dak_attachments': [
      {'id': 1, 'dak_id': 7, 'file_name': 'order.pdf', 'file_type': 'pdf'},
    ],
  };

  test(
    'restore validates DAK links and sequence watermark before vault I/O',
    () {
      expect(
        () => FullBackup.validateDakBackupRows(validRows(), {}),
        returnsNormally,
      );
      final wrongOwner = validRows();
      wrongOwner['dak_attachments']!.single['dak_id'] = 999;
      expect(
        () => FullBackup.validateDakBackupRows(wrongOwner, {}),
        throwsFormatException,
      );
      final wrongCase = validRows();
      wrongCase['dak_records']!.single['case_id'] = 99;
      expect(
        () => FullBackup.validateDakBackupRows(wrongCase, {}),
        throwsFormatException,
      );
      expect(
        () => FullBackup.validateDakBackupRows(wrongCase, {99}),
        returnsNormally,
      );
      final staleSequence = validRows();
      staleSequence['dak_sequences']!.single['next_value'] = 7;
      expect(
        () => FullBackup.validateDakBackupRows(staleSequence, {}),
        throwsFormatException,
      );
      final missingSequence = validRows()..remove('dak_sequences');
      expect(
        () => FullBackup.validateDakBackupRows(missingSequence, {}),
        throwsFormatException,
      );
    },
  );

  test(
    'restore rejects duplicate identifiers, traversal names and unknown fields',
    () {
      final duplicates = validRows();
      duplicates['dak_records']!.add(Map.of(duplicates['dak_records']!.single));
      expect(
        () => FullBackup.validateDakBackupRows(duplicates, {}),
        throwsFormatException,
      );
      final unsafeName = validRows();
      unsafeName['dak_attachments']!.single['file_name'] = '../order.pdf';
      expect(
        () => FullBackup.validateDakBackupRows(unsafeName, {}),
        throwsFormatException,
      );
      final wrongFields = validRows();
      wrongFields['dak_records']!.single['fields_json'] =
          '{"unapproved":"value"}';
      expect(
        () => FullBackup.validateDakBackupRows(wrongFields, {}),
        throwsFormatException,
      );
    },
  );

  const backupId = '0123456789abcdef0123456789abcdef';
  Future<Map<String, dynamic>> payload({int schema = 19}) async {
    final rows = <String, dynamic>{
      for (final table in BackupManifest.tableNames) table: <dynamic>[],
    };
    if (schema >= 19) {
      rows['dak_records'] = validRows()['dak_records'];
      rows['dak_sequences'] = validRows()['dak_sequences'];
      rows['dak_attachments'] = [
        {
          ...validRows()['dak_attachments']!.single,
          'content': base64Encode([1, 2, 3]),
        },
      ];
    }
    final result = <String, dynamic>{
      'format': 'court-pairvi-encrypted-backup',
      'version': 3,
      'backupId': backupId,
      'schemaVersion': schema,
      'createdAt': time,
      'tables': rows,
    };
    result['manifest'] = await BackupManifest.create(
      payload: result,
      backupId: backupId,
      schemaVersion: schema,
    );
    return result;
  }

  Future<BackupInspection> verify(
    Map<String, dynamic> source, {
    int budget = 1024,
  }) => BackupManifest.verify(
    payload: source,
    expectedBackupId: backupId,
    maximumSchemaVersion: 19,
    maximumAttachmentBytes: budget,
  );

  test('current manifest authenticates DAK records, sequences and attachment bytes', () async {
    final source = await payload();
    final inspected = await verify(source);
    expect(inspected.dakCount, 1);
    expect(inspected.dakAttachmentCount, 1);
    expect(inspected.attachmentCount, 1);
    (source['tables']['dak_sequences'] as List).single['next_value'] = 9;
    await expectLater(verify(source), throwsFormatException);
  });

  test(
    'pre-DAK v3 backups remain compatible; new schemas require every DAK entry',
    () async {
      final old = await payload(schema: 18);
      for (final name in ['dak_records', 'dak_attachments', 'dak_sequences']) {
        (old['tables'] as Map).remove(name);
        (old['manifest']['entries'] as Map).remove(name);
      }
      final inspected = await verify(old);
      expect(inspected.dakCount, 0);
      final current = await payload();
      (current['tables'] as Map).remove('dak_records');
      (current['manifest']['entries'] as Map).remove('dak_records');
      await expectLater(verify(current), throwsFormatException);
    },
  );

  test(
    'attachment budget combines case and DAK documents before restore',
    () async {
      final source = await payload();
      source['tables']['case_attachments'] = [
        {
          'id': 1,
          'content': base64Encode([4, 5, 6]),
        },
      ];
      source['manifest'] = await BackupManifest.create(
        payload: source,
        backupId: backupId,
        schemaVersion: 19,
      );
      await expectLater(verify(source, budget: 5), throwsFormatException);
      expect((await verify(source, budget: 6)).attachmentCount, 2);
    },
  );
}
