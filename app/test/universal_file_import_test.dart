import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:excel_plus/excel_plus.dart' as excel;
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/officer_report_columns.dart';
import 'package:court_pairvi_register/services/case_import_document.dart';
import 'package:court_pairvi_register/services/case_import_draft.dart';
import 'package:court_pairvi_register/services/case_import_merge.dart';
import 'package:court_pairvi_register/services/case_import_people.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/services/officer_table_export.dart';

const record = CaseModel(id:1, thana:'नमूना थाना',mukadmaNo:'12/2025',
  crimeNo:'0007',year:2025,sections:'323 IPC',parties:'नमूना',
  courtName:'नमूना न्यायालय',caseStage:'साक्ष्य',nextDate:'2026-12-21',
  fileCategory:'General',remarks:'मूल टिप्पणी');

List<int> wordFixture(List<List<String>> rows) {
  String cell(String text)=>'<w:tc><w:p><w:r><w:t>$text</w:t></w:r></w:p></w:tc>';
  final xml='<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:tbl>'
      '${rows.map((r)=>"<w:tr>${r.map(cell).join()}</w:tr>").join()}</w:tbl></w:body></w:document>';
  final bytes=utf8.encode(xml);
  final archive=Archive()..addFile(ArchiveFile('word/document.xml',bytes.length,bytes));
  // List<int>.from also accepts Uint8List; no dependency on the concrete encoder type.
  final List<int>? encoded=ZipEncoder().encode(archive);
  if(encoded==null)throw StateError('Fixture ZIP failed');
  return List<int>.of(encoded);
}

void main() {
  test('DOCX table imports available fields and retains unknown columns',(){
    final result=CaseSpreadsheetImport.decode(wordFixture([
      ['थाना','मु0 अ0 सं0','धारा','बनाम','अग्रिम तिथि','विशेष विवरण'],
      ['नमूना थाना','007/25','323 IPC','नमूना अभियुक्त','21/12/26','मूल सूचना'],
    ]),'docx');
    expect(result.issues,isEmpty);
    final row=result.rows.single;
    expect(row.item.crimeNo,'007');
    expect(row.item.year,2025);
    expect(row.item.nextDate,'2026-12-21');
    expect(row.item.remarks,contains('विशेष विवरण: मूल सूचना'));
    expect(row.people.single.name,'नमूना अभियुक्त');
    expect(row.sourceFields,contains('remarks'));
  });

  test('explicit vertical merged accused applies only to covered rows',(){
    final result=CaseSpreadsheetImport.fromSheets({
      'A':[
        ['नाम पता अभियुक्त','निवास का थाना','','','चार्ज फ्रेम दिनांक'],
        ['','','मु0अ0सं0','थाना',''],
        ['नमूना व्यक्ति पुत्र नमूना पिता','निवास थाना','12/25','FIR थाना','1/2/25'],
        ['','','13/25','FIR थाना',''],
        ['','','14/25','FIR थाना',''],
      ],
    },merges:{'A':[const ImportCellMerge(2,3,0),const ImportCellMerge(2,3,1)]});
    expect(result.rows.length,3);
    expect(result.rows[0].people.single.name,'नमूना व्यक्ति');
    expect(result.rows[1].people.single.name,'नमूना व्यक्ति');
    expect(result.rows[2].people,isEmpty);
    expect(result.rows.every((r)=>r.item.thana=='FIR थाना'),isTrue);
  });

  test('real XLSX merged cell and leading zero FIR',(){
    final workbook=excel.Excel.createExcel();
    final sheet=workbook['Sheet1'];
    for(final r in [
      ['PS','FIR No','Act/Section','Total Accused'],
      ['नमूना','007/2025','323','नमूना व्यक्ति'],
      ['नमूना','008/2025','504',''],
    ]) {
      sheet.appendRow(r.map(excel.TextCellValue.new).toList());
    }
    sheet.merge(excel.CellIndex.indexByString('D2'),excel.CellIndex.indexByString('D3'));
    final result=CaseSpreadsheetImport.decode(workbook.save()!,'xlsx');
    expect(result.rows.length,2);
    expect(result.rows[0].item.crimeNo,'007');
    expect(result.rows[1].people.single.name,'नमूना व्यक्ति');
  });

  test('witness list handles numbering and preserves unknown evidence',(){
    final source='1. राम नमूना पुत्र श्याम नमूना निवासी ग्राम नमूना 2. सीता नमूना पत्नी मोहन नमूना - गवाही पूर्ण';
    final list=ImportedCasePerson.parse(source,witness:true);
    expect(list.length,2);
    expect(list.first.details.relativeName,'श्याम नमूना');
    expect(list.first.examStatus,isEmpty);
    expect(list.last.examStatus,'परीक्षित');
    expect(ImportedCasePerson.parse('कोर्ट में फाइल नही मिल रही है',witness:true),isEmpty);
    expect(ImportedCasePerson.parse('15',witness:false),isEmpty);
  });

  test('UTF-16 semicolon CSV and explicit pending versus FR',(){
    const text='PS;FIR No;Act/Section;Status;मा0न्या0 में वर्तमान स्थिति\r\nनमूना;7/25;323;FR;विचाराधीन न्यायालय';
    final bytes=<int>[255,254,for(final c in text.codeUnits)...[c&255,c>>8]];
    final row=CaseSpreadsheetImport.decode(bytes,'csv').rows.single;
    expect(row.item.disposalStatus,'लंबित');
    expect(row.item.remarks,contains('Status: FR'));
    expect(row.item.chargesheetDate,isEmpty);
  });

  test('partial identity is reviewable, but unsafe save is blocked',(){
    final row=CaseSpreadsheetImport.fromSheets({'A':[
      ['PS','FIR No','धारा'],['नमूना','','323'],
    ]}).rows.single;
    expect(row.notes,isNotEmpty);
    expect(CaseImportMerge.validIdentity(row.item),isFalse);
    expect(CaseImportMerge.validIdentity(row.item.copyWith(cnrNo:'ABCD000000012025')),isTrue);
  });

  test('merge only missing fields unless reviewed, deduplicates remarks',(){
    final incoming=record.copyWith(nextDate:'2026-12-30',prosecutionOfficer:'नमूना अधिकारी',
      remarks:'मूल टिप्पणी\nनई सूचना');
    final fields={'next_date','prosecution_officer','remarks'};
    final patch=CaseImportMerge.casePatch(record,incoming,fields);
    expect(patch.containsKey('next_date'),isFalse);
    expect(patch['prosecution_officer'],'नमूना अधिकारी');
    expect(patch['remarks'],'मूल टिप्पणी\n\nनई सूचना');
    final approved=CaseImportMerge.casePatch(record,incoming,fields,
      approvedPrevious:{'next_date':record.nextDate});
    expect(approved['next_date'],'2026-12-30');
    final updated=CaseModel.fromMap({...record.toMap(),...patch});
    expect(CaseImportMerge.casePatch(updated,incoming,fields),isEmpty);
    expect(CaseImportMerge.exact(record,record.copyWith(crimeNo:'7')),isTrue);
    expect(CaseImportMerge.exact(record,record.copyWith(mukadmaNo:'13/2025')),isFalse);
  });

  test('selected CSV and XLSX include no unselected data and text is not a formula',(){
    final records=[OfficerReportRecord(record.copyWith(remarks:'=1+1'))];
    const columns={OfficerReportColumn.crimeNo,OfficerReportColumn.remarks};
    final csv=utf8.decode(OfficerTableExport.csv(records,columns));
    expect(csv,contains('0007'));
    expect(csv,contains("'=1+1"));
    expect(csv,isNot(contains('नमूना थाना')));
    final sheet=excel.Excel.decodeBytes(OfficerTableExport.xlsx(records,columns))['Sheet1'];
    expect(sheet.rows[1][0]!.value.toString(),'0007');
    expect(sheet.rows[1][1]!.value,isA<excel.TextCellValue>());
    expect(sheet.rows[1][1]!.value.toString(),'=1+1');
  });
  test('separate numbered person columns align only when unambiguous',(){
    final result=CaseSpreadsheetImport.fromSheets({'A':[
      ['PS','FIR No','Act/Section','गवाह का नाम','गवाह के पिता का नाम','गवाह का पता','गवाह की परीक्षा की स्थिति'],
      ['नमूना','7/25','323','1. प्रथम नमूना\n2. द्वितीय नमूना','1. प्रथम पिता\n2. द्वितीय पिता','अस्पष्ट पता','1. परीक्षित\n2. अपरीक्षित'],
    ]});
    final persons=result.rows.single.people;
    expect(persons.length,2);
    expect(persons.first.details.relativeName,'प्रथम पिता');
    expect(persons.last.details.relativeName,'द्वितीय पिता');
    expect(persons.first.details.residence,isEmpty);
    expect(persons.first.examStatus,'परीक्षित');
    expect(persons.last.examStatus,'अपरीक्षित');
    expect(result.rows.single.item.remarks,contains('अस्पष्ट पता'));
  });
  test('draft payload preserves incomplete source and does not invent status',(){
    final row=CaseSpreadsheetImport.fromSheets({'A':[
      ['PS','FIR No','धारा','गवाह का नाम','अतिरिक्त'],
      ['नमूना','','323','प्रथम नमूना','अधूरी सूचना'],
    ]}).rows.single;
    final payload=CaseImportDraft.payload(row);
    expect(payload['version'],1);
    expect(payload['fields']['year'],'');
    expect(payload['fields']['custodyStatus'],'');
    expect(payload['fields']['remarks'],contains('अधूरी सूचना'));
    expect(payload['witnesses'][0]['name'],'प्रथम नमूना');
    expect(payload['witnesses'][0]['examStatus'],'');
  });
  test('same CNR with conflicting FIR requires review',(){
    final a=record.copyWith(cnrNo:'ABCD000000012025');
    final other=a.copyWith(crimeNo:'99');
    expect(CaseImportMerge.exact(a,other),isTrue);
    expect(CaseImportMerge.identityConflict(a,other),isTrue);
  });

}
