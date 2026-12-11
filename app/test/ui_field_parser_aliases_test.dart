import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/ui/app_fields.dart';
import 'package:court_pairvi_register/utils/constants.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'displayed case labels fill canonical fields through local AI commands',
    () {
      const expected = <String, String>{
        'case_no': '12/2026',
        'crime_no': '41/2026',
        'year': '2026',
        'cnr': 'UPAB012345672026',
        'thana': 'नगर',
        'sections': '323 IPC',
        'parties': 'राज्य बनाम काल्पनिक व्यक्ति',
        'court': 'CJM',
        'next_date': '2026-12-20',
        'officer': 'काल्पनिक अधिकारी',
        'chargesheet_date': '2026-12-01',
        'cognizance_date': '2026-12-03',
        'charge_date': '2026-12-05',
        'stage': 'आरोप',
        'file_category': 'Action Plan',
        'chief_exam': '1',
        'cross_exam': 'आंशिक',
        're_exam': 'नहीं',
        'remaining_witnesses': '2',
        'next_action': 'दस्तावेज जमा करें',
        'remarks': 'अभिलेख सत्यापन आवश्यक',
        'disposal_note': 'आदेश की प्रति देखें',
        'summon_status': 'Not Issued',
        'custody_status': 'ज़मानत पर',
        'disposal_status': 'लंबित',
        'pending_since_date': '2026-11-01',
      };
      final lines = <String>[];
      for (final entry in expected.entries) {
        final displayed = entry.key.endsWith('_date')
            ? entry.value.split('-').reversed.join('/')
            : AppFieldRegistry.optionLabel(entry.key, entry.value);
        lines.add('${AppFieldRegistry.label(entry.key)}: $displayed');
      }
      final plan = PairviLocalCommands.interpret(
        lines.join('\n'),
        caseOnly: true,
      )!;
      expect(plan.action, PairviAiAction.caseDraft);
      expect(plan.cases, hasLength(1));
      final record = plan.cases.single;
      for (final entry in expected.entries) {
        expect(record.value(entry.key), entry.value, reason: entry.key);
      }
      expect(
        record.fields.singleWhere((field) => field.key == 'stage').evidence,
        'कार्यवाही की स्थिति: आरोप निर्धारण',
      );
      expect(
        record.fields.singleWhere((field) => field.key == 'officer').evidence,
        'अभियोजन अधिकारी / पैरोकार: काल्पनिक अधिकारी',
      );
      expect(record.fields.every((field) => field.page == 0), isTrue);
    },
  );

  test('each displayed stage, file category, and summons option keeps its stored value', () {
    final choices = <String, List<String>>{
      'stage': AppConstants.stages,
      'file_category': AppConstants.fileCategories,
      'summon_status': AppConstants.caseSummonStatuses,
    };
    for (final field in choices.entries) {
      for (final stored in field.value) {
        final line =
            '${AppFieldRegistry.label(field.key)}: '
            '${AppFieldRegistry.optionLabel(field.key, stored)}';
        final plan = PairviLocalCommands.interpret(line, caseOnly: true)!;
        expect(plan.cases.single.value(field.key), stored, reason: line);
        final source = PrintedOcrParser.parse(line).candidates.single;
        expect(source.value, stored, reason: line);
        expect(source.rawLine, line);
        expect(source.line, 1);
      }
    }
  });

  test(
    'witness-only form retains case identity from the displayed FIR label',
    () {
      const text =
          'अपराध संख्या (FIR): 41/2026\n'
          'साक्षी का नाम: रवि पिता मोहन निवासी ग्राम नमूना';
      final plan = PairviLocalCommands.interpret(
        text,
        caseOnly: true,
        form: PairviAiForm.witness,
      )!;
      expect(plan.cases.single.value('crime_no'), '41/2026');
      final person = plan.cases.single.people.single;
      expect(person.kind, 'witness');
      expect(person.name.value, 'रवि');
      expect(person.value('relative_name'), 'मोहन');
      expect(person.value('residence'), 'ग्राम नमूना');
    },
  );

  test(
    'display aliases still require an exact label and valid dates/options',
    () {
      const prose =
          'आज कार्यवाही की स्थिति: आरोप निर्धारण\n'
          'अगली पेशी की तारीख लिखें: 20/12/2026\n'
          'नोट में अभियोजन अधिकारी / पैरोकार: कोई नाम\n'
          'यह आरोपपत्र भेजने की तारीख: 01/12/2026';
      expect(PairviLocalCommands.interpret(prose, caseOnly: true), isNull);

      const invalid =
          'थाना: नगर\n'
          'अगली पेशी की तारीख: 31/02/2026\n'
          'संज्ञान की तारीख: कल\n'
          'कार्यवाही की स्थिति: शायद आरोप निर्धारण\n'
          'कार्यवाही की तारीख: 10/12/2026';
      final plan = PairviLocalCommands.interpret(invalid, caseOnly: true)!;
      expect(plan.cases.single.fields.map((field) => field.key), ['thana']);
      expect(
        plan.cases.single.value('next_date'),
        isEmpty,
        reason: 'A past hearing must not become a next hearing',
      );
    },
  );

  const fir =
      'I.I.F.-I\nP.S.: उदाहरणपुर\nFIR No.: 123\nYear: 2026\n'
      'S.No. | Acts | Sections\n1 | IPC | 379';
  const charge =
      'I.I.F.-V\nP.S.: उदाहरणपुर\nFIR No.: 123\nYear: 2026\n'
      'S.No. | Acts | Sections\n1 | IPC | 380\n'
      'अभियोजन अधिकारी / पैरोकार: काल्पनिक अधिकारी\n'
      'आरोपपत्र भेजने की तारीख: 01/12/2026';

  test(
    'new aliases preserve page evidence and matching charge-sheet precedence',
    () {
      final draft = PrintedOcrParser.parsePages([fir, charge]);
      final sections = draft.candidates
          .where((row) => row.key == 'sections')
          .toList();
      expect(sections.first.sourceType, 'charge_sheet');
      expect(sections.first.value, '380 (IPC)');
      expect(sections.first.page, 2);
      expect(sections.last.sourceType, 'fir');
      expect(sections.last.superseded, isTrue);
      final officer = draft.candidates.singleWhere(
        (row) => row.key == 'officer',
      );
      expect(officer.page, 2);
      expect(officer.line, 7);
      expect(officer.rawLine, 'अभियोजन अधिकारी / पैरोकार: काल्पनिक अधिकारी');
      final date = draft.candidates.singleWhere(
        (row) => row.key == 'chargesheet_date',
      );
      expect(date.value, '2026-12-01');
      expect(date.page, 2);
      expect(date.line, 8);
      expect(date.rawLine, 'आरोपपत्र भेजने की तारीख: 01/12/2026');
    },
  );

  test('new aliases cannot establish precedence for a different FIR', () {
    final draft = PrintedOcrParser.parsePages([
      fir,
      charge.replaceFirst('FIR No.: 123', 'FIR No.: 124'),
    ]);
    expect(draft.candidates.any((row) => row.superseded), isFalse);
    expect(draft.hasConflict('crime_no'), isTrue);
    expect(draft.hasConflict('sections'), isTrue);
  });
}
