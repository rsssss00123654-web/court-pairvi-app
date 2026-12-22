import 'package:court_pairvi_register/models/person_details.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/utils/legal_alias_parser.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/numbered_witness_fixture.dart';

void main() {
  for (final separator in ['\n\n', '\n']) {
    test('six numbered witnesses, all details and form round-trip ($separator)', () {
      final result = CaseTextEntry.parse(fixture(separator: separator));
      expect(result.canFill, isTrue, reason: result.warnings.join('\n'));
      final people = CaseFormParser.proposal(result.proposal)!.people;
      expect(people.map((p) => p.name.value), names, reason: result.warnings.join('\n'));
      expect(result.proposal.value('thana'), isEmpty);
      expect(result.warnings, isEmpty);
      for (var i = 0; i < people.length; i++) {
        final person = people[i];
        expect(person.kind, 'witness');
        expect(person.value('relative_name'), father(i));
        expect(person.value('phone'), isEmpty);
        expect(person.value('pno'), i >= 2 ? pno(i) : '');
        expect(person.value('role'), contains('साक्षी संख्या: ${i + 1}'));
        expect(person.value('role'), contains(types[i]));
        if (ranks[i].isNotEmpty) expect(person.value('role'), contains(ranks[i]));
        final address = i == 1 ? current(i) : '${current(i)}; स्थायी पता: ${permanent(i)}';
        expect(person.value('residence'), address);
        final details = PersonDetails.fromMap({
          for (final field in person.details) field.key: field.value,
        });
        final editable = details.combined(
          LegalAliasParser.withPno(person.name.value, person.value('pno')));
        final parsed = LegalAliasParser.parse(LegalAliasParser.withoutPno(editable));
        expect(parsed?.name, names[i]);
        expect(parsed?.relativeName, father(i));
        expect(parsed?.residence, address);
        expect(LegalAliasParser.pno(editable), i >= 2 ? pno(i) : null);
      }
    });
  }
  test('declared witness count mismatch is reported, not silently ignored', () {
    final result = CaseTextEntry.parse(fixture(count: 7));
    expect(result.proposal.people, hasLength(6));
    expect(result.warnings.join(' '), contains('6 पहचाने गए'));
  });
  test('numbered table preserves each row and each address', () {
    final result = CaseTextEntry.parse('''
| साक्षी संख्या | नाम | पता | स्थायी पता | PNO नंबर |
| --- | --- | --- | --- | --- |
| 1 | परीक्षण प्रथम | थाना प्रथम | ग्राम प्रथम | 100000001 |
| 2 | परीक्षण द्वितीय | थाना द्वितीय | ग्राम द्वितीय | 100000002 |
''');
    expect(result.proposal.people, hasLength(2), reason: result.warnings.join('\n'));
    expect(result.proposal.people.last.value('residence'), 'थाना द्वितीय; स्थायी पता: ग्राम द्वितीय');
    expect(result.proposal.people.last.value('pno'), '100000002');
  });
}
