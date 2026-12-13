import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/screens/dak_source_selection.dart';
import '../lib/utils/dak_ocr_parser.dart';

void main() {
  test('manual OCR value uses existing date and number validation', () {
    expect(DakOcrParser.normalizeField('crime_no', '१२५/२०२६'), '125/2026');
    expect(DakOcrParser.normalizeField('crime_no', 'invalid'), isNull);
    expect(DakOcrParser.normalizeField('next_date', '25/12/2026'), '2026-12-25');
  });
  testWidgets('source review keeps input inside a selected existing field', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DakSourceSelection(
      category: DakCategory.witnessSummons, text: 'साक्षी राम सिंह',
      onAssign: (key, value) async => true,
    ))));
    expect(find.text('मूल फोटो / पाठ से कॉलम भरें'), findsOneWidget);
    await tester.tap(find.text('मूल फोटो / पाठ से कॉलम भरें'));
    await tester.pumpAndSettle();
    expect(find.text('साक्षी राम सिंह'), findsOneWidget);
  });
}
