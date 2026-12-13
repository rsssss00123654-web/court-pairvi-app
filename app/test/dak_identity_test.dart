
import 'package:flutter_test/flutter_test.dart';
import '../lib/models/case_model.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_identity.dart';

DakRecord letter({String witness = 'राम सिंह', String station = 'जैदपुर',
    String crime = '125/2026', String date = '2026-12-25'}) => DakRecord(
  category: DakCategory.witnessSummons, receivedDate: '2026-12-13',
  fields: {'crime_no':crime,'court_name':'सीजेएम 18','recipient_name':witness,'next_date':date},
  sourceText: 'साक्षी सम्मन\nथाना: $station\nअपराध संख्या: $crime\nसाक्षी: $witness',
);
CaseModel item({String station='जैदपुर', int year=2026, String court='CJM-18'}) =>
  CaseModel(id:1, thana:station, mukadmaNo:'12/2026', crimeNo:'125', year:year,
    sections:'',parties:'',courtName:court,caseStage:'',nextDate:'',fileCategory:'');

void main() {
  test('candidate case must have reliable corroboration and no conflict', () {
    expect(DakIdentity.caseScore(letter(), item()), greaterThan(0));
    expect(DakIdentity.caseScore(letter(), item(station:'कोतवाली')), 0);
    expect(DakIdentity.caseScore(letter(), item(year:2025)), 0);
    expect(DakIdentity.caseScore(letter(), item(court:'CJM-19')), 0);
    expect(DakIdentity.caseScore(letter(crime:'125'), item()), 0);
  });
  test('same crime does not merge different witnesses, police stations or dates', () {
    final a = letter();
    expect(DakIdentity.possibleDuplicate(a, letter(witness:'रामसिंह')), isTrue);
    expect(DakIdentity.possibleDuplicate(a, letter(witness:'मोहन')), isFalse);
    expect(DakIdentity.possibleDuplicate(a, letter(station:'कोतवाली')), isFalse);
    expect(DakIdentity.possibleDuplicate(a, letter(date:'2026-12-26')), isFalse);
  });
  test('name only is insufficient', () {
    const a = DakRecord(receivedDate:'2026-12-13',
      category:DakCategory.witnessSummons, fields:{'recipient_name':'राम'});
    expect(DakIdentity.possibleDuplicate(a, a), isFalse);
  });
}
