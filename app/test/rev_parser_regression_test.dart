import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/dak_search.dart';
import 'package:court_pairvi_register/utils/smart_parser_core.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/utils/universal_parser_labels.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/services/dak_export_service.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/gd_sentence_templates.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'support/dak_learning_store.dart';

void main() {
  test('mixed digit scripts normalize identically for search and parser', () {
    expect(SmartParserCore.digits('१٢۳４'), '1234');
    expect(DakSearch.variants('CJM １٨'), ['cjm18', 'सीजेएम18']);
    expect(SmartParserCore.validTableValue('sections', '３２３ IPC'), isTrue);
    expect(SmartParserCore.uniqueLabel('crime １', {'crime 2': 'crime_no'}), isNull);
  });

  test('historical hearing never maps to next hearing across adapters', () {
    const old = 'Previous hearing date: 10/12/2026';
    const upcoming = 'Date of next hearing: 15/12/2026';
    expect(UniversalParserLabels.hasHearingDateRole(old), isFalse);
    expect(UniversalParserLabels.hasHearingDateRole(upcoming,
        expectedDate: '2026-12-15'), isTrue);
    expect(CaseParserLearning.field('Previous hearing date'), isNull);
    expect(CaseSpreadsheetImport.detectColumn('Previous hearing date'), isNull);
    expect(CaseSpreadsheetImport.detectColumn('Date of next hearing'), 'next_date');
    final parsed = CaseTextEntry.parse('$old\n$upcoming');
    expect(parsed.proposal.value('next_date'), '2026-12-15');
    final ocr = PrintedOcrParser.parse('$old\n$upcoming');
    expect(ocr.candidates.where((c) => c.key == 'next_date').map((c) => c.value),
        ['2026-12-15']);
    expect(DakOcrParser.hasHearingDateRole('रद्द पेशी: 10/12/2026'), isFalse);
    expect(DakOcrParser.hasHearingDateRole('नियत तिथि: १५/१२/२०२६'), isTrue);
  });

  test('preparation date does not become dispatch date in OCR or import', () {
    final result = PrintedOcrParser.parse(
      'आरोप पत्र दिनांक: 10/12/2026\nआरोप पत्र प्रेषित दिनांक: 15/12/2026');
    final dates = result.candidates.where((c) => c.key == 'chargesheet_date').toList();
    expect(dates.map((c) => c.value), ['2026-12-15']);
    expect(CaseParserLearning.field('आरोप पत्र दिनांक'), isNull);
    expect(CaseSpreadsheetImport.detectColumn('आरोपपत्र दिनांक'), isNull);
    expect(CaseSpreadsheetImport.detectColumn('आरोप पत्र प्रेषित दिनांक'), 'chargesheet_date');
  });

  test('separate labelled BW amount survives OCR, text and export', () {
    const source = 'BW\nजमानत राशि: ₹25,000\nअभियुक्त: राम\nअपराध संख्या: 12/2026';
    final proposal = DakOcrParser.parse(source);
    expect(proposal.fields['subject'], 'BW-25000');
    final typed = DakIntakeService.fromText(source).single;
    expect(typed.fields['subject'], 'BW-25000');
    final record = DakRecord(category: DakCategory.other,
        receivedDate: '2026-12-22', fields: typed.fields);
    expect(DakExportService.value(record, 'category'), 'BW-25000');
    expect(record.mainCategoryLabel, 'BW');
    expect(DakRecord.letterSubjectType('गैर-जमानती अधिपत्र'), DakRecord.nbwType);
  });

  test('different explicit BW amounts require review', () {
    final proposal = DakOcrParser.parse('BW\nजमानत राशि: 5000\nजमानत राशि: 10000');
    expect(proposal.requiresDocumentSplit, isTrue);
    expect(proposal.fields['subject'], isNull);
  });

  test('GD templates are separated by type but not by BW amount', () {
    DakRecord record(String subject) => DakRecord(category: DakCategory.other,
        receivedDate: '2026-12-22', fields: {'subject': subject});
    expect(GdSentenceTemplates.key(record('BW-5000')),
        GdSentenceTemplates.key(record('BW-25000')));
    expect(GdSentenceTemplates.key(record('NBW')),
        isNot(GdSentenceTemplates.key(record('BW-5000'))));
    expect(GdSentenceTemplates.key(record('गिरफ्तारी अधिपत्र')),
        isNot(GdSentenceTemplates.key(record('NBW'))));
  });

  test('learned labels are isolated by base warrant subtype', () {
    final rules = DakLearning.empty.add(DakCategory.other,
        'अपराध क्रमांक', 'crime_no', subject: 'BW-5000');
    final restored = DakLearning.decode(rules.encode());
    expect(restored.forCategory(DakCategory.other, subject: 'BW-25000'),
        containsPair('अपराध क्रमांक', 'crime_no'));
    expect(restored.forCategory(DakCategory.other, subject: 'NBW'), isEmpty);
  });

  test('simultaneous learning mutations preserve both generic rules', () async {
    final store = TestDakLearningStore();
    await Future.wait([
      DakLearning.mutate((rules) => rules.add(DakCategory.other,
        'अपराध क्रमांक', 'crime_no'), store: store),
      DakLearning.mutate((rules) => rules.add(DakCategory.other,
        'मुकदमा क्रमांक', 'case_no'), store: store),
    ]);
    final rules = await DakLearning.load(store: store);
    expect(rules.forCategory(DakCategory.other), containsPair('अपराध क्रमांक', 'crime_no'));
    expect(rules.forCategory(DakCategory.other), containsPair('मुकदमा क्रमांक', 'case_no'));
  });
}
