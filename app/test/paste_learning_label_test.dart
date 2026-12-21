import 'package:court_pairvi_register/utils/flexible_paste_text.dart';
import 'package:court_pairvi_register/utils/paste_learning_label.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('allows reusable labels, not values or identifiers', () {
    for (final label in ['Police diary ref.', 'मु०अ०सं०', 'पहली सुनवाई']) {
      expect(PasteLearningLabel.canLearn(label, value: '27/2099'), isTrue);
    }
    for (final label in [
      '',
      'a',
      '123456',
      '१२३४५६',
      'Phone 123456',
      'PNO ०',
      'name@example.test',
      'Phase : confidential',
      'नमूना\nशब्द',
      'Option\u200b',
      'one two three four five six seven',
    ]) {
      expect(PasteLearningLabel.canLearn(label, value: '27/2099'), isFalse);
    }
    expect(
      PasteLearningLabel.canLearn('रवि कुमार', value: '  रवि कुमार '),
      isFalse,
    );
    expect(PasteLearningLabel.canLearn('नया शीर्षक', value: '—'), isFalse);
  });

  test('learned aliases unlock recognized headers in a later TSV', () {
    const source = 'Police diary ref.\tFirst listing\n27/2099\t11/01/2099';
    expect(FlexiblePasteText.scan(source).whereType<PasteTable>(), isEmpty);
    final recognized = FlexiblePasteText.scan(
      source,
      knownLabels: ['policediaryref', 'First listing'],
    ).whereType<PasteTable>().single;
    expect(recognized.rows.single, ['27/2099', '11/01/2099']);
    expect(recognized.rowSources.single, '27/2099\t11/01/2099');
  });

  test('permissive Excel detection is for review only, not comma prose', () {
    const tabs = 'दर्ज संदर्भ\tप्रथम बुलावा\n22/2099\t11/01/2099';
    expect(FlexiblePasteText.scan(tabs).whereType<PasteTable>(), isEmpty);
    expect(
      FlexiblePasteText.scan(
        tabs,
        reviewUnknownTabHeaders: true,
      ).whereType<PasteTable>().length,
      1,
    );
    const prose = 'आदेश आया, रजिस्टर देखें\nपता बाद में, अभी प्रतीक्षा';
    expect(
      FlexiblePasteText.scan(
        prose,
        reviewUnknownTabHeaders: true,
      ).whereType<PasteTable>(),
      isEmpty,
    );
  });
}
