import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/utils/dak_auto_learning.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'support/dak_learning_store.dart';

void main() {
  DakRecord record(String source, Map<String,String> fields,
      {DakCategory category = DakCategory.witnessSummons}) => DakRecord(
        category: category, receivedDate: '2026-12-21',
        sourceText: source, fields: fields);

  test('saved reviewed correction automatically persists a generic column rule without personal facts', () async {
    final store = TestDakLearningStore();
    await DakAutoLearning.afterSave(record(
      'साक्षी सम्मन\nअपराध क्रमांक: 125/2026\nसाक्षी का नाम: नमूना व्यक्ति',
      {'crime_no':'125/2026','recipient_name':'नमूना व्यक्ति'}), store: store);
    final learned = await DakLearning.load(store: store);
    expect(learned.forCategory(DakCategory.witnessSummons)['अपराध क्रमांक'], 'crime_no');
    expect(learned.encode(), isNot(contains('125/2026')));
    expect(learned.encode(), isNot(contains('नमूना व्यक्ति')));
    final later = DakOcrParser.parse('साक्षी सम्मन\nअपराध क्रमांक: 126/2026', learning: learned);
    expect(later.fields['crime_no'], '126/2026');
  });

  test('only a confirmed generic heading with matching facts is learned', () async {
    final store = TestDakLearningStore();
    const title = 'विशेष अनुपालन प्रेषण पत्र';
    await DakAutoLearning.afterSave(record('$title\nअभियुक्त: नमूना',
      {'accused_name':'नमूना'}, category: DakCategory.surrenderNotice), store: store);
    final learned = await DakLearning.load(store: store);
    expect(learned.categoryForHeading(title), DakCategory.surrenderNotice);
    expect(DakOcrParser.parse('$title\nअभियुक्त: उदाहरण', learning: learned).category,
      DakCategory.surrenderNotice);
    expect(learned.encode(), isNot(contains('नमूना')));
    final noProof = DakAutoLearning.infer(DakLearning.empty,
      record('$title\nअभियुक्त: पहला', {'accused_name':'दूसरा'},
          category: DakCategory.surrenderNotice));
    expect(noProof.headingRules, isEmpty);
  });

  test('ambiguous, unrelated or private labels cannot produce automatic rules', () {
    final private = DakAutoLearning.infer(DakLearning.empty,
      record('साक्षी सम्मन\nराम अपराध क्रमांक: 125/2026', {'crime_no':'125/2026'}));
    expect(private.rules, isEmpty);
    final mismatch = DakAutoLearning.infer(DakLearning.empty,
      record('साक्षी सम्मन\nअपराध क्रमांक: 125/2026', {'case_no':'125/2026'}));
    expect(mismatch.rules, isEmpty);
    final repeated = DakAutoLearning.infer(DakLearning.empty,
      record('साक्षी सम्मन\nअपराध क्रमांक: 125/2026\nअपराध क्रमांक: 126/2026',
        {'crime_no':'125/2026'}));
    expect(repeated.rules, isEmpty);
    final mixed = DakAutoLearning.infer(DakLearning.empty,
      record('साक्षी सम्मन\nअपराध क्रमांक: 125/2026\nजमानतदार सत्यापन',
        {'crime_no':'125/2026'}));
    expect(mixed.rules, isEmpty);
  });

  test('confirmed equivalent court selection is automatically applied, never a different number', () async {
    final store = TestDakLearningStore();
    const c = DakCategory.witnessSummons;
    await DakAutoLearning.confirmedCourt(c,'सीजेएम 18','CJM-18',store: store);
    await DakAutoLearning.confirmedCourt(c,'सीजेएम 18','CJM-19',store: store);
    final learning = await DakLearning.load(store: store);
    expect(learning.courtValue(c,'सीजेएम 18'),'CJM-18');
  });
}
