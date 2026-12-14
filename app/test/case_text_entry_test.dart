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
}
