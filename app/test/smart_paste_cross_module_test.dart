import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Synthetic values only. The same labelled document can go into either
  // entry box, but each flow must retain its own schema and person semantics.
  const rows = <(String, String)>[
    ('न्यायालय', 'सीजेएम 17'),
    ('मुकदमा संख्या', '642/2028'),
    ('अपराध संख्या', '71/2027'),
    ('धारा', '323, 504 IPC'),
    ('तारीख पेशी', '24/03/2029'),
    ('साक्षी', 'परीक्षण शालिनी'),
    ('पिता का नाम', 'परीक्षण आनंद'),
    ('पता', 'नमूना ग्राम'),
  ];
  final variants = <String, String>{
    'labelled paragraph':
        'साक्षी सम्मन, ${rows.map((r) => '${r.$1}: ${r.$2}').join(', ')}',
    'bullets':
        'साक्षी सम्मन\n${rows.map((r) => '• ${r.$1}: ${r.$2}').join('\n')}',
    'markdown grid':
        'साक्षी सम्मन\n| विवरण | जानकारी |\n| --- | --- |\n'
        '${rows.map((r) => '| ${r.$1} | ${r.$2} |').join('\n')}',
    'Excel TSV':
        'साक्षी सम्मन\nविवरण\tजानकारी\n'
        '${rows.map((r) => '${r.$1}\t${r.$2}').join('\n')}',
  };
  for (final variant in variants.entries) {
    test('${variant.key} has consistent case and Dak autofill', () {
      final caseResult = CaseTextEntry.parse(variant.value);
      expect(
        caseResult.canFill,
        isTrue,
        reason: caseResult.warnings.join('\n'),
      );
      final caseProposal = caseResult.proposal;
      expect(caseProposal.value('case_no'), '642/2028');
      expect(caseProposal.value('crime_no'), '71');
      expect(caseProposal.value('year'), '2027');
      expect(caseProposal.value('next_date'), '2029-03-24');
      final witness = caseProposal.people.singleWhere(
        (p) => p.kind == 'witness',
      );
      expect(witness.name.value, 'परीक्षण शालिनी');
      expect(witness.value('relative_name'), 'परीक्षण आनंद');
      expect(witness.value('residence'), 'नमूना ग्राम');

      final dak = DakIntakeService.fromText(variant.value).single;
      expect(dak.category, DakCategory.witnessSummons);
      expect(dak.fields['case_no'], '642/2028');
      expect(dak.fields['crime_no'], '71/2027');
      expect(dak.fields['next_date'], '2029-03-24');
      expect(dak.fields['recipient_name'], contains('परीक्षण शालिनी'));
      expect(dak.fields['recipient_name'], contains('परीक्षण आनंद'));
      expect(dak.fields['recipient_name'], contains('नमूना ग्राम'));
      expect(dak.originalText, contains('परीक्षण शालिनी'));
    });
  }
}
