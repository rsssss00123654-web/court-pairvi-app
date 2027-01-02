import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/case_extraction_identity.dart';

void main() {
  bool matches(Map<String, String> a, Map<String, String> b) =>
      CaseExtractionIdentity.matches((key) => a[key] ?? '', (key) => b[key] ?? '');
  const complete = {'case_no':'12/2025','court':'Court A','crime_no':'20',
      'year':'2025','thana':'Station A'};
  test('CP-016 common FIR with missing court docket stays separate', () {
    expect(matches(complete, {'crime_no':'20','year':'2025','thana':'Station A'}), isFalse);
    expect(matches({'case_no':'12/2025','court':'Court A'},
        {'case_no':'12/2025','court':'Court A'}), isFalse);
  });
  test('CP-016 full composite matches, differing courts or case numbers do not', () {
    expect(matches(complete, complete), isTrue);
    expect(matches(complete, {...complete, 'case_no':'13/2025'}), isFalse);
    expect(matches(complete, {...complete, 'court':'Court B'}), isFalse);
  });
  test('equivalent FIR and docket formatting does not block matching', () {
    expect(matches(complete, {...complete,'crime_no':'0020/2025','case_no':'0012/2025'}), isTrue);
    expect(matches(complete, {...complete,'crime_no':'0020/2024'}), isFalse);
  });
  test('CP-016 valid shared CNR permits partial data but conflicts block fusion', () {
    const cnr = 'UPAB010000012025';
    expect(matches({'cnr':cnr}, {'cnr':cnr,'sections':'420'}), isTrue);
    expect(matches({'cnr':'invalid'}, {'cnr':'invalid'}), isFalse);
    expect(matches({...complete,'cnr':cnr}, {...complete,'cnr':'UPAB010000022025'}), isFalse);
    expect(matches({...complete,'cnr':cnr}, {'cnr':cnr,'court':'Court B'}), isFalse);
  });
}
