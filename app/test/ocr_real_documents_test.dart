import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:court_pairvi_register/utils/legal_alias_parser.dart';
import 'package:court_pairvi_register/models/person_details.dart';

void main() {
  test('witness PNO and mobile stay separate, with no cross-row attachment', () {
    final d = PrintedOcrParser.parse(
      'नाम पता साक्षी\n1- राम कुमार\nPNO- 123456789\nMo- 9000000001\n'
      '2- मोहन लाल\nमोबाइल: 9000000002',
    );
    final rows = d.candidates.where((c) => c.key == 'witness').toList();
    expect(rows.length, 2);
    expect(rows.first.pno, '123456789');
    expect(rows.first.phone, '9000000001');
    expect(rows.last.pno, isNull);
    expect(rows.last.phone, '9000000002');
    expect(LegalAliasParser.withPno(rows.first.value, rows.first.pno), 'राम कुमार PNO 123456789');
  });
  test('duplicate engine results suppressed, primary same-name rows preserved', () {
    final d = PrintedOcrParser.parseAlternatives([
      ['साक्षीगण:\n1. राम कुमार\n2. राम कुमार\nथाना: जैदपुर',
       'साक्षीगण:\n1. राम कुमार\nथाना: जैदपुर\nअपराध संख्या: 12/2026'],
    ]);
    expect(d.pageCount, 1);
    expect(d.candidates.where((c) => c.key == 'witness').length, 2);
    expect(d.candidates.where((c) => c.key == 'thana').length, 1);
    expect(d.candidates.singleWhere((c) => c.key == 'crime_no').alternative, isTrue);
  });
  test('summons with dash labels and handwritten-style identifiers', () {
    final draft = PrintedOcrParser.parse(
      'सम्मन साक्षी\nकिशोर न्याय बोर्ड, जनपद- बाराबंकी\n'
      'बनाम- राम कुमार\nमु० नं०-\nअ० सं०- 45/2026\n'
      'धारा- 323, 504 IPC\nथाना- जैदपुर\nजिला-बाराबंकी\n'
      'तारीख पेशी- 17/12/2026\nनाम पता साक्षी\n'
      '1- मोहन पुत्र सोहन निवासी रामपुर थाना जैदपुर जनपद बाराबंकी',
    );
    final fields = {for (final c in draft.candidates) c.key: c.value};
    expect(fields['court'], contains('किशोर न्याय बोर्ड'));
    expect(fields['crime_no'], '45/2026');
    expect(fields['next_date'], '2026-12-17');
    expect(fields['witness'], 'मोहन');
    expect(fields['accused'], 'राम कुमार');
    expect(fields.containsKey('case_no'), isFalse);
  });
  test('bail procedure section is not imported as FIR offence', () {
    final draft = PrintedOcrParser.parse(
      'अग्रिम जमानत प्रार्थना पत्र अन्तर्गत धारा 482\n'
      '2- मु०अ०सं०-0078/2026 अन्तर्गत धारा- 316(2), 318(4) BNS',
    );
    final fields = {for (final c in draft.candidates) c.key: c.value};
    expect(fields['crime_no'], '0078/2026');
    expect(fields['sections'], '316(2), 318(4) BNS');
  });
  test('unified identity retains explicit details', () {
    const details = PersonDetails(relationship: 'पुत्र', relativeName: 'मोहन',
        residence: 'रामपुर', policeStation: 'जैदपुर', district: 'बाराबंकी');
    final combined = details.combined('राम');
    expect(combined, 'राम पुत्र मोहन निवासी रामपुर थाना जैदपुर जनपद बाराबंकी');
    final identity = LegalAliasParser.parse(combined)!;
    expect(identity.name, 'राम');
    expect(identity.relativeName, 'मोहन');
    expect(identity.district, 'बाराबंकी');
  });
}
