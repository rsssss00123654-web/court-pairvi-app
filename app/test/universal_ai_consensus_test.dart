import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/universal_ai_consensus.dart';
import 'package:flutter_test/flutter_test.dart';

PairviAiValue v(String key, String value, {int page = 0}) =>
    PairviAiValue(key, value, value, page);

PairviAiPlan plan(List<PairviAiCase> cases) => PairviAiPlan(
  PairviAiAction.caseDraft, cases: cases);

void main() {
  test('matching CNR permits supported missing fields, but conflicts and people are omitted', () {
    final left = PairviAiCase([
      v('cnr', 'UPXX010012342026'), v('case_no', '123/2026'), v('sections', '302'),
    ], [PairviAiPerson('witness', v('name', 'Ram'), const [])]);
    final right = PairviAiCase([
      v('cnr', 'UPXX010012342026'), v('case_no', '123/2026'),
      v('sections', '307'), v('thana', 'Kotwali'),
    ], [PairviAiPerson('accused', v('name', 'Ram'), const [])]);
    final result = UniversalAiPairviConsensus.combine([plan([left]), plan([right])],
      form: PairviAiForm.caseDraft)!;
    expect(result.cases, hasLength(1));
    expect(result.cases.single.value('thana'), 'Kotwali');
    expect(result.cases.single.value('sections'), isEmpty);
    expect(result.cases.single.people, isEmpty);
    expect(result.recognitionWarnings, hasLength(2));
  });

  test('different or ambiguous case identities never merge', () {
    final a = PairviAiCase([v('cnr', 'UPXX010012342026'), v('crime_no', '123/2026')], const []);
    final b = PairviAiCase([v('cnr', 'UPXX010012352026'), v('crime_no', '123/2026')], const []);
    final distinct = UniversalAiPairviConsensus.combine([plan([a]), plan([b])],
      form: PairviAiForm.caseDraft)!;
    expect(distinct.cases, hasLength(2));
    final ambiguous = UniversalAiPairviConsensus.combine([plan([a, a]), plan([a])],
      form: PairviAiForm.caseDraft)!;
    expect(ambiguous.cases, hasLength(3));
  });

  test('correspondence from different source pages stays separate', () {
    final a = PairviAiCase([v('case_no', '123/2026', page: 1)], const []);
    final b = PairviAiCase([v('case_no', '123/2026', page: 2)], const []);
    final result = UniversalAiPairviConsensus.combine([plan([a]), plan([b])],
      form: PairviAiForm.dak)!;
    expect(result.cases, hasLength(2));
  });
}
