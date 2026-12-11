import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('spaced legal tables preserve names and legal dates validate', () {
    final table = PrintedOcrParser.parse(
      'साक्षीगण:\nक्रमांक  नाम  पिता का नाम  पता  थाना  जनपद\n'
      '1  राम कुमार  मोहन लाल  ग्राम रामपुर  कोतवाली  BBK\n'
      '2  सोहन लाल  राधे श्याम  ग्राम रतनपुर  सदर  मथुरा',
    );
    if (table.candidates.length != 2 ||
        table.candidates.first.identity?.relativeName != 'मोहन लाल' ||
        table.candidates.last.identity?.residence != 'ग्राम रतनपुर' ||
        table.candidates.first.identity?.district != 'बाराबंकी') {
      throw StateError('Table columns crossed or missing');
    }
    final legal = PrintedOcrParser.parse(
      'आदेश संख्या: 12/26\nसमन संख्या: 23\nवारंट जारी तारीख: 11/12/2026\n'
      'तामील तारीख: 31/02/2026',
    );
    final fields = {for (final c in legal.candidates) c.key: c.value};
    if (fields['order_no'] != '12/26' ||
        fields['summons_no'] != '23' ||
        fields['warrant_date'] != '2026-12-11' ||
        fields.containsKey('service_date')) {
      throw StateError('Legal mapping: $fields');
    }
  });
}
