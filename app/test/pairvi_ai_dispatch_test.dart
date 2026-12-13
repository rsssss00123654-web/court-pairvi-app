import 'package:flutter_test/flutter_test.dart';
import '../lib/services/pairvi_ai.dart';
import '../lib/services/pairvi_ai_dispatch.dart';

void main() {
  bool dispatch({bool navigation=false, bool blank=false, bool local=true,
      bool documents=false, bool explicit=false, bool history=false,
      bool reasoning=false}) => PairviAiDispatch.useCloud(
    navigation:navigation, blankDraft:blank, hasDocuments:documents,
    hasLocalPlan:local, hasHistory:history, needsReasoning:reasoning,
    explicitAi:explicit,
  );
  test('explicit provider review does not silently use local parsing', () {
    expect(dispatch(), isFalse);
    expect(dispatch(explicit:true), isTrue);
    expect(dispatch(local:false), isTrue);
    expect(dispatch(documents:true), isTrue);
    expect(dispatch(history:true), isTrue);
    expect(dispatch(reasoning:true), isTrue);
  });
  test('navigation and blank forms stay offline even in explicit AI mode', () {
    expect(dispatch(navigation:true, explicit:true), isFalse);
    expect(dispatch(blank:true, explicit:true), isFalse);
  });
  test('only chosen OCR text enters a bounded composer without truncation', () {
    const source = 'साक्षी सम्मन\nअपराध संख्या: 125/2026';
    expect(PairviAiDispatch.ocrReviewInstruction(source), endsWith(source));
    expect(PairviAiDispatch.ocrReviewInstruction('  '), isNull);
    expect(PairviAiDispatch.ocrReviewInstruction(
      List.filled(PairviAiClient.maxInstructionChars, 'अ').join()), isNull);
  });
}
