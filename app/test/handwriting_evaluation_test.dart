import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/handwriting_evaluation.dart';

void main() {
  test('identical Hindi and English, whitespace normalization', () {
    final m = HandwritingMetrics.compare('राम   Kumar\nसाक्षी', 'राम Kumar साक्षी');
    expect(m.cer, 0);
    expect(m.wer, 0);
  });
  test('empty recognition counts deletions instead of skipping sample', () {
    final m = HandwritingMetrics.compare('राम', '');
    expect(m.cer, 1);
    expect(m.wer, 1);
    expect(m.referenceCharacters, 'राम'.runes.length);
  });
  test('insertions may exceed 100 percent and no synthetic confidence', () {
    final m = HandwritingMetrics.compare('A', 'A B C');
    expect(m.cer, 4);
    expect(m.wer, 2);
  });
  test('distinct Unicode spelling preserved', () {
    expect(HandwritingMetrics.compare('राम', 'रम').characterErrors, 1);
    expect(HandwritingMetrics.compare('१२', '12').characterErrors, 2);
  });
  test('invalid and oversized reference rejected', () {
    expect(() => HandwritingMetrics.compare('  ', 'abc'), throwsArgumentError);
    expect(() => HandwritingMetrics.compare('a', List.filled(4001, 'b').join()), throwsArgumentError);
  });
}
