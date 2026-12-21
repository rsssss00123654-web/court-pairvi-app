import 'dart:convert';

import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/services/case_import_merge.dart';
import 'package:court_pairvi_register/services/case_import_people.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'embedded and separate Hindi mobile keep address and PNO independent',
    () {
      final parsed = CaseSpreadsheetImport.decode(
        utf8.encode(
          'PS;FIR No;गवाह का नाम;गवाह का मोबाइल नंबर;साक्षी का PNO\n'
          'नमूना;7/2025;नमूना प्रथम पति राम प्रसाद निवासी उदाहरण ग्राम मोबाइल ९००००००००१;;००१२३४५६\n'
          'नमूना;8/2025;नमूना द्वितीय PNO ००२३४५६७;९००००००००२;',
        ),
        'csv',
      );
      final a = parsed.rows[0].people.single;
      final b = parsed.rows[1].people.single;
      expect(a.name, 'नमूना प्रथम PNO 00123456');
      expect(a.phone, '9000000001');
      expect(a.details.residence, 'उदाहरण ग्राम');
      expect(a.details.relativeName, 'राम प्रसाद');
      expect(b.name, 'नमूना द्वितीय PNO 00234567');
      expect(b.phone, '9000000002');
    },
  );

  test('Hindi numbered separate PNOs align per witness; inconsistent contacts remain for review', () {
    final results = CaseSpreadsheetImport.fromSheets({
      'CSV': [
        ['PS', 'FIR No', 'गवाह का नाम', 'गवाह का मोबाइल नंबर', 'गवाह का PNO'],
        [
          'नमूना',
          '7/2025',
          '१. नमूना प्रथम\n२. नमूना द्वितीय',
          '१. ९००००००००१\n२. ९००००००००२',
          '१. ००१२३४५६\n२. ००२३४५६७',
        ],
        [
          'नमूना',
          '9/2025',
          'नमूना तृतीय PNO 00123456 मोबाइल ९००००००००१',
          '9000000002',
          '00234567',
        ],
      ],
    });
    expect(results.rows[0].people.map((p) => p.name), [
      'नमूना प्रथम PNO 00123456',
      'नमूना द्वितीय PNO 00234567',
    ]);
    expect(results.rows[0].people.map((p) => p.phone), [
      '9000000001',
      '9000000002',
    ]);
    final conflict = results.rows[1];
    expect(conflict.people.single.name, 'नमूना तृतीय');
    expect(conflict.people.single.phone, isEmpty);
    expect(conflict.notes.join('\n'), contains('दो अलग PNO'));
    expect(conflict.notes.join('\n'), contains('दो अलग मोबाइल'));
    expect(conflict.item.remarks, contains('00234567'));
  });

  test('invalid inline mobile is not copied into the address; Hindi country code works', () {
    final bad = ImportedCasePerson.parse(
      'नमूना व्यक्ति निवासी उदाहरण ग्राम मोबाइल १२३४५',
      witness: true,
    ).single;
    expect(bad.phone, isEmpty);
    expect(bad.details.residence, 'उदाहरण ग्राम');
    final good = ImportedCasePerson.parse(
      'नमूना व्यक्ति निवासी उदाहरण ग्राम मोबाइल नंबर +९१ ९०००० ००००१',
      witness: true,
    ).single;
    expect(good.phone, '9000000001');
    expect(good.details.residence, 'उदाहरण ग्राम');
  });

  test(
    'current stage heading maps evidence but not a separate disposal status',
    () {
      final parsed = CaseSpreadsheetImport.fromSheets({
        'CSV': [
          ['PS', 'FIR No', 'वर्तमान स्थिति'],
          ['नमूना', '7/2025', 'साक्ष्य'],
          ['नमूना', '8/2025', 'case disposed'],
        ],
      });
      expect(parsed.rows[0].item.caseStage, 'साक्ष्य');
      expect(parsed.rows[0].item.disposalStatus, isEmpty);
      expect(parsed.rows[1].item.caseStage, isEmpty);
      expect(parsed.rows[1].item.disposalStatus, isEmpty);
      expect(parsed.rows[1].item.remarks, contains('case disposed'));
    },
  );

  test('equal PNO with different names blocks contact updates; reviewed safe PNO fills existing name only', () {
    const incoming = ImportedCasePerson(
      witness: true,
      name: 'नमूना व्यक्ति PNO 00123456',
      phone: '9000000001',
    );
    const other = {'name': 'अलग व्यक्ति PNO 00123456', 'phone': ''};
    expect(CaseImportMerge.possiblePerson(other, incoming), isTrue);
    expect(CaseImportMerge.pnoNameConflict(other, incoming), isTrue);
    expect(
      CaseImportMerge.conflictingPersonPnos([
        incoming,
        const ImportedCasePerson(
          witness: true,
          name: 'अलग व्यक्ति PNO 00123456',
        ),
      ]),
      {(witness: true, pno: '00123456')},
    );
    expect(CaseImportMerge.strongPerson(other, incoming), isFalse);
    expect(CaseImportMerge.personPatch(other, incoming), isEmpty);

    const old = {'name': 'नमूना व्यक्ति', 'phone': '9000000001'};
    expect(CaseImportMerge.personPatch(old, incoming), isEmpty);
    expect(CaseImportMerge.personPatch(old, incoming.withPnoReview(true)), {
      'name': 'नमूना व्यक्ति PNO 00123456',
    });

    const differentPhone = {'name': 'नमूना व्यक्ति', 'phone': '9000000002'};
    expect(
      CaseImportMerge.personPatch(differentPhone, incoming.withPnoReview(true)),
      isEmpty,
    );
    const weak = {'name': 'नमूना व्यक्ति', 'phone': ''};
    final patch = CaseImportMerge.personPatch(
      weak,
      incoming.withPnoReview(true),
    );
    expect(patch.containsKey('name'), isFalse);
  });

  test('same-table hearing conflicts pause all matching rows; equal or blank dates remain importable', () {
    final parsed = CaseSpreadsheetImport.fromSheets({
      'CSV': [
        ['PS', 'FIR No', 'Next Date', 'गवाह का नाम'],
        ['नमूना', '7/2025', '2026-12-27', 'नमूना प्रथम'],
        ['नमूना', '007/2025', '2026-12-30', 'नमूना द्वितीय'],
        ['नमूना', '7/2025', '', 'नमूना तृतीय'],
      ],
    });
    final rows = parsed.rows
        .map((r) => (item: r.item, sourceTable: r.sourceTable))
        .toList();
    final conflicts = CaseImportMerge.batchHearingConflicts(rows);
    expect(conflicts.keys, [0, 1, 2]);
    expect(
      conflicts.values.every(
        (dates) => dates.join('/') == '2026-12-27/2026-12-30',
      ),
      isTrue,
    );
    expect(CaseImportMerge.batchHearingConflicts([rows[0], rows[2]]), isEmpty);
    final equal = (
      item: rows[1].item.copyWith(nextDate: rows[0].item.nextDate),
      sourceTable: rows[1].sourceTable,
    );
    expect(
      CaseImportMerge.batchHearingConflicts([rows[0], equal, rows[2]]),
      isEmpty,
    );
  });

  test(
    'separate confirmed CNRs never collapse and same CNR conflicts span sheets',
    () {
      const a = CaseModel(
        sections: '',
        parties: '',
        caseStage: '',
        fileCategory: '',
        thana: 'नमूना',
        crimeNo: '7',
        year: 2025,
        mukadmaNo: '12/2025',
        courtName: 'CJM',
        cnrNo: 'ABCD000000012025',
        nextDate: '2026-12-27',
      );
      final same = a.copyWith(nextDate: '2026-12-30');
      final separate = same.copyWith(cnrNo: 'ABCD000000022025');
      expect(
        CaseImportMerge.batchHearingConflicts([
          (item: a, sourceTable: 'A'),
          (item: separate, sourceTable: 'A'),
        ]),
        isEmpty,
      );
      expect(
        CaseImportMerge.batchHearingConflicts([
          (item: a, sourceTable: 'A'),
          (item: same, sourceTable: 'B'),
        ]).keys,
        [0, 1],
      );
    },
  );
}
