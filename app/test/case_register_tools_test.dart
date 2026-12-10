import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/case_register_tools.dart';

void main() {
  test('unknown date and year are not fabricated', () {
    final c = CaseModel.fromMap({'id': 1, 'year': 'invalid', 'disposal_status': 'लंबित',
        'next_date': '', 'parties': 'राज्य बनाम अज्ञात'});
    expect(c.year, 0);
    expect(CaseRegisterTools.missingFields(c), containsAll(['वर्ष', 'अग्रिम तिथि', 'पक्षकार']));
    expect(CaseRegisterTools.validDate('2026-02-30'), isFalse);
    expect(CaseRegisterTools.validDate('2026-12-10'), isTrue);
    expect(CaseRegisterTools.validYear(0), isFalse);
  });
  test('bulk metadata is explicitly allowlisted', () {
    final c = CaseModel.fromMap({'id': 1, 'file_category': 'General', 'suchna_tag': ''});
    expect(CaseRegisterTools.fieldValue(c, 'file_category'), 'General');
    expect(CaseRegisterTools.fieldValue(c, 'suchna_tag'), '');
    expect(() => CaseRegisterTools.fieldValue(c, 'court_name'), throwsArgumentError);
  });
}
