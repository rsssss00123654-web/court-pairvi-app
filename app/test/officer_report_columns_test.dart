import 'dart:convert';

import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/officer_report_columns.dart';
import 'package:court_pairvi_register/models/person_details.dart';
import 'package:court_pairvi_register/utils/officer_report_pdf.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';

class MemoryStore implements SecureValueStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async { values[key] = value; }
}

const item = CaseModel(id: 1, mukadmaNo: '123/2026', crimeNo: '25',
  year: 2026, sections: 'IPC 323', parties: 'राज्य बनाम नमूना',
  courtName: 'CJM-18', caseStage: 'गवाही', nextDate: '2026-12-15',
  fileCategory: 'General', cnrNo: 'UPXX010012342026', thana: 'नमूना थाना',
  cognizanceDate: '2025-04-03', remarks: 'गोपनीय टिप्पणी');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('form fields have unique selectable IDs and cover case values', () {
    final columns = OfficerReportColumn.values;
    expect(columns.map((c) => c.name).toSet().length, columns.length);
    expect(columns.map((c) => c.label).toSet().length, columns.length);
    expect(columns.where((c) => c.group == OfficerReportGroup.proforma).length, 8);
    // User-facing case values plus serial number replace the internal ID.
    expect(columns.where((c) => c.group != OfficerReportGroup.accused &&
        c.group != OfficerReportGroup.witness).length,
        CaseModel.csvHeaders.length);
    expect(OfficerReportColumns.defaults.length, 13);
    expect(columns.length, 48);
  });

  test('saved selection restores exact IDs including empty selection', () async {
    final store = MemoryStore();
    expect(await OfficerReportColumns.load(store), OfficerReportColumns.defaults);
    const chosen = {OfficerReportColumn.cnr, OfficerReportColumn.cognizanceDate};
    await OfficerReportColumns.save(store, chosen);
    expect(await OfficerReportColumns.load(store), chosen);
    await OfficerReportColumns.save(store, {});
    expect(await OfficerReportColumns.load(store), isEmpty);
    expect(OfficerReportColumns.decode('broken'), isEmpty);
    expect(OfficerReportColumns.decode('["unknown","caseNo"]'),
        {OfficerReportColumn.caseNo});
  });

  test('only selected related data is loaded; no names added to phone column', () async {
    final reads = <int>[];
    final records = await OfficerReportRecord.load(
      cases: [item.copyWith(id: 9)],
      columns: {OfficerReportColumn.witnessPhone},
      loadAccused: (_) async => throw StateError('unselected read'),
      loadWitnesses: (id) async {
        reads.add(id);
        return [
          WitnessItem(caseId: id, name: 'Secret name', role: 'PW-1', phone: '123'),
          WitnessItem(caseId: id, name: 'Other name', role: 'PW-2'),
          WitnessItem(caseId: id, name: 'Archived', role: 'PW-3',
            phone: '456', archivedAtUtc: '2026-01-01'),
        ];
      },
    );
    expect(reads, [9]);
    final band = OfficerReportPdf.bands({OfficerReportColumn.witnessPhone}).single;
    expect(band.headers, ['साक्षी का मोबाइल नंबर']);
    expect(band.values(records.single, 0), ['1. 123\n2. —']);
  });

  test('related read failure or mismatched case prevents export', () async {
    Future<List<OfficerReportRecord>> load(Future<List<AccusedItem>> Function(int) read) =>
      OfficerReportRecord.load(cases: [item], columns: {OfficerReportColumn.accusedName},
        loadAccused: read, loadWitnesses: (_) async => []);
    await expectLater(load((_) async => throw StateError('read failed')), throwsStateError);
    await expectLater(load((_) async => [const AccusedItem(caseId: 99, name: 'Other')]),
      throwsStateError);
  });

  test('selected case and proforma values are exact; no fallback leaks stage', () {
    const record = OfficerReportRecord(item, accused: [
      AccusedItem(caseId: 1, name: 'नाम एक',
        details: PersonDetails(relativeName: 'पिता', residence: 'पता')),
      AccusedItem(caseId: 1, name: 'नाम दो'),
    ]);
    final columns = {OfficerReportColumn.caseNo, OfficerReportColumn.cognizanceDate,
      OfficerReportColumn.nextAction};
    final band = OfficerReportPdf.bands(columns).single;
    expect(band.values(record, 0), ['123/2026', '03-04-2025', '']);
    expect(record.value(OfficerReportColumn.accusedRelative, 0), '1. पिता\n2. —');
    expect(record.value(OfficerReportColumn.accusedName, 0), '1. नाम एक\n2. नाम दो');
    expect(record.value(OfficerReportColumn.accusedAddress, 0), '1. पता\n2. —');
  });

  test('orientation and column bands preserve all and only selected columns', () {
    expect(OfficerReportPdf.pageFormat(4), PdfPageFormat.a4);
    expect(OfficerReportPdf.pageFormat(5).width,
        greaterThan(OfficerReportPdf.pageFormat(5).height));
    final all = OfficerReportColumn.values.toSet();
    final bands = OfficerReportPdf.bands(all);
    expect(bands.expand((b) => b.columns), OfficerReportColumn.values);
    for (final band in bands) {
      expect(band.columns.length, lessThanOrEqualTo(6));
      expect(band.widths.every((w) => w >= 90), isTrue);
      expect(band.widths.reduce((a,b) => a+b),
        closeTo(PdfPageFormat.a4.landscape.width - 48, 0.01));
    }
    expect(() => OfficerReportPdf.bands({}), throwsArgumentError);
  });

  test('continuation rows preserve long Hindi content', () {
    final long = List.filled(100, 'क्षत्रिय प्राधिकारी गवाही तामील\n').join();
    final chunks = OfficerReportPdf.splitCell(long, maxClusters: 40);
    expect(chunks.length, greaterThan(1));
    expect(chunks.join(), long);
    final record = OfficerReportRecord(item.copyWith(remarks: long));
    final band = OfficerReportPdf.bands({OfficerReportColumn.remarks}).single;
    expect(band.rows(record, 0).map((r) => r.single).join(), long);
  });

  test('Hindi PDF renders selected narrow, wide and long multi-person reports', () async {
    final record = OfficerReportRecord(item.copyWith(
      remarks: List.filled(60, 'क्षत्रिय नियुक्ति प्राधिकारी गवाही तामील').join('\n')),
      accused: List.generate(10, (i) => AccusedItem(caseId: 1, name: 'अभियुक्त ${i+1}')),
      witnesses: List.generate(20, (i) => WitnessItem(caseId: 1, name: 'साक्षी ${i+1}', role: 'PW-${i+1}')),
    );
    for (final columns in [
      {OfficerReportColumn.caseNo, OfficerReportColumn.nextDate},
      OfficerReportColumn.values.toSet(),
    ]) {
      final bytes = await OfficerReportPdf.build(records: [record],
        columns: columns, reportDate: '12-12-2026');
      expect(bytes.length, greaterThan(1000));
      expect(bytes.sublist(0,5), ascii.encode('%PDF-'));
    }
  });
}
