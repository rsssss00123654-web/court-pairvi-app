import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_learning.dart';

void main() {
  test('adding and deleting labels does not lose confirmed court aliases', () {
    const c = DakCategory.witnessSummons;
    final first = DakLearning.empty.addCourt(c,'सीजेएम 18','CJM-18');
    final second = first.add(c,'अपराध क्रमांक','crime_no');
    expect(second.courtValue(c,'सीजेएम 18'),'CJM-18');
    expect(second.remove(c,'अपराध क्रमांक').courtValue(c,'सीजेएम 18'),'CJM-18');
    expect(second.removeCourt(c,'सीजेएम 18').forCategory(c)['अपराध क्रमांक'],'crime_no');
  });
}
