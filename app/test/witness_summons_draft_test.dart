import 'package:flutter_test/flutter_test.dart';
import '../lib/models/case_model.dart';
import '../lib/models/person_details.dart';
import '../lib/services/witness_summons_draft.dart';

void main() {
  const item = CaseModel(id: 3, mukadmaNo: '12/2024', crimeNo: '11',
    year: 2024, sections: '506 IPC', parties: 'सरकार बनाम राम',
    courtName: 'CJM-18', caseStage: '', nextDate: '2026-12-25',
    fileCategory: '');
  test('uses selected witness only and never claims issuance', () {
    const witness = WitnessItem(caseId: 3, name: 'हरीश', role: '',
      details: PersonDetails(residence: 'शाहपुर', relativeName: 'रामलाल'));
    final text = WitnessSummonsDraft.build(item, witness);
    expect(text, contains('हरीश'));
    expect(text, contains('शाहपुर'));
    expect(text, contains('11/2024'));
    expect(text, isNot(contains('हस्ताक्षर')));
    expect(WitnessSummonsDraft.missing(item, witness), isEmpty);
    expect(WitnessSummonsDraft.build(item,
      const WitnessItem(caseId: 3, name: 'मोहन', role: '')),
      isNot(contains('हरीश')));
  });
  test('invalid hearing date stays missing in a summons draft', () {
    const witness = WitnessItem(caseId: 3, name: 'हरीश', role: '');
    final invalid = item.copyWith(nextDate: '2026-02-30');
    expect(WitnessSummonsDraft.missing(invalid, witness), contains('तारीख पेशी'));
    expect(WitnessSummonsDraft.build(invalid, witness), isNot(contains('2026-02-30')));
  });
  test('rejects unrelated witness', () {
    expect(() => WitnessSummonsDraft.build(item,
      const WitnessItem(caseId: 4, name: 'हरीश', role: '')), throwsArgumentError);
  });
}
