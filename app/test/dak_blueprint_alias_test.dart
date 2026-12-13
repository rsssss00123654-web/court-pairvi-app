import 'package:flutter_test/flutter_test.dart';
import '../lib/utils/dak_ocr_parser.dart';

void main() {
  test('reads common printed crime number abbreviations', () {
    for (final label in ['मु०अ०सं०', 'मु.अ.सं.', 'मुकदमा अपराध संख्या', 'Crime No.']) {
      final values = DakOcrParser.labelledValues('$label: 125/2026');
      expect(values.single.key, 'crime_no');
      expect(values.single.value, '125/2026');
    }
  });
}
