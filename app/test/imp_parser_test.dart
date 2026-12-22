import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/parser_person_match.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic values only; no real court or personal data.
String notice(int n, {int? code}) =>
    'डाक संख्या: $n\nडाक की श्रेणी: उच्च न्यायालय से संबंधित नोटिस\n'
    'न्यायालय का नाम: CJM-18\nवाद संख्या: Criminal Misc. No. ${code ?? 10000+n}(528)/2026\n'
    'वाद शीर्षक: नमूना वादी बनाम राज्य\nअग्रिम तिथि: 23/12/2026';

class _MemoryStore implements SecureValueStore {
  final values = <String,String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key,String value) async { values[key] = value; }
}

void main() {
  test('IMP case learns only confirmed generic role labels, not names', () async {
    final store = _MemoryStore();
    await CaseTextEntry.learnReviewed(['गवाह का पूर्ण नाम: नमूना कुमार'], {},
      savedPeople: {'witness':['नमूना कुमार']}, store:store);
    final learned = await CaseParserLearning.readPaste(store:store);
    expect(learned['गवाह का पूर्ण नाम'], 'witness');
    expect(store.values.values.join(' '), isNot(contains('नमूना कुमार')));
    final result = CaseTextEntry.parse('गवाह का पूर्ण नाम: दूसरा कुमार', learned:learned);
    expect(result.proposal.people.single.name.value, 'दूसरा कुमार');
    expect(await CaseParserLearning.teachReviewedRole('निजी नाम', 'नमूना कुमार',
      ['नमूना कुमार'], store:store), isFalse);
    expect(await CaseParserLearning.teachReviewedRole('अभियुक्त का पूरा नाम', 'नमूना कुमार',
      ['नमूना कुमार','नमूना कुमार'], store:store), isFalse);
  });
  test('IMP unlearned generic role heading never creates a spurious person', () {
    final result = CaseTextEntry.parse('गवाह का पूर्ण नाम: नमूना कुमार');
    expect(result.proposal.people, isEmpty);
    expect(result.warnings, isNotEmpty);
  });
  test('IMP learned inline role headings preserve distinct names and details', () {
    final result = CaseTextEntry.parse(
      'गवाह का पूर्ण नाम: पहला कुमार पिता का नाम: प्रथम लाल '
      'गवाह का पूर्ण नाम: दूसरा कुमार पिता का नाम: द्वितीय लाल',
      learned: const {'गवाह का पूर्ण नाम':'witness'},
    );
    expect(result.proposal.people.map((p) => p.name.value),
        ['पहला कुमार','दूसरा कुमार']);
    expect(result.proposal.people.map((p) => p.value('relative_name')),
        ['प्रथम लाल','द्वितीय लाल']);
  });
  test('IMP independently detailed same-name witnesses stay separate', () {
    final result = CaseTextEntry.parse('साक्षी का नाम: नमूना कुमार\nपिता का नाम: प्रथम लाल\nपता: ग्राम प्रथम\n'
        'साक्षी का नाम: नमूना कुमार\nपिता का नाम: द्वितीय लाल\nपता: ग्राम द्वितीय');
    expect(result.proposal.people, hasLength(2));
  });
  for (final count in [1,5,10,20,50,100]) {
    test('IMP numbered Dak batch $count preserves every record and date', () {
      final parsed = DakIntakeService.fromText(
        List.generate(count, (i) => notice(i+1)).join('\n\n'));
      expect(parsed, hasLength(count));
      for (var i = 0; i < count; i++) {
        expect(parsed[i].category, DakCategory.highCourt);
        expect(parsed[i].fields['appeal_no'], 'Criminal Misc. No. ${10001+i}(528)/2026');
        expect(parsed[i].fields['next_date'], '2026-12-23');
        expect(parsed[i].originalText, notice(i+1));
      }
    });
  }
  test('IMP duplicate and gapped Dak numbers retain both source records', () {
    final parsed = DakIntakeService.fromText(
        [notice(1), notice(3), notice(3, code: 19000)].join('\n'));
    expect(parsed, hasLength(3));
    expect(parsed[1].warnings.join(' '), contains('छूटा'));
    expect(parsed[2].warnings.join(' '), contains('दो बार'));
  });
  test('IMP two numbered identical names are different witnesses', () {
    final result = CaseTextEntry.parse('साक्षी संख्या: 1\nसाक्षी का नाम: नमूना कुमार\n'
        'पिता का नाम: प्रथम लाल\nसाक्षी संख्या: 2\nसाक्षी का नाम: नमूना कुमार\n'
        'पिता का नाम: द्वितीय लाल');
    expect(result.proposal.people, hasLength(2));
    expect(result.proposal.people.map((p) => p.value('relative_name')),
        ['प्रथम लाल','द्वितीय लाल']);
  });
  test('IMP numbered person keeps clear name when father is conflicted', () {
    final result = CaseTextEntry.parse('साक्षी संख्या: 1\nसाक्षी का नाम: नमूना कुमार\n'
        'पिता का नाम: प्रथम लाल\nपिता का नाम: द्वितीय लाल');
    expect(result.proposal.people, hasLength(1));
    expect(result.proposal.people.single.name.value, 'नमूना कुमार');
    expect(result.proposal.people.single.value('relative_name'), '');
    expect(result.warnings, isNotEmpty);
  });
  test('IMP numbered Dak witness names need no invented address', () {
    final result = DakIntakeService.fromText('डाक की श्रेणी: साक्षी सम्मन\n'
        'साक्षी संख्या: 1\nसाक्षी का नाम: नमूना कुमार\n'
        'साक्षी संख्या: 2\nसाक्षी का नाम: नमूना कुमार').single;
    expect(result.fields['recipient_name']?.split('\n'), ['1. नमूना कुमार','2. नमूना कुमार']);
  });
  test('IMP 30 Dak witnesses with individually scoped addresses', () {
    final source = ['डाक की श्रेणी: साक्षी सम्मन', 'कुल साक्षियों की संख्या: 30',
      for(var i=1;i<=30;i++) 'साक्षी संख्या: $i\nसाक्षी का नाम: नमूना कुमार\n'
          'पिता का नाम: परीक्षण लाल\nपता: ग्राम परीक्षण, थाना नमूना, जनपद उदाहरण, मार्ग संख्या $i',
    ].join('\n');
    final parsed = DakIntakeService.fromText(source).single;
    final names = parsed.fields['recipient_name'];
    expect(names?.split('\n'), hasLength(30));
    expect(names, contains('30. नमूना कुमार'));
    DakRecord(receivedDate:'2026-12-22', category: parsed.category, fields: parsed.fields).validate();
  });
  test('IMP safe learning allows only matching generic roles', () {
    expect(DakLearning.validRule('साक्षी का पूर्ण नाम','recipient_name'), isTrue);
    expect(DakLearning.validRule('साक्षी का पूर्ण नाम','applicant_name'), isFalse);
    expect(DakLearning.validRule('नमूना कुमार','recipient_name'), isFalse);
  });
  test('IMP matching enriches only empty values', () {
    final a = {'pno':'१२३४५६७८९','relative_name':'प्रथम लाल','residence':''};
    final b = {'pno':'123456789','relative_name':'द्वितीय लाल','residence':'नमूना'};
    expect(ParserPersonMatch.corroborates(a,b,['pno']), isTrue);
    expect(ParserPersonMatch.contradicts(a,b,['relative_name']), isTrue);
    expect(ParserPersonMatch.fillMissing(a,b), {...a,'residence':'नमूना'});
  });
  // 120 independent regressions: 6 distinct layouts / aliases × 20
  // independent case identifiers and hearing days.
  for (var i=1;i<=20;i++) {
    final date = '${i.toString().padLeft(2,'0')}/12/2026';
    final iso = '2026-12-${i.toString().padLeft(2,'0')}';
    final number = 2000+i;
    final formats = [
      'मुकदमा संख्या: $number/2026\nअपराध संख्या: $i/2025\nतारीख पेशी: $date',
      'Case No: $number/2026\nFIR No: $i/2025\nNext Date: $date',
      '| विवरण | प्राप्त जानकारी |\n|---|---|\n| मुकदमा संख्या | $number/2026 |\n| अपराध संख्या | $i/2025 |\n| तारीख पेशी | $date |',
      'मुकदमा नंबर: $number/2026\nअपराध नंबर: $i/2025\nअगली तारीख: $date',
      'वाद संख्या: $number/2026\nएफआईआर: $i/2025\nपेशी की तिथि: $date',
      'case number: $number/2026\nfir: $i/2025\nhearing date: $date',
    ];
    for (var f=0;f<formats.length;f++) {
      test('IMP structured case layout $f seed $i', () {
        final parsed = CaseTextEntry.parse(formats[f]);
        expect(parsed.canFill, isTrue, reason:parsed.warnings.join(' '));
        expect(parsed.proposal.value('case_no'), '$number/2026');
        expect(parsed.proposal.value('crime_no'), '$i');
        expect(parsed.proposal.value('year'), '2025');
        expect(parsed.proposal.value('next_date'), iso);
      });
    }
  }
}
