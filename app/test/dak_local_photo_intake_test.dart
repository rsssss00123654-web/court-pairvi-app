import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';
void main() {
  test('offline photo draft preserves source without inventing OCR data', () {
    final candidate = DakIntakeService.fromLocalPhoto('पत्र.jpg');
    expect(candidate.category, DakCategory.other);
    expect(candidate.fields, isEmpty);
    expect(candidate.requiresSource, isTrue);
    expect(candidate.sourcePages.single.page, 1);
    expect(candidate.sourcePages.single.documentName, 'पत्र.jpg');
  });
}
