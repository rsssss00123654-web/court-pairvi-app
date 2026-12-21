import 'dart:convert';

import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore implements SecureValueStore {
  final data = <String,String>{};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key,String value) async { data[key] = value; }
}

void main() {
  test('confirmed typo becomes usable even without a colon, never stores case values', () async {
    final store = _MemoryStore();
    const source = 'case numbe: 812/2026\nनाम: उदाहरण व्यक्ति';
    expect(CaseTextEntry.parse(source).proposal.value('case_no'),'812/2026');
    expect(CaseTextEntry.parse('case numbe 812/2026').proposal.value('case_no'),'');
    await CaseParserLearning.remember([source],{'case_no':'812/2026'},store:store);
    final learned = await CaseParserLearning.read(store:store);
    expect(learned,{'case numbe':'case_no'});
    expect(store.data[CaseParserLearning.storageKey],isNot(contains('812')));
    expect(store.data[CaseParserLearning.storageKey],isNot(contains('उदाहरण')));
    expect(CaseTextEntry.parse('case numbe 812/2026',learned:learned)
      .proposal.value('case_no'),'812/2026');
  });
  test('conflicting values, unsupported labels and unconfirmed records do not teach', () {
    expect(CaseParserLearning.infer(['case numbe: 1/2026\ncase numbe: 2/2026'],
      {'case_no':'1/2026'}),isEmpty);
    expect(CaseParserLearning.infer(['case numbe: 1/2026'],{'case_no':'2/2026'}),isEmpty);
    expect(CaseParserLearning.infer(['नमूना व्यक्ति: 1/2026'],{'case_no':'1/2026'}),isEmpty);
  });
  test('malformed storage and arbitrary label mappings fail closed', () async {
    final store = _MemoryStore();
    store.data[CaseParserLearning.storageKey] = '{';
    expect(await CaseParserLearning.read(store:store),isEmpty);
    store.data[CaseParserLearning.storageKey] = jsonEncode({'case numbe':'next_date','नमूना व्यक्ति':'case_no'});
    expect(await CaseParserLearning.read(store:store),isEmpty);
  });
  test('OCR supplement retains page, exact line and review-only alternative', () {
    final rows = CaseParserLearning.supplements({
      2:['शीर्षक\ncase numbe: 12/2026\nनियत तिथि: १५/१२/२६'],
      3:['case numbe: 9/2026','case numbe: 8/2026'],
    },[],{});
    expect(rows,hasLength(2));
    expect(rows.first.page,2);
    expect(rows.first.line,2);
    expect(rows.first.rawLine,'case numbe: 12/2026');
    expect(rows.first.alternative,isTrue);
    expect(rows.last.value,'2026-12-15');
    expect(CaseParserLearning.supplements({1:['case numbe: 1/2026']},
      const [OcrCandidate('case_no','2/2026','मुकदमा संख्या: 2/2026',1)],{}),isEmpty);
  });
  test('OCR and AI use separate FIR serial and year with original evidence', () {
    const input = OcrCandidate('crime_no','52/2026','अपराध संख्या: 52/2026',3,page:2);
    final rows = CaseFormParser.ocrFields([input]);
    expect(rows.map((c)=>c.value),['52','2026']);
    expect(rows.every((c)=>c.rawLine == input.rawLine && c.page == 2),isTrue);
    expect(CaseFormParser.proposal(const PairviAiCase([
      PairviAiValue('crime_no','52/2026','source',1),
      PairviAiValue('year','2025','source',1),
    ],[])),isNull);
    final normalized = CaseFormParser.proposal(const PairviAiCase([
      PairviAiValue('crime_no','52/2026','source',1),
    ],[]))!;
    expect(normalized.value('crime_no'),'52');
    expect(normalized.value('year'),'2026');
  });
  test('known dates, scoped generic names and unmatched fields remain reviewable', () {
    final result = CaseTextEntry.parse('CNR संख्या: UPBB012345678901\n'
      'अपराध संख्या: 52/2026\nनियत तिथि: १५/१२/२६\n'
      'आरोप पत्र दिनांक: 29/10/2026\nआरोप पत्र प्रेषित दिनांक: 01/11/2026\nन्यायालय संज्ञान दिनांक: 02/11/2026\n'
      'एफआईआर दिनांक: 10/10/2026\nअभियुक्त का विवरण\nनाम: उदाहरण अभियुक्त\n'
      'पिता का नाम: उदाहरण पिता\nसाक्षी का विवरण\nनाम: उदाहरण साक्षी');
    expect(result.proposal.value('next_date'),'2026-12-15');
    expect(result.proposal.value('chargesheet_date'),'2026-11-01');
    expect(result.proposal.value('cognizance_date'),'2026-11-02');
    expect(result.proposal.value('remarks'),contains('एफआईआर दिनांक: 10/10/2026'));
    expect(result.proposal.value('remarks'),contains('आरोप पत्र दिनांक: 29/10/2026'));
    expect(result.proposal.people,hasLength(2));
    expect(result.proposal.people.first.value('relative_name'),'उदाहरण पिता');
  });
}
