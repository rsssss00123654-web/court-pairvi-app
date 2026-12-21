import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/smart_parser_core.dart';
import 'package:court_pairvi_register/utils/case_identity.dart';
import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/services/witness_contact.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('numeric identity normalization preserves distinct explicit years', () {
    expect(SmartParserCore.canonicalNumber('००५२/२०२६'), '52/2026');
    expect(SmartParserCore.caseNumber('52/202'),isNull);
    expect(SmartParserCore.caseNumber('0/2026'),isNull);
    expect(SmartParserCore.cnr('UPBB ०१२३४५६७८९०१'),'UPBB012345678901');
    expect(SmartParserCore.cnr('1234567890123456'),isNull);
    const a = <String,Object?>{'year':2026,'mukadma_no':'0012/2026','crime_no':'००५२/२०२६','thana':'परीक्षण','court_name':'CJM'};
    expect(CaseIdentity.matches(a,{...a,'mukadma_no':'12/2026','crime_no':'52'}),isTrue);
    expect(CaseIdentity.matches(a,{...a,'year':2025,'crime_no':'52/2025'}),isFalse);
    expect(CaseIdentity.matches(a,{...a,'crime_no':'53'}),isFalse);
  });
  test('contacts never truncate arbitrary numbers and preserve Hindi digits', () {
    expect(WitnessContact.mobile('+91 ९८७६५४३२१०'),'9876543210');
    expect(WitnessContact.mobile('12345678909876543210'),isNull);
    expect(WitnessContact.mobile('9876543210 / 9123456789'),isNull);
    expect(WitnessContact.mobile('98765'),isNull);
    expect(WitnessContact.whatsapp('9876543210','परीक्षण')?.path,'/919876543210');
    expect(WitnessContact.sms('9876543210','परीक्षण')?.scheme,'sms');
  });
  test('ambiguous OCR identity stops multi-page mixing, not matching aliases', () {
    expect(CaseFormParser.multipleCases(const [
      OcrCandidate('case_no','12/2026','source',1,page:1),
      OcrCandidate('case_no','13/2026','source',1,page:2),
    ]),isTrue);
    expect(CaseFormParser.multipleCases(const [
      OcrCandidate('crime_no','0052/2026','source',1,page:1),
      OcrCandidate('crime_no','52','source',1,page:2),
    ]),isFalse);
  });
  test('OCR fallback requires same explicit fact in every reading', () {
    expect(CaseParserLearning.supplements({1:['case numbe: 52/2026','case numbe: 52/2026']},[],{}),hasLength(1));
    expect(CaseParserLearning.supplements({1:['case numbe: 52/2026','case numbe: 53/2026']},[],{}),isEmpty);
  });
  test('spreadsheet aliases use conservative scalar mapping, never fuzzy person mapping', () {
    expect(CaseSpreadsheetImport.detectColumn('case numbe'),'mukadma_no');
    expect(CaseSpreadsheetImport.detectColumn('witness nam'),isNull);
  });
}
