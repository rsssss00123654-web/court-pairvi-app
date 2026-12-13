import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/utils/printed_ocr_parser.dart';

void main() {
  test('local PDF preserves source pages including scanned unreadable pages', () {
    final draft = PrintedOcrParser.parsePages([
      'साक्षी सम्मन\nअपराध संख्या: 125/2026\nन्यायालय: CJM-18',
      '',
    ]).withSourcePageNumbers([1, 3]);
    final items = DakIntakeService.fromLocalPdf(draft,
      name: 'sample.pdf', originalPages: [5, 7, 9]);
    expect(items.length, 2);
    expect(items.first.category, DakCategory.witnessSummons);
    expect(items.first.fields['crime_no'], '125/2026');
    expect(items.first.sourcePages.single.page, 5);
    expect(items.last.sourcePages.single.page, 9);
    expect(items.last.fields, isEmpty);
    expect(items.last.requiresSource, isTrue);
  });
}
