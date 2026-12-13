import 'package:flutter_test/flutter_test.dart';
import '../lib/utils/dak_court_match.dart';
void main() {
  test('existing court spelling equivalence does not change selected source value', () {
    expect(DakCourtMatch.key('सीजेएम 18'), DakCourtMatch.key('CJM-18'));
    expect(DakCourtMatch.suggestions('सीजेएम 18', ['ACJM', 'CJM-18', 'CJM-19']).first, 'CJM-18');
    expect(DakCourtMatch.key('CJM-18'), isNot(DakCourtMatch.key('CJM-19')));
  });
}
