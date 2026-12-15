import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/utils/gd_text_builder.dart';

void main() {
  test('mobile release retains explicit details and applicant without an invented hearing', () {
    final candidate = DakIntakeService.fromText(
      'मोबाइल रिलीज़ प्रार्थना पत्र, आवेदक परीक्षण, न्यायालय CJM-18, '
      'अपराध संख्या 12/2026, मोबाइल विवरण नमूना फोन, IMEI 123456789012345',
    ).single;
    expect(candidate.category, DakCategory.other);
    expect(candidate.fields['subject'], DakRecord.mobileApplicationType);
    expect(candidate.fields['applicant_name'], 'परीक्षण');
    expect(candidate.fields['crime_no'], '12/2026');
    expect(candidate.fields['document_details'], contains('नमूना फोन'));
    expect(candidate.fields['document_details'], contains('123456789012345'));
    expect(candidate.fields['next_date'], isNull);
    final record = DakRecord(receivedDate: '2026-12-14',
      category: candidate.category, fields: candidate.fields);
    expect(DakRecord.fromMap(record.toMap()).fields, record.fields);
    expect(GdTextBuilder.fromFields(record), contains('नमूना फोन'));
  });

  test('decision date and result remain document details, not a hearing', () {
    final candidate = DakIntakeService.fromText(
      'पर्चा फैसला, न्यायालय CJM-18, वादी बनाम सरकार बनाम परीक्षण, '
      'फैसला तिथि 12/12/2026, परिणाम निस्तारित',
    ).single;
    expect(candidate.fields['subject'], DakRecord.decisionType);
    expect(candidate.fields['document_details'], contains('12/12/2026'));
    expect(candidate.fields['document_details'], contains('निस्तारित'));
    expect(candidate.fields['next_date'], isNull);
  });

  test('ordinary Other never receives Musanna-only fields automatically', () {
    final candidate = DakIntakeService.fromText(
      'अपरिचित पत्र, आवेदक परीक्षण, अपराध संख्या 12/2026',
    ).single;
    expect(candidate.fields.containsKey('applicant_name'), isFalse);
    expect(candidate.fields.containsKey('crime_no'), isFalse);
  });

  test('173(4) never exposes crime, case or section keys', () {
    final candidate = DakIntakeService.fromText(
      '173(4) BNSS प्रार्थना पत्र, प्रार्थी परीक्षण, अपराध संख्या 1/2026, धारा 323 IPC',
    ).single;
    for (final key in DakRecord.retired1734Fields) {
      expect(candidate.fields.containsKey(key), isFalse);
      expect(candidate.unmappedFields.containsKey(key), isFalse);
    }
  });
}
