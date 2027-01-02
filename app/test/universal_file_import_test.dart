import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:excel_plus/excel_plus.dart' as excel;
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/case_register_tools.dart';
import 'package:court_pairvi_register/models/person_details.dart';
import 'package:court_pairvi_register/utils/case_identity.dart';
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
  test('imported phone accepts explicit Indian country code without plus', () {
    expect(ImportedCasePerson.normalizedPhone('919876543210'), '9876543210');
    expect(ImportedCasePerson.normalizedPhone('+91 98765 43210'), '9876543210');
    expect(ImportedCasePerson.normalizedPhone('०९८७६५४३२१०'), '9876543210');
    expect(ImportedCasePerson.normalizedPhone('929876543210'), isNull);
  });
  test('labelled witness phone keeps a spaced Indian country code', () {
    for (final number in ['91 98765 43210', '+91 98765 43210', '९१ ९८७६५ ४३२१०']) {
      final person = ImportedCasePerson.parse('राम नमूना मोबाइल: $number', witness: true).single;
      expect(person.phone, '9876543210');
      expect(person.name, 'राम नमूना');
    }
  });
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
  test('FIR matching handles explicit station labels without merging different stations', () {
    final base = record.copyWith(thana: 'जैदपुर');
    for (final station in ['थाना:जैदपुर', 'थाना : जैदपुर', 'पुलिस स्टेशन-जैदपुर']) {
      expect(CaseImportMerge.sameFir(base, base.copyWith(thana: station)), isTrue);
    }
    expect(CaseImportMerge.sameFir(base, base.copyWith(thana: 'थानापुर')), isFalse);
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
  test('officer CSV protects formulas after control and byte-order characters', () {
    expect(OfficerTableExport.safeCsvValue('\u0001=1+1'), "'\u0001=1+1");
    expect(OfficerTableExport.safeCsvValue('\ufeff@SUM(A1)'), "'\ufeff@SUM(A1)");
    expect(OfficerTableExport.safeCsvValue("'existing"), "'existing");
    expect(OfficerTableExport.safeCsvValue('मुकदमा 12/2026'), 'मुकदमा 12/2026');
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

  test('same table may group FIR-only rows; known different FIR districts never merge',(){
    final preview=CaseSpreadsheetImport.fromSheets({'Sheet':[
      ['PS','District','FIR No','Act/Section','Total Accused'],
      ['नमूना','जनपद प्रथम','7/25','323','प्रथम नमूना'],
      ['नमूना','जनपद प्रथम','007/25','323','द्वितीय नमूना'],
      ['नमूना','जनपद द्वितीय','7/25','323','तृतीय नमूना'],
    ]});
    final a=preview.rows[0],b=preview.rows[1],c=preview.rows[2];
    expect(a.sourceTable,b.sourceTable);
    expect(CaseImportMerge.sameBatchCase(a.item,b.item),isTrue);
    expect(CaseImportMerge.sameBatchCase(a.item,c.item),isFalse);
    expect(CaseIdentity.districts(a.item.remarks),isNotEmpty);
    expect(CaseImportMerge.identityConflict(a.item,c.item),isTrue);
  });

  test('same-name person needs corroboration before adding missing detail',(){
    final before=<String,Object?>{'name':'नमूना साक्षी','relative_name':'प्रथम पिता','phone':''};
    const wrong=ImportedCasePerson(witness:true,name:'नमूना साक्षी',
      details:PersonDetails(relativeName:'द्वितीय पिता'));
    const same=ImportedCasePerson(witness:true,name:'नमूना साक्षी',
      phone:'9000000000',details:PersonDetails(relativeName:'प्रथम पिता'));
    const bare=ImportedCasePerson(witness:true,name:'नमूना साक्षी');
    expect(CaseImportMerge.possiblePerson(before,wrong),isTrue);
    expect(CaseImportMerge.strongPerson(before,wrong),isFalse);
    expect(CaseImportMerge.strongPerson(before,same),isTrue);
    expect(CaseImportMerge.personPatch(before,same)['phone'],'9000000000');
    expect(CaseImportMerge.strongPerson(before,bare),isFalse);
    expect(ImportedCasePerson.parse('१५',witness:true),isEmpty);
  });

  test('unknown case outcome has hearing work but is not assigned pending status',(){
    expect(CaseRegisterTools.needsHearingReview(''),isTrue);
    expect(CaseRegisterTools.needsHearingReview('लंबित'),isTrue);
    expect(CaseRegisterTools.needsHearingReview('सज़ा (Conviction)'),isFalse);
    expect(CaseRegisterTools.needsHearingReview('दोषमुक्ति (Acquittal)'),isFalse);
    expect(CaseRegisterTools.validPartialIdentity(thana:'',crimeNo:'',year:null,
      cnr:'ABCD000000012025'),isTrue);
    expect(CaseImportMerge.validateFields({'year':'invalid','next_date':'2026-02-30',
      'remaining_witnesses':'-5','case_stage':'invalid'}).length,4);
  });

  test('known disposal cannot be modified by imported notes',(){
    final existing=record.copyWith(disposalStatus:'सज़ा (Conviction)',disposalNote:'');
    final incoming=record.copyWith(disposalStatus:'दोषमुक्ति (Acquittal)',disposalNote:'अलग विवरण');
    expect(CaseImportMerge.casePatch(existing,incoming,{'disposal_status','disposal_note'}),isEmpty);
  });

  test('selected CSV and XLSX reimport the same existing case and people fields',(){
    final report=OfficerReportRecord(record,
      accused:[const AccusedItem(caseId:1,name:'प्रथम नमूना',details:PersonDetails(relativeName:'नमूना पिता'))],
      witnesses:[const WitnessItem(caseId:1,name:'नमूना गवाह',role:'साक्षी',phone:'9000000000')]);
    const columns={OfficerReportColumn.thana,OfficerReportColumn.crimeNo,
      OfficerReportColumn.year,OfficerReportColumn.caseNo,OfficerReportColumn.courtName,
      OfficerReportColumn.sections,OfficerReportColumn.nextDate,OfficerReportColumn.remarks,
      OfficerReportColumn.accusedName,OfficerReportColumn.accusedRelative,
      OfficerReportColumn.witnessName,OfficerReportColumn.witnessPhone};
    for(final format in ['csv','xlsx']){
      final bytes=format=='csv'?OfficerTableExport.csv([report],columns):OfficerTableExport.xlsx([report],columns);
      final row=CaseSpreadsheetImport.decode(bytes,format).rows.single;
      expect(row.item.crimeNo,record.crimeNo);
      expect(row.item.year,record.year);
      expect(row.item.nextDate,record.nextDate);
      expect(row.item.remarks,contains(record.remarks));
      expect(row.people.where((p)=>!p.witness).single.details.relativeName,'नमूना पिता');
      expect(row.people.where((p)=>p.witness).single.phone,'9000000000');
      expect(CaseImportMerge.exact(record,row.item),isTrue);
    }
  });

  test('large sparse XLSX dimensions are refused before dense decoding',(){
    final archive=Archive();
    void add(String name,String value){
      final data=utf8.encode(value);
      archive.addFile(ArchiveFile(name,data.length,data));
    }
    add('xl/workbook.xml','<workbook xmlns:r="urn:rels"><sheets><sheet name="A" r:id="r1"/></sheets></workbook>');
    add('xl/_rels/workbook.xml.rels','<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>');
    add('xl/worksheets/sheet1.xml','<worksheet><dimension ref="A1:XFD1048576"/></worksheet>');
    final List<int>? bytes=ZipEncoder().encode(archive);
    expect(()=>CaseImportDocument.xlsxMerges(bytes!),throwsFormatException);
  });

  test('malformed explicit year is not silently replaced by FIR suffix',(){
    final row=CaseSpreadsheetImport.fromSheets({'A':[
      ['PS','FIR No','वर्ष','धारा'],
      ['नमूना','7/25','अस्पष्ट वर्ष','323'],
    ]}).rows.single;
    expect(row.item.year,0);
    expect(row.item.remarks,contains('अस्पष्ट वर्ष'));
    expect(CaseImportMerge.validSourceIdentity(row.item),isFalse);
  });
  test('source district missing on one side requires manual case review',(){
    final a=record.copyWith(remarks:'${CaseIdentity.districtLabel}नमूना जनपद');
    expect(CaseImportMerge.exact(a,record),isTrue);
    expect(CaseImportMerge.safeAutomaticMatch(a,record),isFalse);
    expect(CaseImportMerge.safeAutomaticMatch(a,a),isTrue);
  });
  test('invalid priority reason does not create an uneditable case',(){
    final item=CaseSpreadsheetImport.fromSheets({'A':[
      ['PS','FIR No','priority','धारा'],
      ['नमूना','7/25','high','323'],
    ]}).rows.single.item;
    expect(item.priority,'normal');
    expect(item.remarks,contains('मूल प्राथमिकता: high'));
    expect(CaseImportMerge.validateFields(item.toMap()),isEmpty);
  });

}
