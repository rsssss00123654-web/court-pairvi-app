import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/services/local_ocr.dart';
import 'package:court_pairvi_register/services/ocr_workflow_error.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/parser_conflicts.dart';
import 'package:court_pairvi_register/utils/parser_learning_queue.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:court_pairvi_register/utils/smart_parser_core.dart';

void main() {
  test('conflict resolver preserves first evidence but never chooses a conflicting field', () {
    final fields = [
      (key: 'court', value: 'CJM 18', evidence: 'first'),
      (key: 'court', value: 'CJM 18', evidence: 'second'),
      (key: 'crime_no', value: '12/2026', evidence: 'first'),
      (key: 'crime_no', value: '13/2026', evidence: 'second'),
    ];
    final result = ParserConflicts.uniqueByField(fields, (f) => f.key, (f) => f.value);
    expect(result, [fields.first]);
  });

  test('learning queue serializes mutations and recovers from a failed write', () async {
    final queue = ParserLearningQueue();
    final store = Object();
    final gate = Completer<void>();
    final seen = <int>[];
    final first = queue.run(store, () async {
      seen.add(1);
      await gate.future;
      throw StateError('test failure');
    });
    final observed = expectLater(first, throwsStateError);
    final second = queue.run(store, () async { seen.add(2); });
    expect(seen, [1]);
    gate.complete();
    await observed;
    await second;
    expect(seen, [1, 2]);
    await queue.run(store, () async { seen.add(3); });
    expect(seen, [1, 2, 3]);
  });

  test('separated category, mapping and fact engines preserve mobile release extraction', () {
    const source = 'विषय: मोबाइल रिलीज़ प्रार्थना पत्र\nआवेदक: परीक्षण\nमोबाइल विवरण: नमूना फोन';
    final result = DakOcrParser.parse(source);
    expect(result.category, DakCategory.other);
    expect(result.fields['applicant_name'], 'परीक्षण');
    expect(result.fields['document_details'], contains('नमूना फोन'));
    final typed = DakIntakeService.fromText(source).single;
    expect(typed.fields['applicant_name'], result.fields['applicant_name']);
  });

  test('case text, printed OCR and sheet headings use same number/date policy', () {
    const text = 'अपराध संख्या: ३५/२०२६\nनियत तिथि: १५/१२/२०२६';
    final typed = CaseTextEntry.parse(text);
    expect(typed.proposal.value('crime_no'), '35');
    expect(typed.proposal.value('year'), '2026');
    expect(typed.proposal.value('next_date'), '2026-12-15');
    final printed = PrintedOcrParser.parse(text);
    expect(printed.candidates.where((v) => v.key == 'crime_no').map((v) => v.value), contains('35/2026'));
    expect(printed.candidates.where((v) => v.key == 'next_date').map((v) => v.value), contains('2026-12-15'));
    expect(CaseSpreadsheetImport.detectColumn('अपराध संख्या'), 'crime_no');
    expect(CaseSpreadsheetImport.detectColumn('नियत तिथि'), 'next_date');
    expect(SmartParserCore.isoDate('31/02/2026'), isNull);
    expect(SmartParserCore.caseNumber('0/2026'), isNull);
  });

  test('common OCR error policy never leaks unknown exception text', () {
    expect(OcrWorkflowError.message(const OcrScanCancelled(), fallback: 'fallback'), isNull);
    expect(OcrWorkflowError.message(const LocalOcrException('safe'), fallback: 'fallback'), 'safe');
    expect(OcrWorkflowError.message(StateError('private'), fallback: 'fallback'), 'fallback');
  });
}
