import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/portable_preferences.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'support/dak_learning_store.dart';

class _DelayedLearningStore extends TestDakLearningStore {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> write(String key, String value) async {
    if (key == CaseParserLearning.storageKey && !started.isCompleted) {
      started.complete();
      await release.future;
    }
    await super.write(key, value);
  }
}

void main() {
  test('portable restore cannot overwrite an in-flight learning write', () async {
    final store = _DelayedLearningStore();
    final learned = CaseParserLearning.rememberBatch([
      (sources:['case numbe: 18/2026'],saved:{'case_no':'18/2026'}),
    ],store:store);
    await store.started.future;
    final restore = PortablePreferences.restore(
        {CaseParserLearning.storageKey: '{}'}, store: store);
    await Future<void>.delayed(Duration.zero);
    store.release.complete();
    await Future.wait([learned, restore]);
    expect(jsonDecode((await store.read(CaseParserLearning.storageKey))!),
        {'case numbe':'case_no'});
  });
  test('separate pages preserve origin and remove cross-page facts', () {
    final draft = OcrDraft(const [
      OcrCandidate('case_no','1/2026','one',1,page:1),
      OcrCandidate('case_no','2/2026','two',1,page:2),
      OcrCandidate('witness','name','cross page',2,page:1,continuedPage:2,continuedLine:1),
    ], '--- पृष्ठ 1 ---\none\n--- पृष्ठ 2 ---\ntwo',pageCount:2,
      sourceDocuments:const ['a','b'],sourcePageNumbers:const [7,9]);
    final picked=draft.selectPages({2});
    expect(picked.sourcePageNumbers,[9]);
    expect(picked.sourceDocuments,['b']);
    expect(picked.candidates.single.page,1);
    expect(picked.originalPageNumber(picked.candidates.single.page),9);
    expect(draft.originalPageNumber(1),7);
    expect(() => picked.originalPageNumber(2), throwsRangeError);
    expect(picked.rawText,contains('two'));
    expect(picked.rawText,isNot(contains('one')));
    expect(draft.selectPages({1}).candidates.length,1);
  });
  test('backup preferences reject secrets and preserve preexisting choice', () async {
    final store=TestDakLearningStore();
    await store.write('ui_theme_mode_v1','dark');
    expect(PortablePreferences.validMap({'api_key':'secret'}),false);
    expect(PortablePreferences.validMap({'ui_text_size_v1':'giant'}),false);
    await PortablePreferences.restore({'ui_theme_mode_v1':'light','ui_text_size_v1':'large'},store:store);
    expect(await store.read('ui_theme_mode_v1'),'dark');
    expect(await store.read('ui_text_size_v1'),'large');
    expect(await PortablePreferences.capture(store:store),{'ui_theme_mode_v1':'dark','ui_text_size_v1':'large'});
  });
  test('batch learning only stores verified generic labels, not source values', () async {
    final store=TestDakLearningStore();
    await CaseParserLearning.rememberBatch([
      (sources:['case numbe: 18/2026'],saved:{'case_no':'18/2026'}),
      (sources:['अपराध सँख्या: 111/2026'],saved:{'crime_no':'222','year':'2026'}),
    ],store:store);
    final raw=await store.read(CaseParserLearning.storageKey);
    expect(raw,isNotNull);
    expect(jsonDecode(raw!),{'case numbe':'case_no'});
    expect(raw,isNot(contains('18/2026')));
  });
}
