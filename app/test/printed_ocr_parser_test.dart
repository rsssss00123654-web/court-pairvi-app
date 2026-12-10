import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('missing fields are not inferred from unrelated dates', () {
    final result = PrintedOcrParser.parse('आदेश 12/12/2026\nथाना: कोतवाली');
    expect(result.candidates.map((c) => c.key), ['thana']);
  });
  test('Hindi identifiers, separate dates and evidence', () {
    final result = PrintedOcrParser.parse(
      'मुकदमा संख्या: १२/२०२५\nमु.अ.सं.: ४५/२०२६\nCNR: UPAB012345672026\n'
      'धारा: ३२३, ५०४ IPC\nअग्रिम तिथि: ११/१२/२०२६\nसंज्ञान दिनांक: 01/12/2026');
    final values = {for (final c in result.candidates) c.key: c.value};
    expect(values['case_no'], '12/2025');
    expect(values['crime_no'], '45/2026');
    expect(values['year'], '2026');
    expect(values['cnr'], 'UPAB012345672026');
    expect(values['sections'], '३२३, ५०४ IPC');
    expect(values['next_date'], '2026-12-11');
    expect(values['cognizance_date'], '2026-12-01');
    expect(result.candidates.first.rawLine, 'मुकदमा संख्या: १२/२०२५');
    expect(result.candidates.first.line, 1);
    expect(result.candidates.first.confidence, 'UNKNOWN');
  });
  test('conflicts remain visible', () {
    final result = PrintedOcrParser.parse('FIR No: 1/2026\nFIR No: 2/2026\nवर्ष: 2025');
    expect(result.hasConflict('crime_no'), isTrue);
    expect(result.hasConflict('year'), isTrue);
  });
  test('identical names are separate candidates and roles do not mix', () {
    final result = PrintedOcrParser.parse(
      'साक्षीगण:\n1. राम कुमार\n2. राम कुमार\n3. सीमा देवी\nअभियुक्तगण:\n1. मोहन लाल\n'
      'थाना: मथुरा\n2. असंबंधित नाम');
    expect(result.candidates.where((c) => c.key == 'witness').map((c) => c.value),
      ['राम कुमार', 'राम कुमार', 'सीमा देवी']);
    expect(result.candidates.where((c) => c.key == 'accused').map((c) => c.value), ['मोहन लाल']);
  });
  test('invalid dates, CNR and ambiguous rows not filled', () {
    final result = PrintedOcrParser.parse('अग्रिम तिथि: 30/02/2026\nCNR: incomplete\n'
      'साक्षीगण:\n1. राम पुत्र मोहन निवासी गाँव\n2. पता नहीं');
    expect(result.candidates, isEmpty);
    expect(result.rawText, contains('राम पुत्र मोहन'));
  });
  test('50 numbered witnesses retain order and evidence', () {
    final text = ['Witness list:', for (var i = 1; i <= 50; i++) '$i. Ram Kumar'].join('\n');
    final result = PrintedOcrParser.parse(text);
    expect(result.candidates.length, 50);
    expect(result.candidates.last.line, 51);
  });
}
