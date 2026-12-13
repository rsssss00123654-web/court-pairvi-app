import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_learning.dart';
import '../lib/utils/dak_ocr_parser.dart';

void main() {
  test('confirmed labels are bounded to their document category', () {
    final learning = DakLearning.empty.add(
      DakCategory.witnessSummons, 'अपराध क्रमांक', 'crime_no');
    final text = 'साक्षी सम्मन\nअपराध क्रमांक: 125/2026';
    final parsed = DakOcrParser.parse(text, learning: learning);
    expect(parsed.fields['crime_no'], '125/2026');
    expect(parsed.evidence['crime_no'], 'अपराध क्रमांक: 125/2026');
    expect(learning.forCategory(DakCategory.surrenderNotice), isEmpty);
    expect(DakLearning.decode(learning.encode()).forCategory(DakCategory.witnessSummons),
      {'अपराध क्रमांक':'crime_no'});
    expect(learning.remove(DakCategory.witnessSummons, 'अपराध क्रमांक').rules, isEmpty);
  });
  test('rejects actual numbers, person names and conflicting rules', () {
    expect(() => DakLearning.empty.add(DakCategory.witnessSummons, 'राम सिंह', 'crime_no'),
      throwsFormatException);
    expect(() => DakLearning.empty.add(DakCategory.witnessSummons, 'अपराध 123', 'crime_no'),
      throwsFormatException);
    final learning = DakLearning.empty.add(DakCategory.witnessSummons, 'अपराध क्रमांक', 'crime_no');
    expect(() => learning.add(DakCategory.witnessSummons, 'अपराध क्रमांक', 'case_no'),
      throwsFormatException);
  });
}
