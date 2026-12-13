import 'dart:convert';

import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;
import 'package:flutter_test/flutter_test.dart';

const headers = [
  'सर्किल',
  'थाना',
  'क्र0सं0',
  'वाद सं0/एसटी नं0',
  'अपराध सं0',
  'धारा',
  'अभियुक्त का नाम',
  'मा0न्या0 का नाम',
  'मा0 न्या0 में संज्ञान का दिनांक',
  'अभियोग कमिट कराये जाने का दिनांक',
  'चार्ज फ्रेम\n (आरोप तय) कराया गया दिनांक',
  'कुल गवाहों की संख्या',
  'तलब गवाहों की संख्या',
  'मा0 न्यायलय में उपस्थित गवाहों की सं0',
  'परीक्षित कराये गये गवाहों की सं0',
  'परीक्षण हेतु शेष गवाहों की सं0',
  'समस्त गवाहों का विवरण नाम/पता',
  'गवाही हूई (हां/नहीं)',
  'नियत अग्रिम तिथि',
  'नियत तिथि पर तलब गवाह का नाम व पता',
  'पैरवी हेतु नामित अधिकारी का नाम व मो0 नं0',
  'अपडेट करने वाले कर्मी का नाम व पता',
  'पैरोकार के मो0नं0',
  'सजा का विवरण',
  'दोष्मुक्त का विवरण',
  'अन्य विवरण',
];

List<String> row(int i) => [
  'नमूना',
  'नमूना थाना',
  '$i',
  i == 12 ? '' : '$i/2025',
  '${100 + i} /25',
  'IPC 323, 504',
  'काल्पनिक अभियुक्त $i',
  'सीजेएम-18',
  '03.02.25',
  'कमिटल नहीं',
  i.isEven ? 'चार्ज नही बना' : '14.06.2025',
  '13',
  '2',
  '0',
  '1',
  '12',
  '1. काल्पनिक गवाह, पता\n2. अन्य नमूना',
  'नहीं',
  i == 12 ? '' : '26.11.2026',
  'काल्पनिक तलब गवाह',
  'काल्पनिक अधिकारी',
  'नमूना कर्मी',
  '0000000000',
  '-',
  '-',
  'मूल टिप्पणी',
];

void main() {
  test('Hindi 26-column CSV with 14 synthetic cases, BOM, multiline cells and short years', () {
    final csv =
        '\uFEFF${const ListToCsvConverter().convert([headers, for (var i = 1; i <= 14; i++) row(i)])}';
    for (final input in [csv, csv.replaceAll('\r\n', '\n')]) {
      final result = CaseSpreadsheetImport.decode(utf8.encode(input), 'csv');
      expect(result.issues, isEmpty);
      expect(result.rows.length, 14);
      final first = result.rows.first.item;
      expect(first.crimeNo, '101');
      expect(first.year, 2025);
      expect(first.mukadmaNo, '1/2025');
      expect(first.cognizanceDate, '2025-02-03');
      expect(first.chargeFrameDate, '2025-06-14');
      expect(first.nextDate, '2026-11-26');
      expect(first.remainingWitnesses, '12');
      expect(first.parties, contains('काल्पनिक अभियुक्त'));
      expect(first.remarks, contains('काल्पनिक गवाह, पता\n2. अन्य नमूना'));
      expect(first.remarks, contains('कमिटल नहीं'));
      expect(first.remarks, contains('मूल टिप्पणी'));
      expect(first.custodyStatus, isEmpty);
      expect(result.rows[1].item.chargeFrameDate, isEmpty);
      expect(result.rows[1].item.remarks, contains('चार्ज नही बना'));
      expect(result.rows[11].item.mukadmaNo, isEmpty);
      expect(result.rows[11].notes, isNotEmpty);
      expect(result.rows[11].item.nextDate, isEmpty);
    }
  });

  test('native app CSV remains supported without reusing old IDs or stripping leading zeros', () {
    const item = CaseModel(
      id: 123,
      thana: 'Example',
      mukadmaNo: '001/2025',
      crimeNo: '0007',
      year: 2025,
      sections: 'IPC 323',
      parties: 'Synthetic',
      courtName: 'CJM',
      caseStage: 'हाज़िरी',
      nextDate: '2026-11-26',
      fileCategory: 'General',
      remarks: 'original',
      priority: 'high',
      priorityReason: 'Synthetic priority reason',
      pendingSinceDate: '2025-03-09',
    );
    final csv = const ListToCsvConverter().convert([
      CaseModel.csvHeaders,
      item.toCsvRow(),
    ]);
    final result = CaseSpreadsheetImport.decode(utf8.encode(csv), 'csv');
    expect(result.issues, isEmpty);
    final actual = result.rows.single.item;
    expect(actual.toMap(), item.toMap()..remove('id'));
  });

  test('optional priority fields survive reordered native headers; older CSV defaults remain compatible', () {
    final imported = CaseSpreadsheetImport.fromSheets({
      'Reordered': [
        ['priority_reason', 'pending_since_date', 'crime_no', 'thana',
          'priority', 'year', 'mukadma_no'],
        ['Synthetic reason', '09/03/2025', '0007', 'Example',
          'high', '2025', '001/2025'],
      ],
      'Legacy': [
        ['mukadma_no', 'year', 'thana', 'crime_no'],
        ['002/2025', '2025', 'Example', '0008'],
      ],
    });
    expect(imported.issues, isEmpty);
    expect(imported.rows.length, 2);
    final current = imported.rows.first.item;
    expect(current.priority, 'high');
    expect(current.priorityReason, 'Synthetic reason');
    expect(current.pendingSinceDate, '2025-03-09');
    expect(current.crimeNo, '0007');
    final legacy = imported.rows.last.item;
    expect(legacy.priority, 'normal');
    expect(legacy.priorityReason, isEmpty);
    expect(legacy.pendingSinceDate, isEmpty);
  });

  test('multiple sheets, invalid rows and duplicate columns are reported without inventing values', () {
    final invalid = row(2)..[4] = 'broken';
    final result = CaseSpreadsheetImport.fromSheets({
      'A': [
        ['title'],
        headers,
        row(1),
        invalid,
      ],
      'B': [headers, row(3)],
      'C': [
        ['unrecognized'],
        ['value'],
      ],
      'D': [
        [...headers, 'FIR number'],
        [...row(4), '999'],
      ],
    });
    expect(result.rows.length, 4);
    expect(result.issues.length, 3);
    final invalidRow=result.rows[1];
    expect(invalidRow.item.crimeNo,isEmpty);
    expect(invalidRow.item.remarks,contains('broken'));
    final duplicate=result.rows.last;
    expect(duplicate.item.crimeNo,isEmpty);
    expect(duplicate.item.remarks,contains('999'));
  });

  test('inconsistent explicit year is rejected, not guessed from court registration', () {
    final result = CaseSpreadsheetImport.fromSheets({
      'A': [
        [...headers, 'अपराध वर्ष'],
        [...row(1), '2026'],
      ],
    });
    expect(result.rows.single.item.year,0);
    expect(result.rows.single.item.remarks,contains('2026'));
    expect(result.issues.single, contains('वर्ष अलग'));
  });

  test('Devanagari digits and invalid dates are handled safely', () {
    final result = CaseSpreadsheetImport.fromSheets({
      'A': [
        headers,
        (row(1)
          ..[4] = '००७/२५'
          ..[18] = '31.02.2026'),
      ],
    });
    expect(result.rows.single.item.crimeNo, '007');
    expect(result.rows.single.item.year, 2025);
    expect(result.rows.single.item.nextDate, isEmpty);
    expect(result.rows.single.item.remarks, contains('31.02.2026'));
  });

  test('read actual XLSX bytes with Hindi headers and typed Excel dates', () {
    final workbook = excel.Excel.createExcel();
    final sheet = workbook['Sheet1'];
    for (var j = 0; j < headers.length; j++) {
      sheet.updateCell(
        excel.CellIndex.indexByColumnRow(columnIndex: j, rowIndex: 0),
        excel.TextCellValue(headers[j]),
      );
      sheet.updateCell(
        excel.CellIndex.indexByColumnRow(columnIndex: j, rowIndex: 1),
        excel.TextCellValue(row(1)[j]),
      );
    }
    sheet.updateCell(
      excel.CellIndex.indexByColumnRow(columnIndex: 18, rowIndex: 1),
      excel.DateCellValue(year: 2026, month: 12, day: 22),
    );
    final result = CaseSpreadsheetImport.decode(workbook.save()!, 'xlsx');
    expect(result.issues, isEmpty);
    expect(result.rows.single.item.nextDate, '2026-12-22');
    expect(result.rows.single.item.crimeNo, '101');
  });

  test('reject empty or oversized inputs and unsupported formats', () {
    expect(
      () => CaseSpreadsheetImport.decode([], 'csv'),
      throwsFormatException,
    );
    expect(
      () => CaseSpreadsheetImport.decode([1, 2, 3], 'pdf'),
      throwsFormatException,
    );
    expect(
      () => CaseSpreadsheetImport.decode(
        List.filled(CaseSpreadsheetImport.maxBytes + 1, 0),
        'csv',
      ),
      throwsFormatException,
    );
  });

  test(
    'Excel formulas use only their cached text without evaluating the formula',
    () {
      final workbook = excel.Excel.createExcel();
      final sheet = workbook['Sheet1'];
      sheet.appendRow(headers.map(excel.TextCellValue.new).toList());
      sheet.appendRow(row(1).map(excel.TextCellValue.new).toList());
      sheet.updateCell(
        excel.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 1),
        const excel.FormulaCellValue('101&"/25"', cachedValue: '101/25'),
      );
      sheet.updateCell(
        excel.CellIndex.indexByColumnRow(columnIndex: 25, rowIndex: 1),
        const excel.FormulaCellValue('WEBSERVICE("https://example.invalid")'),
      );
      final result = CaseSpreadsheetImport.decode(workbook.save()!, 'xlsx');
      expect(result.issues, isEmpty);
      expect(result.rows.single.item.crimeNo, '101');
      expect(result.rows.single.item.year, 2025);
      expect(
        result.rows.single.item.remarks,
        contains('सूत्र का सुरक्षित परिणाम उपलब्ध नहीं'),
      );
      expect(result.rows.single.item.remarks, isNot(contains('WEBSERVICE')));
    },
  );
  test('repeated headers remap subsequent tables independently',(){
    final preview=CaseSpreadsheetImport.fromSheets({'A':[
      ['थाना','FIR No','धारा'],
      ['नमूना','007/25','323'],
      ['अपराध संख्या','धारा','थाना','विशेष सूचना'],
      ['008/25','504','दूसरा थाना','मूल सूचना'],
    ]});
    expect(preview.rows.length,2);
    expect(preview.rows.last.item.thana,'दूसरा थाना');
    expect(preview.rows.last.item.crimeNo,'008');
    expect(preview.rows.last.item.remarks,contains('विशेष सूचना: मूल सूचना'));
  });

  test('unknown headers may be manually mapped without losing raw cells',(){
    final preview=CaseSpreadsheetImport.fromSheets({'A':[
      ['स्थानीय प्रपत्र'],
      ['क्षेत्र','क्रमांक अपराध','विधि','अन्य'],
      ['नमूना','007/25','323','सुरक्षित रखें'],
    ]});
    expect(preview.rows,isEmpty);
    final mapped=CaseSpreadsheetImport.remap(preview,{
      'A':const CaseImportMapping(1,{0:'thana',1:'crime_no',2:'sections',3:null}),
    });
    expect(mapped.rows.single.item.crimeNo,'007');
    expect(mapped.rows.single.item.remarks,contains('अन्य: सुरक्षित रखें'));
  });

}
