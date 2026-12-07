import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/utils/ocr_helper.dart';

void main() {
  group('CaseModel persistence', () {
    test('new case map includes summon_status for fresh database schema', () {
      const item = CaseModel(
        mukadmaNo: '12/2026',
        crimeNo: '34/2026',
        year: 2026,
        sections: 'BNS',
        parties: 'राज्य बनाम परीक्षण',
        courtName: 'ASJ',
        caseStage: 'साक्ष्य',
        nextDate: '2026-12-10',
        fileCategory: 'General',
      );

      expect(item.toMap()['summon_status'], 'Not Issued');
      expect(CaseModel.fromMap(item.toMap()).summonStatus, 'Not Issued');
    });
  });

  group('OCR text parsing', () {
    test('extracts case number, crime number and year', () {
      final result = OcrHelper.parseText(
        'Case No: 12/2026\nCrime No: 34/2026\nSections: 103 BNS',
      );

      expect(result.mukadmaNo, '12/2026');
      expect(result.crimeNo, '34/2026');
      expect(result.year, 2026);
      expect(result.sections, contains('103 BNS'));
    });
  });
}
