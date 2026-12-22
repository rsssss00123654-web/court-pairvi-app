import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/dak_auto_learning.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/dak_person_edit.dart';
import 'package:court_pairvi_register/utils/flexible_paste_text.dart';
import 'package:court_pairvi_register/utils/portable_preferences.dart';
import 'package:court_pairvi_register/utils/smart_parser_core.dart';
import 'support/dak_learning_store.dart';

void main() {
  test('new multilingual headings and scalar clipboard rows work in both forms', () {
    const body = 'mukadma sankhya\n35/2026\napradh sankhya: 19/2026\n'
        'date of next hearing: 15 Dec 2026';
    final caseDraft = CaseTextEntry.parse(body);
    expect(caseDraft.proposal.value('case_no'), '35/2026');
    expect(caseDraft.proposal.value('next_date'), '2026-12-15');
    final dak = DakIntakeService.fromText('साक्षी सम्मन\n$body').single;
    expect(dak.fields['case_no'], '35/2026');
    expect(dak.fields['crime_no'], '19/2026');
    expect(dak.fields['next_date'], '2026-12-15');
    expect(dak.originalText, contains('mukadma sankhya\n35/2026'));
  });

  test('semicolon clipboard preserves columns; no guessing a vertical identity', () {
    final parts = FlexiblePasteText.scan('मुकदमा संख्या;अपराध संख्या\n12/2026;7/2026');
    final table = parts.single as PasteTable;
    expect(table.rows.single, ['12/2026', '7/2026']);
    final unknown = FlexiblePasteText.scan('नाम\nनमूना व्यक्ति\nतारीख पेशी\nअज्ञात');
    expect(unknown, hasLength(4));
    expect(SmartParserCore.caseNumber('３５／२०२६'), '35/2026');
    expect(SmartParserCore.isoDate('15-Dec-2026'), '2026-12-15');
    expect(SmartParserCore.isoDate('31-Feb-2026'), isNull);
    expect(SmartParserCore.nearLabel('case nuber', 'case nuebr'), isTrue);
    expect(CaseSpreadsheetImport.detectColumn('mukadma sankhya'), 'mukadma_no');
    expect(CaseSpreadsheetImport.detectColumn('name of witness'), 'witness_source');
    expect(CaseSpreadsheetImport.detectColumn('pita ka naam'), isNull);
  });

  test('Case learns a uniquely confirmed unknown hearing label on save', () async {
    final store = TestDakLearningStore();
    const source = 'मुकदमा संख्या: 12/2026\nसुनवाई दिवस: 25/01/2027';
    await CaseTextEntry.learnReviewed([source], {'next_date':'2027-01-25'}, store:store);
    final learned = await CaseParserLearning.readPaste(store:store);
    expect(learned['सुनवाई दिवस'], 'next_date');
    expect(CaseTextEntry.parse('सुनवाई दिवस: 26/01/2027', learned:learned)
        .proposal.value('next_date'), '2027-01-26');
    expect(PortablePreferences.valid(CaseParserLearning.pasteStorageKey,
        '{"सुनवाई दिवस":"next_date"}'), isTrue);
    expect(PortablePreferences.valid(CaseParserLearning.pasteStorageKey,
        '{"नमूना व्यक्ति":"next_date"}'), isFalse);
  });

  test('Dak learns safe hearing labels, never previous or cancelled dates', () {
    const source = 'साक्षी सम्मन\nसुनवाई दिवस: 25/01/2027';
    const record = DakRecord(receivedDate:'2026-12-21',category:DakCategory.witnessSummons,
        fields:{'next_date':'2027-01-25'});
    final learned = DakAutoLearning.inferTyped(DakLearning.empty,record,
        source:source,reviewedKeys:{'next_date'});
    expect(learned.forTypedCategory(DakCategory.witnessSummons)['सुनवाई दिवस'], 'next_date');
    expect(DakIntakeService.fromText('साक्षी सम्मन\nसुनवाई दिवस: 26/01/2027',
        learning:learned).single.fields['next_date'], '2027-01-26');
    expect(DakLearning.validRule('पिछली सुनवाई की तारीख','next_date'), isFalse);
    expect(DakLearning.validRule('रद्द पेशी की तारीख','next_date'), isFalse);
    expect(PortablePreferences.valid(DakLearning.storageKey,learned.encode()), isTrue);
  });

  test('numbered legacy components do not resurrect removed addresses', () {
    const record = DakRecord(receivedDate:'2026-12-21',
        category:DakCategory.application1734,fields:{
          'opponent_name':'1. पहला नाम\n2. दूसरा नाम',
          'opponent_address':'2. ग्राम दूसरा\n1. ग्राम पहला',
        });
    final edits = DakPersonEdit.editIdentity(record,'opponent_name',
        '1. पहला नाम\n2. दूसरा नाम');
    expect(edits['opponent_address'], '');
    final edited = record.copyWith(fields:{...record.fields,...edits});
    expect(edited.personIdentity('opponent_name'), '1. पहला नाम\n2. दूसरा नाम');
  });

  test('explicitly titled multiple Case blocks are selectable and never mixed', () {
    const source = 'मुकदमा विवरण\nमुकदमा संख्या: 11/2026\n'
        'साक्षी: पहला व्यक्ति\nमुकदमा विवरण\nमुकदमा संख्या: 22/2026\n'
        'साक्षी: दूसरा व्यक्ति';
    final records = CaseTextEntry.splitRecords(source);
    expect(records,hasLength(2));
    expect(CaseTextEntry.parse(records[0]).proposal.value('case_no'),'11/2026');
    expect(CaseTextEntry.parse(records[1]).proposal.value('case_no'),'22/2026');
    expect(CaseTextEntry.splitRecords('मुकदमा संख्या: 11/2026\nमुकदमा संख्या: 22/2026'),hasLength(1));
  });

  test('vehicle and mobile applications both retain applicant identity', () {
    for (final title in [DakRecord.vehicleApplicationType, DakRecord.mobileApplicationType]) {
      final result = DakIntakeService.fromText('$title\nआवेदक: श्याम सिंह पुत्र राममिलन निवासी शाहपुर\nअपराध संख्या: 35/2026').single;
      expect(result.fields['applicant_name'], contains('श्याम सिंह'));
      expect(result.fields['applicant_name'], contains('राममिलन'));
      expect(result.fields['applicant_name'], contains('शाहपुर'));
    }
  });
}
