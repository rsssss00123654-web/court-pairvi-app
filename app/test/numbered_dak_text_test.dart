import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic names/numbers: same field layout as the reported six letters.
const _address = 'ग्राम परीक्षण, थाना नमूना, जनपद उदाहरण';
String _notice(int number, String code, String name) => '''
डाक संख्या: $number
डाक की श्रेणी: उच्च न्यायालय से संबंधित नोटिस
न्यायालय का नाम: मुख्य न्यायिक मजिस्ट्रेट, उदाहरण
उच्च न्यायालय: इलाहाबाद
वाद संख्या: Criminal Misc. No. $code(528)/2026
वाद शीर्षक: $name बनाम यूपी स्टेट
विपक्षी संख्या: 02
विपक्षी का नाम: परीक्षण अधिकारी
पिता का नाम: परीक्षण लाल
पद: पूर्व थानाध्यक्ष, जनपद नमूना
पता: $_address
पत्र दिनांक: 21/12/2026
अग्रिम तिथि: 23/12/2026
वापसी का समय: प्रातः 10:30 बजे
विवरण: नोटिस तामील कराकर अनुपालन आख्या भेजना।
प्राथमिकता: अति आवश्यक''';

String get _petition => '''
डाक संख्या: 3
डाक की श्रेणी: 173(4) BNSS
न्यायालय का नाम: CJM-18, उदाहरण
प्रार्थिनी का नाम: नमूना देवी
पति का नाम: परीक्षण पति
प्रार्थिनी का पता: ग्राम आवेदक, थाना नमूना, जनपद उदाहरण
विपक्षी संख्या: 1
विपक्षी का नाम: प्रथम व्यक्ति
पिता का नाम: प्रथम लाल
पता: $_address
विपक्षी संख्या: 2
विपक्षी का नाम: द्वितीय देवी
पति का नाम: प्रथम व्यक्ति
पता: ग्राम द्वितीय, थाना नमूना, जनपद उदाहरण
विपक्षी संख्या: 3
विपक्षी का नाम: तृतीय देवी
पिता का नाम: द्वितीय लाल
पता: $_address
प्रार्थना पत्र दिनांक: 18/12/2026
अग्रिम तिथि: 24/12/2026
विवरण: प्राथमिकी दर्ज कराने हेतु प्रार्थना पत्र।''';

const _appeal = '''
डाक संख्या: 4
डाक की श्रेणी: उच्च न्यायालय आपराधिक अपील
न्यायालय का नाम: मुख्य न्यायिक मजिस्ट्रेट, उदाहरण
उच्च न्यायालय: इलाहाबाद, लखनऊ पीठ
अपील संख्या: Criminal Appeal (S/B) No. 9001/2026
वाद शीर्षक: नमूना व्यक्ति बनाम यूपी स्टेट आदि
अपराध संख्या: 100/2019
धारा: 354, 452, 506 IPC एवं 8 पॉक्सो एक्ट
थाना: नमूना
जनपद: उदाहरण
विपक्षी संख्या: 02
विपक्षी का विवरण: शिकायतकर्ता, एफआईआर संख्या 100/2019
पत्र संख्या: 1100/2026
पत्र दिनांक: 14/12/2026
वापसी तिथि: 02/01/2027
वापसी का समय: प्रातः 10:30 बजे
तारीख पेशी: 20/01/2027
विवरण: शिकायतकर्ता को नोटिस तामील कराकर अनुपालन आख्या भेजना।
प्राथमिकता: अति आवश्यक''';

String get _arrest => '''
डाक संख्या: 5
डाक की श्रेणी: गिरफ्तारी अधिपत्र
न्यायालय का नाम: CJM-18, उदाहरण
मुकदमा संख्या: 1001/2008
अपराध संख्या: 1002/2008
धारा: 3/25 आर्म्स एक्ट
अभियुक्त का नाम: नमूना अभियुक्त
अभियुक्त के पिता का नाम: परीक्षण चन्द्र
अभियुक्त का पता: $_address
तारीख पेशी: 21/01/2027''';

String get _summons => '''
डाक संख्या: 6
डाक की श्रेणी: साक्षी सम्मन
न्यायालय का नाम: FTC
कोर्ट संख्या: 43
मुकदमा संख्या: 1003/2005
अपराध संख्या: 12/2004
धारा: 5A/8 गोवध निवारण अधिनियम
वादी: सरकार
अभियुक्त का नाम: परीक्षण अभियुक्त
थाना: नमूना
जनपद: उदाहरण
तारीख पेशी: 07/01/2027
पेशी का समय: प्रातः 10:00 बजे
पेशी का उद्देश्य: साक्ष्य
कुल साक्षियों की संख्या: 2
साक्षी संख्या: 1
साक्षी का नाम: प्रथम साक्षी
पिता का नाम: प्रथम लाल
पता: $_address
साक्षी संख्या: 2
साक्षी का नाम: द्वितीय साक्षी
पिता का नाम: द्वितीय लाल
पता: $_address
पैरोकार का मोबाइल नंबर: 9000000000''';

void main() {
  for (final separator in ['\n\n', '\n']) {
    test('numbered Dak batch keeps six independent records ($separator)', () {
      final inputs = [_notice(1, '10001', 'प्रथम वादी'),
        _notice(2, '10002', 'द्वितीय वादी'), _petition, _appeal, _arrest, _summons];
      final parsed = DakIntakeService.fromText(inputs.join(separator));
      expect(parsed, hasLength(6));
      expect(parsed.map((p) => p.category), [
        DakCategory.highCourt, DakCategory.highCourt,
        DakCategory.application1734, DakCategory.highCourt,
        DakCategory.other, DakCategory.witnessSummons,
      ]);
      for (var i = 0; i < parsed.length; i++) {
        final draft = parsed[i];
        expect(draft.requiresDocumentSplit, isFalse, reason: draft.warnings.join('\n'));
        expect(draft.originalText, inputs[i].trim());
        for (final quote in draft.evidence.values) {
          expect(draft.originalText, contains(quote));
        }
      }
      expect(parsed[0].fields['court_name'], 'मुख्य न्यायिक मजिस्ट्रेट, उदाहरण');
      expect(parsed[1].fields['court_name'], 'मुख्य न्यायिक मजिस्ट्रेट, उदाहरण');
      expect(parsed[0].fields['appeal_no'], 'Criminal Misc. No. 10001(528)/2026');
      expect(parsed[1].fields['appeal_no'], 'Criminal Misc. No. 10002(528)/2026');
      expect(parsed[0].fields['parties'], 'प्रथम वादी बनाम यूपी स्टेट');
      expect(parsed[1].fields['parties'], 'द्वितीय वादी बनाम यूपी स्टेट');
      expect(parsed[0].fields['opponent_name'], contains('परीक्षण अधिकारी'));
      expect(parsed[0].fields['next_date'], '2026-12-23');
      expect(parsed[1].fields['next_date'], '2026-12-23');

      final petition = parsed[2].fields;
      expect(petition['applicant_name'], contains('नमूना देवी'));
      expect(petition['applicant_name'], contains('परीक्षण पति'));
      expect(petition['address'], 'ग्राम आवेदक, थाना नमूना, जनपद उदाहरण');
      expect(petition['opponent_name']!.split('\n'), hasLength(3));
      expect(petition['opponent_name'], contains('द्वितीय देवी'));
      expect(petition['opponent_name'], contains('पति प्रथम व्यक्ति'));
      expect(petition['opponent_address']!.split('\n'), hasLength(3));
      expect(petition['opponent_address'], contains('2. ग्राम द्वितीय'));
      expect(petition['crime_no'], isNull);
      expect(petition['sections'], isNull);
      expect(petition['next_date'], '2026-12-24');

      final appeal = parsed[3].fields;
      expect(appeal['court_name'], 'मुख्य न्यायिक मजिस्ट्रेट, उदाहरण');
      expect(appeal['appeal_no'], 'Criminal Appeal (S/B) No. 9001/2026');
      expect(appeal['parties'], 'नमूना व्यक्ति बनाम यूपी स्टेट आदि');
      expect(appeal['next_date'], '2027-01-20');
      expect(appeal['opponent_name'], isNull); // description is not a name

      final arrest = parsed[4].fields;
      expect(arrest['subject'], DakRecord.arrestType);
      expect(DakRecord.warrantGroup(arrest['subject']!), DakRecord.nbwType);
      expect(arrest['crime_no'], '1002/2008');
      expect(arrest['case_no'], '1001/2008');
      expect(arrest['accused_name'], contains('नमूना अभियुक्त'));
      expect(arrest['accused_name'], contains('परीक्षण चन्द्र'));
      expect(arrest['next_date'], '2027-01-21');

      final summons = parsed[5].fields;
      expect(summons['court_name'], 'FTC-43');
      expect(summons['crime_no'], '12/2004');
      expect(summons['case_no'], '1003/2005');
      expect(summons['recipient_name']!.split('\n'), hasLength(2));
      expect(summons['recipient_name'], contains('प्रथम साक्षी'));
      expect(summons['recipient_name'], contains('द्वितीय लाल'));
      expect(summons['witness_phone'], isNull);
      expect(summons['next_date'], '2027-01-07');
    });
  }

  test('numbered witness count discrepancy is reported', () {
    final draft = DakIntakeService.fromText(
        _summons.replaceFirst('कुल साक्षियों की संख्या: 2', 'कुल साक्षियों की संख्या: 3')).single;
    expect(draft.warnings.join(' '), contains('कुल 3 साक्षी'));
    expect(draft.fields['recipient_name']!.split('\n'), hasLength(2));
  });
  test('explicit record boundaries cannot silently combine differing dates', () {
    final source = _notice(1, '10001', 'प्रथम वादी') +
        '\n' + _notice(2, '10002', 'द्वितीय वादी').replaceFirst('23/12/2026', '25/12/2026');
    expect(DakIntakeService.fromText(source).map((d) => d.fields['next_date']),
      ['2026-12-23', '2026-12-25']);
  });
}
