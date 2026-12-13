import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_learning.dart';
import '../lib/utils/dak_ocr_parser.dart';

void main() {
  test('confirmed court spelling persists by category without changing number', () {
    const category = DakCategory.witnessSummons;
    final learning = DakLearning.empty.addCourt(category,'सीजेएम 18','CJM-18');
    expect(learning.courtValue(category,'सीजेएम 18'),'CJM-18');
    expect(learning.courtValue(DakCategory.surrenderNotice,'सीजेएम 18'),'सीजेएम 18');
    final restored = DakLearning.decode(learning.encode());
    expect(restored.courtValue(category,'सीजेएम 18'),'CJM-18');
    final result = DakOcrParser.parse('साक्षी सम्मन\nन्यायालय: सीजेएम 18',
      learning:restored);
    expect(result.fields['court_name'],'CJM-18');
    expect(result.evidence['court_name'],contains('सीजेएम 18'));
    expect(restored.removeCourt(category,'सीजेएम 18').courtsFor(category),isEmpty);
    expect(() => learning.addCourt(category,'CJM-18','CJM-19'),throwsFormatException);
    expect(() => learning.addCourt(category,'राम सिंह','CJM-18'),throwsFormatException);
  });
}
