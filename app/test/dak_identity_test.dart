import 'package:flutter_test/flutter_test.dart';

import '../lib/models/case_model.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_identity.dart';

DakRecord letter({
  String witness = 'राम सिंह',
  String station = 'जैदपुर',
  String crime = '125/2026',
  String date = '2026-12-25',
}) => DakRecord(
  category: DakCategory.witnessSummons,
  receivedDate: '2026-12-13',
  fields: {
    'crime_no': crime,
    'court_name': 'सीजेएम 18',
    'recipient_name': witness,
    'next_date': date,
  },
  sourceText:
      'साक्षी सम्मन\nथाना: $station\nअपराध संख्या: $crime\nसाक्षी: $witness',
);
CaseModel item({
  String station = 'जैदपुर',
  int year = 2026,
  String court = 'CJM-18',
}) => CaseModel(
  id: 1,
  thana: station,
  mukadmaNo: '12/2026',
  crimeNo: '125',
  year: year,
  sections: '',
  parties: '',
  courtName: court,
  caseStage: '',
  nextDate: '',
  fileCategory: '',
);

void main() {
  test('identity normalization uses shared FIR rules and rejects contradictory years', () {
    expect(DakIdentity.number('०१२५／२०२६'), '125/2026');
    expect(DakIdentity.number('125/202'), isEmpty);
    expect(DakIdentity.number('125/1800'), isEmpty);
    final contradictory = item(year: 2025).copyWith(crimeNo:'125/2026');
    expect(DakIdentity.caseScore(letter(), contradictory), 0);
    expect(DakIdentity.linkedFill(letter().copyWith(caseId: 1), contradictory), isEmpty);
  });
  test('unique matching never chooses between two plausible cases', () {
    final a = item();
    expect(DakIdentity.uniqueCase(letter(), [a]), a);
    expect(DakIdentity.uniqueCase(letter(), [a, item()]), isNull);
  });

  test('bulk fill preserves dates and never assigns a person role or 173(4) fields', () {
    final dak = letter().copyWith(caseId: 1);
    final fill = DakIdentity.linkedFill(dak, item());
    expect(fill['case_no'], '12/2026');
    expect(fill.containsKey('crime_no'), isFalse);
    expect(fill.containsKey('next_date'), isFalse);
    expect(fill.containsKey('recipient_name'), isFalse);
    expect(DakIdentity.linkedFill(dak, item(station: 'कोतवाली')), isEmpty);
    expect(
      DakIdentity.linkedFill(
        const DakRecord(
          receivedDate: '2026-12-13',
          category: DakCategory.application1734,
          caseId: 1,
        ),
        item(),
      ),
      isEmpty,
    );
  });

  test(
    'prior witness address is only offered for same case and named person',
    () {
      final current = letter().copyWith(caseId: 1);
      final prior = current.copyWith(
        fields: {...current.fields, 'address': 'ग्राम अ'},
      );
      final other = letter(witness: 'मोहन').copyWith(
        caseId: 1,
        fields: {
          ...letter(witness: 'मोहन').fields,
          'address': 'ग्राम ब',
        },
      );
      final wrongCase = prior.copyWith(caseId: 2);
      expect(
        DakIdentity.priorRoleValues(current, 'address', [
          prior,
          other,
          wrongCase,
        ]),
        ['ग्राम अ'],
      );
      expect(
        DakIdentity.priorRoleValues(letter(), 'address', [prior]),
        isEmpty,
      );
    },
  );

  test('candidate case must have reliable corroboration and no conflict', () {
    expect(DakIdentity.caseScore(letter(), item()), greaterThan(0));
    expect(DakIdentity.caseScore(letter(), item(station: 'कोतवाली')), 0);
    expect(DakIdentity.caseScore(letter(), item(year: 2025)), 0);
    expect(DakIdentity.caseScore(letter(), item(court: 'CJM-19')), 0);
    expect(DakIdentity.caseScore(letter(crime: '125'), item()), 0);
  });
  test(
    'same crime does not merge different witnesses, police stations or dates',
    () {
      final a = letter();
      expect(
        DakIdentity.possibleDuplicate(a, letter(witness: 'रामसिंह')),
        isTrue,
      );
      expect(
        DakIdentity.possibleDuplicate(a, letter(witness: 'मोहन')),
        isFalse,
      );
      expect(
        DakIdentity.possibleDuplicate(a, letter(station: 'कोतवाली')),
        isFalse,
      );
      expect(
        DakIdentity.possibleDuplicate(a, letter(date: '2026-12-26')),
        isFalse,
      );
    },
  );
  test(
    'legacy split and combined data match without merging different relatives',
    () {
      final base = letter();
      final legacy = base.copyWith(
        fields: {
          ...base.fields,
          'father_name': 'रामलाल',
          'address': 'ग्राम शाहपुर',
        },
      );
      final combined = base.copyWith(
        fields: {
          ...base.fields,
          'recipient_name': 'राम सिंह पुत्र रामलाल निवासी ग्राम शाहपुर',
        },
      );
      final distinct = base.copyWith(
        fields: {
          ...base.fields,
          'recipient_name': 'राम सिंह पुत्र मोहनलाल निवासी ग्राम शाहपुर',
        },
      );
      expect(DakIdentity.possibleDuplicate(legacy, combined), isTrue);
      expect(DakIdentity.possibleDuplicate(legacy, distinct), isFalse);
      expect(DakIdentity.possibleDuplicate(combined, distinct), isFalse);
    },
  );

  test(
    'a single named witness does not match a list containing more people',
    () {
      final base = letter();
      final multiple = base.copyWith(
        fields: {
          ...base.fields,
          'recipient_name': 'राम सिंह पुत्र रामलाल\nमोहन कुमार',
        },
      );
      expect(DakIdentity.possibleDuplicate(base, multiple), isFalse);
    },
  );

  test('name only is insufficient', () {
    const a = DakRecord(
      receivedDate: '2026-12-13',
      category: DakCategory.witnessSummons,
      fields: {'recipient_name': 'राम'},
    );
    expect(DakIdentity.possibleDuplicate(a, a), isFalse);
  });
}
