import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/backup_manifest.dart';
import 'package:court_pairvi_register/utils/full_backup.dart';

const _time = '2026-12-13T12:00:00.000Z';
const _backupId = '0123456789abcdef0123456789abcdef';
const _sourceBytes = <int>[37, 80, 68, 70, 45, 49, 46, 55];

Map<String, List<Map<String, dynamic>>> _rows() {
  final candidate = DakIntakeCandidate(
    category: DakCategory.other,
    fields: const {'subject': 'परीक्षण पत्र'},
    originalText: 'परीक्षण पत्र का सुरक्षित मूल पाठ',
  );
  final record = DakRecord(
    receivedDate: '2026-12-13',
    category: DakCategory.other,
    fields: const {'subject': 'परीक्षण पत्र'},
    sourceText: candidate.originalText,
  );
  return {
    'dak_intake_batches': [
      {
        'id': 7,
        'input_text': candidate.originalText,
        'error': '',
        'created_at_utc': _time,
        'updated_at_utc': _time,
      },
    ],
    'dak_intake_sources': [
      {
        'id': 9,
        'batch_id': 7,
        'file_name': 'synthetic.pdf',
        'file_type': 'pdf',
        'mime_type': 'application/pdf',
        'original_pages_json': '[4,5]',
        'fingerprint': sha256.convert([
          ..._sourceBytes,
          ...utf8.encode('[4,5]'),
        ]).toString(),
        'content': base64Encode(_sourceBytes),
      },
    ],
    'dak_intake_drafts': [
      {
        'id': 11,
        'batch_id': 7,
        'candidate_json': jsonEncode(candidate.toJson()),
        'record_json': jsonEncode(record.toMap()),
        'source_pages_json': '{"9":[4,5]}',
        'fingerprint': sha256
            .convert(utf8.encode('synthetic draft'))
            .toString(),
        'reviewed': 0,
        'saved_dak_id': null,
        'error': '',
        'updated_at_utc': _time,
      },
    ],
  };
}

Future<Map<String, dynamic>> _payload({int schema = 21}) async {
  final payload = <String, dynamic>{
    'format': 'court-pairvi-encrypted-backup',
    'version': 3,
    'backupId': _backupId,
    'schemaVersion': schema,
    'createdAt': _time,
    'tables': <String, dynamic>{
      for (final name in BackupManifest.tableNames) name: <dynamic>[],
      ..._rows(),
    },
  };
  payload['manifest'] = await BackupManifest.create(
    payload: payload,
    backupId: _backupId,
    schemaVersion: schema,
  );
  return payload;
}

Future<BackupInspection> _verify(
  Map<String, dynamic> payload, {
  int budget = 1024,
}) => BackupManifest.verify(
  payload: payload,
  expectedBackupId: _backupId,
  maximumSchemaVersion: 21,
  maximumAttachmentBytes: budget,
);

void main() {
  test(
    'durable input, original source pages and drafts survive backup validation',
    () {
      final rows = _rows();
      expect(
        () => FullBackup.validateDakIntakeBackupRows(rows, {}),
        returnsNormally,
      );
      expect(
        rows['dak_intake_drafts']!.single['source_pages_json'],
        '{"9":[4,5]}',
      );
      final record = jsonDecode(
        rows['dak_intake_drafts']!.single['record_json'] as String,
      ) as Map;
      expect(record['source_text'], 'परीक्षण पत्र का सुरक्षित मूल पाठ');
    },
  );

  test('a saved marker may refer to a subsequently deleted live Dak', () {
    final rows = _rows();
    rows['dak_intake_drafts']!.single.addAll({
      'reviewed': 1,
      'saved_dak_id': 999,
    });
    expect(
      () => FullBackup.validateDakIntakeBackupRows(rows, {}),
      returnsNormally,
    );
    rows['dak_intake_drafts']!.single['reviewed'] = 0;
    expect(
      () => FullBackup.validateDakIntakeBackupRows(rows, {}),
      throwsFormatException,
    );
  });

  test('orphan source, draft or cross-batch page reference is rejected', () {
    for (final key in ['dak_intake_sources', 'dak_intake_drafts']) {
      final rows = _rows();
      rows[key]!.single['batch_id'] = 99;
      expect(
        () => FullBackup.validateDakIntakeBackupRows(rows, {}),
        throwsFormatException,
      );
    }
    final rows = _rows();
    rows['dak_intake_batches']!.add({
      ...rows['dak_intake_batches']!.single,
      'id': 8,
    });
    rows['dak_intake_sources']!.single['batch_id'] = 8;
    expect(
      () => FullBackup.validateDakIntakeBackupRows(rows, {}),
      throwsFormatException,
    );
  });

  test('unknown, duplicate or absent original page mappings are rejected', () {
    for (final pages in [
      '{"10":[4]}',
      '{"9":[6]}',
      '{"9":[4,4]}',
      '{"9":[]}',
      '{"9":[4],"09":[5]}',
    ]) {
      final rows = _rows();
      rows['dak_intake_drafts']!.single['source_pages_json'] = pages;
      expect(
        () => FullBackup.validateDakIntakeBackupRows(rows, {}),
        throwsFormatException,
      );
    }
  });

  test('document content, filename and page fingerprints are checked before restore', () {
    for (final change in <Map<String, dynamic>>[
      {
        'content': base64Encode([1, 2, 3]),
      },
      {'content': ''},
      {'original_pages_json': '[5,4]'},
      {'file_name': '../foreign.pdf'},
      {'mime_type': 'image/jpeg'},
    ]) {
      final rows = _rows();
      rows['dak_intake_sources']!.single.addAll(change);
      expect(
        () => FullBackup.validateDakIntakeBackupRows(rows, {}),
        throwsFormatException,
      );
    }
  });

  test('draft JSON, record fields and case links are validated', () {
    for (final key in ['candidate_json', 'record_json', 'source_pages_json']) {
      final rows = _rows();
      rows['dak_intake_drafts']!.single[key] = '{';
      expect(
        () => FullBackup.validateDakIntakeBackupRows(rows, {}),
        throwsFormatException,
      );
    }
    final rows = _rows();
    final record = jsonDecode(
      rows['dak_intake_drafts']!.single['record_json'] as String,
    ) as Map;
    record['case_id'] = 42;
    rows['dak_intake_drafts']!.single['record_json'] = jsonEncode(record);
    expect(
      () => FullBackup.validateDakIntakeBackupRows(rows, {}),
      throwsFormatException,
    );
    expect(
      () => FullBackup.validateDakIntakeBackupRows(rows, {42}),
      returnsNormally,
    );
    record['fields_json'] = '{"unapproved":"value"}';
    rows['dak_intake_drafts']!.single['record_json'] = jsonEncode(record);
    expect(
      () => FullBackup.validateDakIntakeBackupRows(rows, {42}),
      throwsFormatException,
    );
  });

  test(
    'schema 21 manifest authenticates drafts and counts source document bytes',
    () async {
      final payload = await _payload();
      final result = await _verify(payload, budget: _sourceBytes.length);
      expect(result.dakBatchCount, 1);
      expect(result.dakDraftCount, 1);
      expect(result.dakSourceCount, 1);
      expect(result.attachmentCount, 1);
      await expectLater(
        _verify(payload, budget: _sourceBytes.length - 1),
        throwsFormatException,
      );
      (payload['tables']['dak_intake_batches'] as List).single['input_text'] =
          'changed';
      await expectLater(_verify(payload), throwsFormatException);
    },
  );

  test(
    'older schema 20 backups may omit intake but schema 21 must include it',
    () async {
      final old = await _payload(schema: 20);
      for (final name in [
        'dak_intake_batches',
        'dak_intake_sources',
        'dak_intake_drafts',
      ]) {
        (old['tables'] as Map).remove(name);
        (old['manifest']['entries'] as Map).remove(name);
      }
      final result = await _verify(old);
      expect(result.dakDraftCount, 0);
      expect(result.attachmentCount, 0);
      final current = await _payload();
      (current['tables'] as Map).remove('dak_intake_drafts');
      (current['manifest']['entries'] as Map).remove('dak_intake_drafts');
      await expectLater(_verify(current), throwsFormatException);
    },
  );
}
