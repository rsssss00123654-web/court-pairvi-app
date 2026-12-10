import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('explicit witness table binds contact and role to same row', () {
    final draft = PrintedOcrParser.parse(
        'साक्षीगण:\nक्रमांक | नाम | मोबाइल | पद\n'
        '1 | राम कुमार | 9000000001 | निरीक्षक\n'
        '2 | राम कुमार | 9000000002 | सिपाही\n'
        'अभियुक्तगण:\nक्रमांक | नाम\n1 | मोहन लाल');
    final rows = draft.candidates;
    expect(rows.length, 3);
    expect(rows[0].key, 'witness');
    expect(rows[0].phone, '9000000001');
    expect(rows[1].phone, '9000000002');
    expect(rows[1].role, 'सिपाही');
    expect(rows[2].key, 'accused');
    expect(rows[2].phone, isNull);
  });
  test('malformed table never shifts phone into another person', () {
    final draft = PrintedOcrParser.parse(
        'Witness list:\nNo | Name | Phone\n1 | Ram Kumar | 9000000001\n'
        '2 | 9000000002\n3 | Mohan Lal | 9000000003');
    expect(draft.candidates.length, 1);
    expect(draft.candidates.single.value, 'Ram Kumar');
    expect(draft.rawText, contains('Mohan Lal'));
  });
  test('unlabelled table does not infer role or people', () {
    final draft = PrintedOcrParser.parse('Name | Phone\nRam Kumar | 9000000001');
    expect(draft.candidates, isEmpty);
  });
  test('additional fields and review-only legal evidence stay distinct', () {
    final draft = PrintedOcrParser.parse(
        'मुख्य परीक्षा: आंशिक\nजिरह: शेष\nशेष साक्षी: 5\n'
        'अगली कार्यवाही: साक्ष्य\nजनपद: मथुरा\nविवेचक: राम कुमार\n'
        'सुनवाई दिनांक: 10/12/2026\nअग्रिम तिथि: 20/12/2026');
    final values = {for (final c in draft.candidates) c.key: c.value};
    expect(values['chief_exam'], 'आंशिक');
    expect(values['cross_exam'], 'शेष');
    expect(values['remaining_witnesses'], '5');
    expect(values['next_action'], 'साक्ष्य');
    expect(values['district'], 'मथुरा');
    expect(values['investigator'], 'राम कुमार');
    expect(values['hearing_date'], '2026-12-10');
    expect(values['next_date'], '2026-12-20');
  });
}
