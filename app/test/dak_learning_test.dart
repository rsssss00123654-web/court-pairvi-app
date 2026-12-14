import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'support/dak_learning_store.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';

class _UnavailableLearningStore implements SecureValueStore {
  @override
  Future<String?> read(String key) => Completer<String?>().future;
  @override
  Future<void> write(String key, String value) async {
    throw StateError('unavailable');
  }
}

void main() {
  test('generic role labels may be remembered but actual names may not', () {
    final learning = DakLearning.empty.add(
      DakCategory.application1734, 'प्रतिवादीगण के नाम', 'opponent_name');
    expect(DakLearning.decode(learning.encode()).forCategory(DakCategory.application1734),
      {'प्रतिवादीगण के नाम': 'opponent_name'});
    expect(() => learning.add(DakCategory.application1734,
      'प्रतिवादीगण के नाम', 'applicant_name'), throwsFormatException);
    expect(() => learning.add(DakCategory.application1734,
      'परीक्षण व्यक्ति का नाम', 'opponent_name'), throwsFormatException);
    expect(() => learning.add(DakCategory.application1734,
      'अपराध क्रमांक', 'crime_no'), throwsFormatException);
  });


  test('saved confirmed rules are loaded via the injected storage boundary', () async {
    final store = TestDakLearningStore();
    final original = DakLearning.empty.add(
      DakCategory.witnessSummons, 'अपराध क्रमांक', 'crime_no');
    await original.save(store: store);
    final loaded = await DakLearning.load(store: store);
    expect(loaded.rules, original.rules);
  });
  testWidgets('unavailable optional learning storage cannot block offline parsing', (tester) async {
    final future = DakLearning.load(store: _UnavailableLearningStore());
    await tester.pump(const Duration(seconds: 3));
    expect((await future).rules, isEmpty);
  });
  testWidgets('learning writes must not use empty rules when storage is unavailable', (tester) async {
    final future = expectLater(DakLearning.load(store: _UnavailableLearningStore(),
      requireAvailable: true), throwsA(isA<TimeoutException>()));
    await tester.pump(const Duration(seconds: 3));
    await future;
  });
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
