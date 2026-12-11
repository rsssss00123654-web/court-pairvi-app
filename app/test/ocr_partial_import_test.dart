import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('collapsed bilingual accused table recovers explicitly bounded fields', () {
    final draft = PrintedOcrParser.parse(
      'FIRST INFORMATION REPORT\n'
      'Details of known / suspected / unknown accused with full particulars\n'
      'S.No. Name (नाम) | Alias (उपनाम)\n'
      "Relative's Name Present Address\n"
      '(क्र.सं.) (रिश्तेदार का नाम) (वर्तमान पता)\n'
      '1 राम पिता का नाम : मोहन 1. ग्राम उदाहरणपुर\n'
      '2 श्याम पिता का नाम : 1. ग्राम नमूनापुर',
    );
    final persons = draft.candidates.where((c) => c.key == 'accused').toList();
    expect(persons.map((c) => c.value), ['राम', 'श्याम']);
    expect(persons.first.identity?.relativeName, 'मोहन');
    expect(persons.first.identity?.residence, 'ग्राम उदाहरणपुर');
    expect(persons.last.identity?.relativeName, isNull);
    expect(persons.last.identity?.residence, 'ग्राम नमूनापुर');
    expect(draft.candidates.where((c) => c.key == 'thana'), isEmpty);
  });

  test('ambiguous wrapped row keeps only evidenced name, not mixed details', () {
    final draft = PrintedOcrParser.parse(
      'Details of witnesses\n'
      "S.No. Name Alias Relative's Name Present Address\n"
      '1 राम पिता का नाम : मोहन 1. ग्राम उदाहरणपुर,\n'
      'unlabelled continuation\n'
      '2 श्याम पिता का नाम : सोहन पता: ग्राम नमूनापुर',
    );
    final persons = draft.candidates.where((c) => c.key == 'witness').toList();
    expect(persons.map((c) => c.value), ['राम', 'श्याम']);
    expect(persons.first.identity?.relativeName, isNull);
    expect(persons.first.identity?.residence, isNull);
    expect(persons.last.identity?.relativeName, 'सोहन');
    expect(persons.last.identity?.residence, 'ग्राम नमूनापुर');
  });

  test('unlabelled merged names are not guessed', () {
    final draft = PrintedOcrParser.parse(
      'Details of witnesses\n'
      "S.No. Name Alias Relative's Name Present Address\n"
      '1 राम मोहन ग्राम उदाहरणपुर',
    );
    expect(draft.candidates.where((c) => c.isPerson), isEmpty);
  });

  test('partial scans preselect only missing unambiguous fields', () {
    final first = PrintedOcrParser.parse('अपराध संख्या: 42/2026\nधारा: 323 IPC');
    final filled = <String, String>{};
    void apply(OcrDraft draft) {
      final selected = draft.suggestedScalarSelections(
        canFill: (_) => true,
        isEmpty: (c) => !filled.containsKey(c.key),
      );
      for (final i in selected) {
        final candidate = draft.candidates[i];
        filled[candidate.key] = candidate.value;
      }
    }
    apply(first);
    apply(PrintedOcrParser.parse(
      'अपराध संख्या: 99/2026\nमुकदमा संख्या: 12/2026\n'
      'थाना: उदाहरणपुर\nथाना: नमूनापुर',
    ));
    expect(filled['crime_no'], '42/2026');
    expect(filled['case_no'], '12/2026');
    expect(filled['sections'], '323 IPC');
    expect(filled['year'], '2026');
    expect(filled.containsKey('thana'), isFalse);
    expect(filled.containsKey('officer'), isFalse);
  });
}
