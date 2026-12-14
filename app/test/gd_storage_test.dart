import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/models/gd_report.dart';
import 'package:court_pairvi_register/utils/backup_manifest.dart';
import 'package:court_pairvi_register/utils/full_backup.dart';

void main() {
  const day = '2026-12-12';
  const time = '2026-12-12T10:00:00.000Z';
  const text = '  परीक्षण सूचना।\n\nदूसरा अनुच्छेद।  ';
  const source = DakRecord(
    id: 1,
    serialNumber: 'DAK/2026/000001',
    receivedDate: day,
    informationText: text,
    createdAt: time,
    updatedAt: time,
  );
  GdReport draft({int id = 1}) => GdReport(
    id: id,
    reportDate: day,
    rangeFrom: day,
    rangeTo: day,
    bodyText: text,
    revision: 1,
    createdAt: time,
    updatedAt: time,
    items: [
      GdReportItem.fromDak(
        source,
        informationText: text,
      ).copyWith(id: id, reportId: id),
    ],
  );
  GdReport entered({int id = 1, List<int> acknowledged = const []}) =>
      draft(id: id).copyWith(
        status: GdReportStatus.entered,
        markedAtUtc: time,
        revision: 2,
        acknowledgedConflictingReportIds: acknowledged,
      );
  Map<String, List<Map<String, dynamic>>> rowsFor(
    List<GdReport> reports, {
    List<DakRecord> sources = const [source],
  }) => {
    'dak_records': [
      for (final value in sources) Map<String, dynamic>.from(value.toMap()),
    ],
    'gd_reports': [
      for (final value in reports) Map<String, dynamic>.from(value.toMap()),
    ],
    'gd_report_items': [
      for (final value in reports)
        for (final item in value.items) Map<String, dynamic>.from(item.toMap()),
    ],
  };

  test(
    'canonical सूचना preserves exact text and old records default to empty',
    () {
      final decoded = DakRecord.fromMap(source.toMap());
      expect(decoded.informationText, text);
      expect(decoded.copyWith(notes: 'अलग टिप्पणी').informationText, text);
      final oldRow = Map<String, Object?>.from(source.toMap())
        ..remove('information_text');
      expect(DakRecord.fromMap(oldRow).informationText, isEmpty);
      expect(
        () => source.copyWith(informationText: 'x' * 20001).validate(),
        throwsFormatException,
      );
    },
  );

  test(
    'optional new source fields and generic legacy deadline stay distinct',
    () {
      expect(
        DakCategory.application1734.fieldKeys,
        containsAll(['court_name', 'father_name', 'next_date']),
      );
      for (final field in ['crime_no', 'case_no', 'sections']) {
        expect(DakCategory.application1734.fieldKeys, isNot(contains(field)));
      }
      expect(
        DakCategory.witnessSummons.fieldKeys,
        containsAll(['parties', 'father_name']),
      );
      final legacy = source.copyWith(
        category: DakCategory.application1734,
        fields: {'applicant_name': 'परीक्षण'},
        dueDate: '2026-12-20',
      );
      final restored = DakRecord.fromMap(legacy.toMap());
      expect(restored.dueDate, '2026-12-20');
      expect(restored.value('next_date'), isEmpty);
      expect(
        jsonDecode(restored.toMap()['fields_json'] as String),
        isNot(contains('next_date')),
      );
    },
  );

  test('source matching permits blank fallback and preserves nonblank canonical text', () {
    final blank = source.copyWith(informationText: ' \n ');
    final fallback = GdReportItem.fromDak(blank, informationText: 'अन्य डाक।');
    expect(fallback.matchesSource(blank), isTrue);
    final exact = GdReportItem.fromDak(source, informationText: text);
    expect(exact.matchesSource(source), isTrue);
    expect(
      exact.copyWith(informationText: text.trim()).matchesSource(source),
      isFalse,
    );
    expect(
      exact.matchesSource(
        source.copyWith(updatedAt: '2026-12-12T11:00:00.000Z'),
      ),
      isFalse,
    );
    expect(
      exact.matchesSource(
        source.copyWith(category: DakCategory.vehicleRelease),
      ),
      isFalse,
    );
  });

  test(
    'entered snapshots/body survive source edits, unlink and correction copy',
    () {
      final report = entered();
      final changedSource = source.copyWith(informationText: 'नई सूचना');
      expect(
        changedSource.informationText,
        isNot(report.items.single.informationText),
      );
      final unlinked = report.copyWith(
        items: [report.items.single.copyWith(clearDakLink: true)],
      );
      unlinked.validate(persisted: true);
      expect(unlinked.items.single.sourceDakId, 1);
      expect(unlinked.items.single.sourceSerial, source.serialNumber);
      expect(unlinked.bodyText, text);
      final correction = unlinked.copyAsDraft();
      expect(correction.id, isNull);
      expect(correction.status, GdReportStatus.draft);
      expect(correction.gdNumber, isEmpty);
      expect(correction.enteredAtUtc, isNull);
      expect(correction.markedAtUtc, isEmpty);
      expect(correction.acknowledgedConflictingReportIds, isEmpty);
      expect(correction.bodyText, text);
      expect(correction.items.single.informationText, text);
      expect(correction.items.single.id, isNull);
      expect(correction.items.single.dakId, isNull);
      expect(
        () => correction.items.add(report.items.single),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'GD number/time are optional and unrelated to the marking timestamp',
    () {
      final report = entered();
      report.validate(persisted: true);
      expect(report.gdNumber, isEmpty);
      expect(report.enteredAtUtc, isNull);
      expect(report.toMap()['entered_at_utc'], isNull);
      expect(report.markedAtUtc, time);
      final manual = report.copyWith(
        gdNumber: '42',
        enteredAtUtc: DateTime.utc(2026, 12, 12, 9),
      );
      final roundTrip = GdReport.fromMap(manual.toMap(), items: manual.items);
      expect(roundTrip.enteredAtUtc, DateTime.utc(2026, 12, 12, 9));
    },
  );

  test(
    'invalid status metadata, dates, body and source order are rejected',
    () {
      for (final invalid in [
        draft().copyWith(reportDate: '2026-02-30'),
        draft().copyWith(rangeFrom: '2026-12-13'),
        draft().copyWith(gdNumber: '42'),
        draft().copyWith(bodyText: 'x' * (GdReport.maxBodyLength + 1)),
        entered().copyWith(bodyText: '  '),
        entered().copyWith(items: []),
        entered().copyWith(markedAtUtc: ''),
        entered().copyWith(status: GdReportStatus.voided),
        draft().copyWith(items: [draft().items.single.copyWith(position: 1)]),
        draft().copyWith(
          items: [
            draft().items.single,
            draft().items.single.copyWith(id: 2, position: 1),
          ],
        ),
      ]) {
        expect(() => invalid.validate(persisted: true), throwsFormatException);
      }
      final bad = Map<String, Object?>.from(draft().toMap())
        ..['status'] = 'invented';
      expect(
        () => GdReport.fromMap(bad, items: draft().items),
        throwsFormatException,
      );
      expect(
        () => entered()
            .copyWith(
              status: GdReportStatus.voided,
              voidReason: 'गलत चिह्न सुधारा',
              voidedAtUtc: time,
            )
            .validate(persisted: true),
        returnsNormally,
      );
    },
  );

  test('backup accepts retained snapshots after source change/deletion', () {
    expect(
      () => FullBackup.validateGdBackupRows(
        rowsFor(
          [entered()],
          sources: [
            source.copyWith(
              category: DakCategory.vehicleRelease,
              informationText: 'बदली सूचना',
            ),
          ],
        ),
      ),
      returnsNormally,
    );
    final unlinked = entered().copyWith(
      items: [entered().items.single.copyWith(clearDakLink: true)],
    );
    expect(
      () => FullBackup.validateGdBackupRows(rowsFor([unlinked], sources: [])),
      returnsNormally,
    );
    expect(() => FullBackup.validateGdBackupRows({}), returnsNormally);
  });

  test(
    'backup rejects broken live links, missing parents and repeated item IDs',
    () {
      final absentSource = rowsFor([entered()], sources: []);
      expect(
        () => FullBackup.validateGdBackupRows(absentSource),
        throwsFormatException,
      );
      final missingParent = rowsFor([entered()])..['gd_reports'] = [];
      expect(
        () => FullBackup.validateGdBackupRows(missingParent),
        throwsFormatException,
      );
      final duplicate = rowsFor([entered()]);
      duplicate['gd_report_items']!.add(
        Map.of(duplicate['gd_report_items']!.single),
      );
      expect(
        () => FullBackup.validateGdBackupRows(duplicate),
        throwsFormatException,
      );
      final wrongSerial = rowsFor([entered()]);
      wrongSerial['gd_report_items']!.single['source_serial'] =
          'DAK/2026/000099';
      expect(
        () => FullBackup.validateGdBackupRows(wrongSerial),
        throwsFormatException,
      );
    },
  );

  test('backup enforces explicit duplicate acknowledgements and retained references', () {
    expect(
      () =>
          FullBackup.validateGdBackupRows(rowsFor([entered(), entered(id: 2)])),
      throwsFormatException,
    );
    expect(
      () => FullBackup.validateGdBackupRows(
        rowsFor([
          entered(),
          entered(id: 2, acknowledged: [1]),
        ]),
      ),
      returnsNormally,
    );
    expect(
      () => FullBackup.validateGdBackupRows(
        rowsFor([
          entered(id: 2, acknowledged: [999]),
        ]),
      ),
      throwsFormatException,
    );
    expect(
      () => FullBackup.validateGdBackupRows(
        rowsFor([
          draft(),
          entered(id: 2, acknowledged: [1]),
        ]),
      ),
      throwsFormatException,
    );
    final voided = entered().copyWith(
      status: GdReportStatus.voided,
      voidReason: 'गलत चिह्न सुधारा',
      voidedAtUtc: time,
    );
    expect(
      () => FullBackup.validateGdBackupRows(
        rowsFor([
          voided,
          entered(id: 2, acknowledged: [1]),
        ]),
      ),
      returnsNormally,
    );
    expect(
      () => FullBackup.validateGdBackupRows(rowsFor([voided, entered(id: 2)])),
      returnsNormally,
    );
  });

  const backupId = '0123456789abcdef0123456789abcdef';
  Future<Map<String, dynamic>> payload({int schema = 20}) async {
    final rows = <String, dynamic>{
      for (final table in BackupManifest.tableNames) table: <dynamic>[],
      if (schema >= 20) ...rowsFor([entered()]),
    };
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

  Future<BackupInspection> verify(Map<String, dynamic> value) =>
      BackupManifest.verify(
        payload: value,
        expectedBackupId: backupId,
        maximumSchemaVersion: 20,
      );

  test(
    'schema20 backup authenticates GD text/snapshots and exposes counts',
    () async {
      final value = await payload();
      final inspection = await verify(value);
      expect(inspection.gdReportCount, 1);
      expect(inspection.gdItemCount, 1);
      value['tables']['gd_report_items'].single['information_text'] =
          'बदला पाठ';
      await expectLater(verify(value), throwsFormatException);
    },
  );

  test(
    'schema18/19 backups omit GD safely; schema20 requires both tables',
    () async {
      for (final schema in [18, 19]) {
        final old = await payload(schema: schema);
        for (final table in [
          'gd_reports',
          'gd_report_items',
          if (schema == 18) ...[
            'dak_records',
            'dak_attachments',
            'dak_sequences',
          ],
        ]) {
          (old['tables'] as Map).remove(table);
          (old['manifest']['entries'] as Map).remove(table);
        }
        final inspection = await verify(old);
        expect(inspection.gdReportCount, 0);
        expect(inspection.gdItemCount, 0);
      }
      final current = await payload();
      (current['tables'] as Map).remove('gd_report_items');
      (current['manifest']['entries'] as Map).remove('gd_report_items');
      await expectLater(verify(current), throwsFormatException);
    },
  );
}
