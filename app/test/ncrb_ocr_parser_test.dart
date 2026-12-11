import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  const fir = 'I.I.F.-I\nFIRST INFORMATION REPORT\n'
      'District (जिला): उदाहरण\nP.S. (थाना): उदाहरणपुर\n'
      'FIR No. (प्र.सू.रि. सं.): 0123\nYear (वर्ष): 2024\n'
      'S.No. | Acts (अधिनियम) | Sections (धारा)\n1 | IPC | 379';
  const charge = 'I.I.F.-V\nFINAL FORM/REPORT\n'
      'P.S. (थाना): उदाहरणपुर\nFIR No. (प्र.सू.रि. सं.): 123\nYear (वर्ष): 2024\n'
      'IN THE COURT OF : CJM 18 BBK\n'
      'S.No. | Acts (अधिनियम) | Sections (धारा)\n'
      '1 | IPC | 379\n2 | अन्य अधिनियम | 3\n'
      '13. Particulars of witnesses to be examined\n'
      'S.No. | Name Mob No | Relative’s Name | Address | Type of evidence\n'
      '1 | राम कुमार PNO 123456789 9000000001 | पिता का नाम: मोहन लाल | ग्राम रामपुर थाना उदाहरणपुर जनपद उदाहरण | तथ्य साक्षी';
  test('matched FIR and charge sheet prioritize charge sheet and keep source', () {
    final d = PrintedOcrParser.parsePages([fir, charge]);
    final sections = d.candidates.where((c) => c.key == 'sections').toList();
    expect(sections.first.sourceType, 'charge_sheet');
    expect(sections.first.value, contains('3 (अन्य अधिनियम)'));
    expect(sections.last.superseded, isTrue);
    final w = d.candidates.singleWhere((c) => c.key == 'witness');
    expect(w.identity?.relativeName, 'मोहन लाल');
    expect(w.identity?.residence, contains('ग्राम रामपुर'));
    expect(w.pno, '123456789');
    expect(w.phone, '9000000001');
    expect(w.page, 2);
  });
  test('different FIR numbers cannot establish precedence', () {
    final d = PrintedOcrParser.parsePages([fir, charge.replaceFirst('123\nYear', '124\nYear')]);
    expect(d.candidates.any((c) => c.superseded), isFalse);
  });
  test('unlabelled CNR and explicit Reg do not use WTC', () {
    final d = PrintedOcrParser.parse('UPBB040000012024\nReg- 12345/24\nWTC- 123/24');
    expect(d.candidates.singleWhere((c) => c.key == 'cnr').value, 'UPBB040000012024');
    expect(d.candidates.singleWhere((c) => c.key == 'case_no').value, '12345/24');
  });
}
