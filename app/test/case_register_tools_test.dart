import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/case_register_tools.dart';

void main() {
  test('normalized FIR year must match the separate year', () {
    bool valid(String number, int year) => CaseRegisterTools.validPartialIdentity(
        thana: 'थाना', crimeNo: number, year: year, cnr: '');
    expect(valid('१२／२०२५', 2025), isTrue);
    expect(valid('१२／२०२५', 2026), isFalse);
    expect(valid('12/2025', 2026), isFalse);
    expect(valid('12', 2026), isTrue);
  });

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

  test('bulk deletion accepts only unchanged active snapshots', () {
    final item = CaseModel.fromMap({'id':1,'crime_no':'52','year':2025,
      'mukadma_no':'7/2026','parties':'Synthetic','next_date':'2027-02-01'});
    expect(CaseRegisterTools.canBulkDelete(item),isTrue);
    expect(CaseRegisterTools.matchesBulkDeleteSnapshot(item,CaseModel.fromMap(item.toMap())),isTrue);
    expect(CaseRegisterTools.matchesBulkDeleteSnapshot(item,item.copyWith(nextDate:'2027-02-02')),isFalse);
    expect(CaseRegisterTools.matchesBulkDeleteSnapshot(item,item.copyWith(id:2)),isFalse);
    final archived = CaseModel.fromMap({...item.toMap(),'archived_at_utc':'2026-12-01'});
    final deleted = CaseModel.fromMap({...item.toMap(),'deleted_at_utc':'2026-12-01'});
    expect(CaseRegisterTools.canBulkDelete(archived),isFalse);
    expect(CaseRegisterTools.canBulkDelete(deleted),isFalse);
    expect(CaseRegisterTools.canBulkDelete(CaseModel.fromMap({'id':0})),isFalse);
    expect(CaseRegisterTools.matchesBulkDeleteSnapshot(item,archived),isFalse);
    expect(CaseRegisterTools.matchesBulkDeleteSnapshot(item,deleted),isFalse);
  });

}
