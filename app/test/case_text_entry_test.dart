import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic fixtures, not actual court records.
const table = '''
| विवरण | प्राप्त जानकारी |
| --- | --- |
| न्यायालय | CJM (मुख्य न्यायिक मजिस्ट्रेट) |
| कोर्ट संख्या | 7 |
| जनपद | परीक्षण जनपद |
| वादी | सरकार |
| अभियुक्त का नाम | उदाहरण अभियुक्त |
| मुकदमा संख्या | 812/2020 |
| अपराध संख्या | 52/2019 |
| धारा | 323, 504 IPC |
| थाना | उदाहरण प्रथम |
| जिला | परीक्षण जनपद |
| तारीख पेशी | 22/02/2027 |
| पेशी का समय | प्रातः 11:00 बजे |
| पेशी का उद्देश्य | साक्ष्य |

### साक्षी का विवरण
| साक्षी का नाम | नमूना गवाह |
| पिता का नाम | नमूना पिता |
| ग्राम | उदाहरण ग्राम |
| थाना | उदाहरण द्वितीय |
| जिला | परीक्षण अन्य जनपद |
| मोबाइल नंबर | अंकित नहीं है |
निर्देश: साक्षी निर्धारित तारीख पर न्यायालय में उपस्थित हो।
''';

const paragraph = 'साक्षी सम्मन, न्यायालय सीजेएम-7 परीक्षण जनपद, सरकार बनाम उदाहरण अभियुक्त, '
  'मुकदमा संख्या 812/2020, अपराध संख्या 52/2019, धारा 323, 504 IPC, थाना उदाहरण प्रथम, '
  'साक्षी श्री नमूना गवाह पुत्र नमूना पिता, निवासी उदाहरण ग्राम, थाना उदाहरण द्वितीय, '
  'जनपद परीक्षण अन्य जनपद, तारीख पेशी 22/02/2027, समय प्रातः 11:00 बजे।';

void main() {
  for (final source in [table, paragraph, '1.\n$table\n2. $paragraph']) {
    test('single case, scoped people and no duplicate: source length ' + source.length.toString(), () {
      final result = CaseTextEntry.parse(source);
      expect(result.canFill,isTrue,reason:result.warnings.join('\n'));
      final item = result.proposal;
      expect(item.value('case_no'),'812/2020');
      expect(item.value('crime_no'),'52');
      expect(item.value('year'),'2019');
      expect(item.value('court'),'CJM-7');
      expect(item.value('thana'),'उदाहरण प्रथम');
      expect(item.value('parties'),'सरकार बनाम उदाहरण अभियुक्त');
      expect(item.value('sections'),'323, 504 IPC');
      expect(item.value('next_date'),'2027-02-22');
      expect(item.value('stage'),source == paragraph ? '' : 'साक्ष्य');
      expect(item.value('remarks'),contains('पेशी का समय: प्रातः 11:00 बजे'));
      expect(item.people,hasLength(2));
      final witness = item.people.singleWhere((p)=>p.kind=='witness');
      expect(witness.name.value,'नमूना गवाह');
      expect(witness.value('relative_name'),'नमूना पिता');
      expect(witness.value('residence'),'उदाहरण ग्राम');
      expect(witness.value('person_police_station'),'उदाहरण द्वितीय');
      expect(witness.value('person_district'),'परीक्षण अन्य जनपद');
      expect(witness.value('phone'),'');
      expect(item.people.singleWhere((p)=>p.kind=='accused').name.value,'उदाहरण अभियुक्त');
    });
  }
  test('conflicting case identity is blocked', () {
    for (final text in [
      '$paragraph\nमुकदमा संख्या: 999/2021',
      'अपराध संख्या: 52/2019\nअपराध वर्ष: 2020',
      'न्यायालय: CJM-7\nकोर्ट संख्या: 9',
    ]) {
      final result = CaseTextEntry.parse(text);
      expect(result.blocked,isTrue);
      expect(result.canFill,isFalse);
    }
  });
  test('missing and invalid fields remain blank', () {
    final result = CaseTextEntry.parse('मुकदमा संख्या: 812/2020\nतारीख पेशी: 31/02/2027\n'
      'साक्षी का नाम: नमूना गवाह\nमोबाइल नंबर: अंकित नहीं है');
    expect(result.canFill,isTrue);
    expect(result.proposal.value('year'),'');
    expect(result.proposal.value('next_date'),'');
    expect(result.proposal.people.single.value('phone'),'');
  });
  test('main table station after accused name belongs to case', () {
    final result = CaseTextEntry.parse('| अभियुक्त का नाम | उदाहरण अभियुक्त |\n'
      '| थाना | उदाहरण प्रथम |\n| अपराध संख्या | 52/2019 |');
    expect(result.proposal.value('thana'),'उदाहरण प्रथम');
    expect(result.proposal.people.single.value('person_police_station'),'');
  });
  test('same-name conflicting details require manual review', () {
    final result = CaseTextEntry.parse('अपराध संख्या: 52/2019\nसाक्षी का नाम: नमूना गवाह\n'
      'पिता का नाम: नमूना प्रथम\nसाक्षी का नाम: नमूना गवाह\nपिता का नाम: नमूना द्वितीय');
    expect(result.canFill,isTrue);
    expect(result.proposal.people,isEmpty);
    expect(result.warnings,isNotEmpty);
  });
  test('unscoped witness details and directions cannot create a case', () {
    for (final text in [
      '### साक्षी का विवरण\nथाना: उदाहरण द्वितीय\nजिला: परीक्षण जनपद',
      'साक्षी सम्मन\nनिर्देश: साक्षी न्यायालय में उपस्थित हो।',
    ]) {
      final result = CaseTextEntry.parse(text);
      expect(result.canFill,isFalse);
      expect(result.proposal.value('thana'),'');
    }
  });
  test('unsupported guarantor lines do not alter the preceding witness', () {
    final result = CaseTextEntry.parse('मुकदमा संख्या: 17/2026\n'
      'साक्षी: नमूना गवाह\nपिता का नाम: नमूना पिता\n'
      'मोबाइल: 9000000001\nजमानतदार का नाम: अलग व्यक्ति\n'
      'पिता का नाम: अलग पिता\nपता: अलग गाँव\nमोबाइल: 9000000002\n'
      'थाना: अलग थाना\nजनपद: अलग जनपद\n'
      'मुकदमे का थाना: मुकदमा थाना\nतारीख पेशी: 25/12/2026\n'
      'अभियुक्त: उदाहरण व्यक्ति\nपता: अभियुक्त का निवास');
    final witness = result.proposal.people.first;
    final accused = result.proposal.people.last;
    expect(result.canFill, isTrue);
    expect(result.proposal.people.map((person) => person.kind), [
      'witness', 'accused',
    ]);
    expect(witness.value('relative_name'), 'नमूना पिता');
    expect(witness.value('phone'), '9000000001');
    expect(witness.value('residence'), isEmpty);
    expect(witness.value('person_police_station'), isEmpty);
    expect(witness.value('person_district'), isEmpty);
    expect(accused.name.value, 'उदाहरण व्यक्ति');
    expect(accused.value('residence'), 'अभियुक्त का निवास');
    expect(result.proposal.value('thana'), 'मुकदमा थाना');
    expect(result.proposal.value('next_date'), '2026-12-25');
    final remarks = result.proposal.value('remarks');
    for (final detail in ['अलग व्यक्ति', 'अलग पिता', 'अलग गाँव',
      '9000000002', 'अलग थाना', 'अलग जनपद']) {
      expect(remarks, contains(detail));
    }
    expect(result.warnings, anyElement(contains('जमानतदार/प्रतिभू')));
  });

  test('inline unsupported role terminates accused scope until next witness', () {
    final result = CaseTextEntry.parse('मुकदमा संख्या: 17/2026, '
      'अभियुक्त: पहला व्यक्ति, जमानतदार दूसरा व्यक्ति, '
      'पिता: अलग पिता, पता: अलग गाँव, PNO: 001234567, '
      'गवाह: तीसरा व्यक्ति, पिता: गवाह पिता, '
      'पता: गवाह गाँव, तारीख पेशी: 25/12/2026');
    final people = result.proposal.people;
    expect(people.map((person) => person.name.value), [
      'पहला व्यक्ति', 'तीसरा व्यक्ति',
    ]);
    expect(people.first.details, isEmpty);
    expect(people.last.value('relative_name'), 'गवाह पिता');
    expect(people.last.value('residence'), 'गवाह गाँव');
    expect(people.last.value('pno'), isEmpty);
    expect(result.proposal.value('next_date'), '2026-12-25');
    final remarks = result.proposal.value('remarks');
    expect(remarks, contains('जमानतदार दूसरा व्यक्ति'));
    expect(remarks, contains('PNO: 001234567'));
  });

  test('blank guarantor table heading clears scope until new supported heading', () {
    final result = CaseTextEntry.parse('''
| मुकदमा संख्या | 17/2026 |
| साक्षी का नाम | उदाहरण गवाह |
| प्रतिभू का विवरण | |
| नाम | अलग व्यक्ति |
| पिता का नाम | अलग पिता |
| पता | अलग गाँव |
| मोबाइल नंबर | 9000000002 |
### अभियुक्त का विवरण
| नाम | उदाहरण आरोपी |
| पता | आरोपी गाँव |
| पहली अज्ञात पंक्ति | छोड़ा गया मान |
''');
    final people = result.proposal.people;
    expect(people.map((person) => person.name.value), [
      'उदाहरण गवाह', 'उदाहरण आरोपी',
    ]);
    expect(people.first.details, isEmpty);
    expect(people.last.value('residence'), 'आरोपी गाँव');
    expect(people.last.value('phone'), isEmpty);
    expect(result.proposal.value('remarks'), contains('प्रतिभू का विवरण'));
    expect(result.proposal.value('remarks'), contains('अलग पिता'));
    expect(result.proposal.value('remarks'), contains('9000000002'));
  });

  test('numbered guarantor heading alone creates no case', () {
    const input = '१. जमानतदार का विवरण:\nनाम: अलग व्यक्ति\nपता: अलग गाँव';
    final result = CaseTextEntry.parse(input);
    expect(result.canFill, isFalse);
    expect(result.proposal.people, isEmpty);
    expect(result.sourceText, input);
    expect(result.warnings, anyElement(contains('जमानतदार/प्रतिभू')));
  });

  test('English guarantor labels stop subsequent Hindi personal fields', () {
    final result = CaseTextEntry.parse('मुकदमा संख्या: 17/2026; '
      'साक्षी: पहला व्यक्ति; surety: Second Person; '
      'पति का नाम: तीसरा व्यक्ति; मोबाइल नंबर: 9000000002; '
      'मुकदमे का थाना: मुकदमा थाना');
    final witness = result.proposal.people.single;
    expect(witness.name.value, 'पहला व्यक्ति');
    expect(witness.details, isEmpty);
    expect(result.proposal.value('thana'), 'मुकदमा थाना');
    expect(result.proposal.value('remarks'), contains('surety: Second Person'));
    expect(result.proposal.value('remarks'), contains('पति का नाम: तीसरा व्यक्ति'));
  });

  test('Markdown plus Excel TSV maps three accused and six witnesses separately', () {
    const source = '''
### मुकदमे का विवरण
| विवरण | प्राप्त जानकारी |
| --- | --- |
| मुकदमा सं० | 812/2020 |
| मु०अ०सं० | 52/2019 |
| धारा | 323, 504 IPC |
| न्यायालय | CJM-7 |
| थाना | केस थाना |
| अगली पेशी | २१ जनवरी २०२७ |
| अन्य कागज | नमूना संलग्न |

### अभियुक्तगण
| क्र०सं० | नाम | पिता/पति का नाम | संबंध | पूरा पता |
| --- | --- | --- | --- | --- |
| 1 | काल्पनिक अजय | उदाहरण देव | पिता | पहला ग्राम |
| 2 | काल्पनिक बेला | उदाहरण दीप | पति | दूसरा ग्राम |
| 3 | काल्पनिक चंदन | उदाहरण धीर | पिता | तीसरा ग्राम |

### साक्षियों की सूची
क्रमांक\tनाम\tपिता\tपता\tPNO\tमोबाइल
1\tगवाह अनीता\tपिता अमर\tपहला पता\t000123456\t9000000001
2\tगवाह बादल\tपिता उदय\tदूसरा पता\t\t9000000002
3\tगवाह चेतना\tपिता ओम\tतीसरा पता\t\t
4\tगवाह दिनेश\tपिता कमल\tचौथा पता\t000345678\t9000000004
5\tगवाह ईशा\tपिता किशोर\tपाँचवाँ पता\t\t9000000005
6\tगवाह फिरोज\tपिता कुशल\tछठा पता\t000567890\t
''';
    final result = CaseTextEntry.parse(source);
    expect(result.canFill,isTrue,reason:result.warnings.join('\n'));
    expect(result.sourceText,source);
    final p = result.proposal;
    expect(p.value('case_no'),'812/2020');
    expect(p.value('crime_no'),'52');
    expect(p.value('year'),'2019');
    expect(p.value('thana'),'केस थाना');
    expect(p.value('next_date'),'2027-01-21');
    expect(p.value('remarks'),contains('अन्य कागज: नमूना संलग्न'));
    final accused = p.people.where((x) => x.kind == 'accused').toList();
    final witness = p.people.where((x) => x.kind == 'witness').toList();
    expect(accused,hasLength(3));
    expect(witness,hasLength(6));
    expect(accused[1].value('relative_name'),'उदाहरण दीप');
    expect(accused[1].value('relationship'),'पति');
    expect(witness[0].value('pno'),'000123456');
    expect(witness[1].value('pno'),isEmpty);
    expect(witness[1].value('phone'),'9000000002');
    expect(witness[2].value('phone'),isEmpty);
    expect(witness[5].value('pno'),'000567890');
    expect(witness[5].value('phone'),isEmpty);
    expect(witness[5].value('residence'),'छठा पता');
  });

  test('explicit role column isolates invalid witness, surety and generic details', () {
    final result = CaseTextEntry.parse('''
मुकदमा संख्या: 31/2026
| प्रकार | नाम | पता | मोबाइल | PNO |
| --- | --- | --- | --- | --- |
| साक्षी | काल्पनिक गवाह | प्रथम ग्राम | 9000000001 | 012345678 |
| साक्षी | शायद कोई नाम | दूसरा ग्राम | 9000000002 | 098765432 |
| जमानतदार | अलग नाम | अलग ग्राम | 9000000003 | 876543210 |
| अनजान | अनिश्चित व्यक्ति | अन्य ग्राम | 9000000004 | 787654321 |
| अभियुक्त | उदाहरण आरोपी | अंतिम ग्राम | | |
''');
    final people = result.proposal.people;
    expect(people.map((p) => p.name.value),['काल्पनिक गवाह','उदाहरण आरोपी']);
    expect(people.first.value('phone'),'9000000001');
    expect(people.last.value('residence'),'अंतिम ग्राम');
    expect(result.proposal.value('remarks'),contains('शायद कोई नाम'));
    expect(result.proposal.value('remarks'),contains('अलग ग्राम'));
    expect(result.proposal.value('remarks'),contains('अन्य ग्राम'));
    expect(result.warnings,isNotEmpty);
  });

  test('short exact labels, bullets and paragraph clauses do not guess dates', () {
    final result = CaseTextEntry.parse('''
• **मुकदमा सं.**: 17/2026   मु.अ.सं.: 52/2025
- **धारा**: 323, 504 IPC
इस मुकदमे में न्यायालय CJM-18 है। थाना नमूना थाना है। अगली पेशी 21 जनवरी 2027 को है।
आरोप पत्र की तिथि: 01/12/2026
न्यायालय संज्ञान की तिथि: 03/12/2026
नोट: पुराने पत्र का न्यायालय: CJM-99, तारीख पेशी: 11/12/26
### साक्षीगण
१. काल्पनिक लता पुत्री उदाहरण पिता
२. काल्पनिक विवेक
• काल्पनिक सुनील
''');
    final p = result.proposal;
    expect(result.canFill,isTrue,reason:result.warnings.join('\n'));
    expect(p.value('case_no'),'17/2026');
    expect(p.value('crime_no'),'52');
    expect(p.value('year'),'2025');
    expect(p.value('court'),'CJM-18');
    expect(p.value('thana'),'नमूना थाना');
    expect(p.value('next_date'),'2027-01-21');
    expect(p.value('cognizance_date'),'2026-12-03');
    expect(p.value('chargesheet_date'),isEmpty);
    expect(p.value('remarks'),contains('आरोप पत्र की तिथि: 01/12/2026'));
    expect(p.value('remarks'),contains('CJM-99'));
    expect(p.people.map((person) => person.name.value),
        ['काल्पनिक लता','काल्पनिक विवेक','काल्पनिक सुनील']);
    expect(p.people.first.value('relative_name'),'उदाहरण पिता');
  });

  test('doubt marker, opposing dates and unidentified PNO never become values', () {
    final result = CaseTextEntry.parse('''
मुकदमा सं: 17
अगली पेशी: 22/02/2027?
संज्ञान दिनांक: 24/02/2027
न्यायालय संज्ञान दिनांक: 21/02/2027
साक्षी: स्पष्ट नाम
PNO: 123456? या 123457
गवाह: शायद अलग नाम
मोबाइल: 9000000001
साक्षी: दूसरा नाम
पीएनओ: ०००१०१०३२
''');
    final p = result.proposal;
    expect(p.value('case_no'),'17');
    expect(p.value('next_date'),isEmpty);
    expect(p.value('cognizance_date'),isEmpty);
    expect(p.people.map((x)=>x.name.value),['स्पष्ट नाम','दूसरा नाम']);
    expect(p.people.first.value('pno'),isEmpty);
    expect(p.people.first.value('phone'),isEmpty);
    expect(p.people.last.value('pno'),'000101032');
    expect(result.warnings,anyElement(contains('अलग मान')));
    expect(p.value('remarks'),contains('123456?'));
  });

  test('horizontal CSV retains empty columns and distinguishes case station', () {
    final result = CaseTextEntry.parse('''
मुकदमा संख्या,अपराध संख्या,धारा,थाना,तारीख पेशी
17/2026,52/2025,"323, 504 IPC",नमूना थाना,21/01/2027

साक्षी का नाम,पिता का नाम,पता,pno,मोबाइल
काल्पनिक नाम,काल्पनिक पिता,"पहला गाँव, नमूना जिला",,9000000001
''');
    final p = result.proposal;
    expect(p.value('thana'),'नमूना थाना');
    expect(p.value('sections'),'323, 504 IPC');
    expect(p.people.single.value('residence'),'पहला गाँव, नमूना जिला');
    expect(p.people.single.value('pno'),isEmpty);
    expect(p.people.single.value('phone'),'9000000001');
  });

  test('malformed row does not shift identity and bare note dates stay unfilled', () {
    final result = CaseTextEntry.parse('''
मुकदमा संख्या: 26
पुरानी सूची में न्यायालय: CJM-18 तारीख पेशी: 31/12/2026
| साक्षी का नाम | पिता | मोबाइल |
| --- | --- | --- |
| सही गवाह | सही पिता | 9000000001 |
| टूटी पंक्ति | 9000000002 |
''');
    final p = result.proposal;
    expect(p.value('court'),isEmpty);
    expect(p.value('next_date'),isEmpty);
    expect(p.people.single.value('phone'),'9000000001');
    expect(p.value('remarks'),contains('टूटी पंक्ति'));
  });


  test('inline alternatives, indexed witnesses and crossed role columns', () {
    final result = CaseTextEntry.parse('''
मुकदमा संख्या: 17/2026
गवाह 1: स्पष्ट व्यक्ति PNO 123456 या 234567
गवाह 2: राकेश या सुनील
गवाह 3: तीसरा व्यक्ति
| अभियुक्त का नाम | साक्षी का पता |
| --- | --- |
| अलग अभियुक्त | गलत व्यक्ति का पता |
''');
    final p = result.proposal;
    expect(p.people.map((x)=>x.name.value),['स्पष्ट व्यक्ति','तीसरा व्यक्ति','अलग अभियुक्त']);
    expect(p.people.first.value('pno'),isEmpty);
    expect(p.people.last.value('residence'),isEmpty);
    expect(p.value('remarks'),contains('123456 या 234567'));
    expect(p.value('remarks'),contains('राकेश या सुनील'));
    expect(p.value('remarks'),contains('गलत व्यक्ति का पता'));
  });

}
