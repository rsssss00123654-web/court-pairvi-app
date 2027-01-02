import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:court_pairvi_register/screens/register_screen.dart';

void main() {
  group('Attachment storage metadata', () {
    test('round-trips vault identity without changing display filename', () {
      const item = AttachmentItem(
        caseId: 7,
        fileName: 'court-order.pdf',
        filePath: '/private/vault/v_0123456789abcdef0123456789abcdef.cpv',
        fileType: 'pdf',
        storageKind: 'vault',
        vaultId: '0123456789abcdef0123456789abcdef',
      );

      final restored = AttachmentItem.fromMap(item.toMap());
      expect(restored.storageKind, 'vault');
      expect(restored.vaultId, item.vaultId);
      expect(restored.fileName, 'court-order.pdf');
      expect(restored.filePath, item.filePath);
    });

    test('treats old attachment rows without storage metadata as legacy', () {
      final legacy = AttachmentItem.fromMap({
        'id': 4,
        'case_id': 9,
        'file_name': 'old-photo.jpg',
        'file_path': '/app/attachments/old-photo.jpg',
        'file_type': 'image',
      });

      expect(legacy.storageKind, 'legacy');
      expect(legacy.vaultId, isNull);
      expect(legacy.toMap()['storage_kind'], 'legacy');
    });
  });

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

    test('editing a case preserves its officer information tag', () {
      const item = CaseModel(
        mukadmaNo: '12/2026', crimeNo: '34/2026', year: 2026,
        sections: 'BNS', parties: 'राज्य बनाम परीक्षण', courtName: 'ASJ',
        caseStage: 'साक्ष्य', nextDate: '2026-12-10',
        fileCategory: 'General', suchnaTag: 'महत्वपूर्ण सूचना',
      );
      final edited = item.copyWith(nextDate: '2026-12-20');
      expect(edited.toMap()['suchna_tag'], 'महत्वपूर्ण सूचना');
      expect(CaseModel.fromMap(edited.toMap()).suchnaTag, 'महत्वपूर्ण सूचना');
    });
  });

  group('Case update safety', () {
    test('changing hearing fields preserves existing remarks', () {
      const item = CaseModel(mukadmaNo: '12/2026', crimeNo: '34/2026', year: 2026,
        sections: 'BNS', parties: 'राज्य बनाम परीक्षण', courtName: 'ASJ',
        caseStage: 'साक्ष्य', nextDate: '2026-12-10', fileCategory: 'General',
        remarks: 'पहले से दर्ज महत्वपूर्ण टिप्पणी');
      final updated = item.copyWith(nextDate: '2026-12-20', caseStage: 'बहस');
      expect(updated.remarks, 'पहले से दर्ज महत्वपूर्ण टिप्पणी');
      expect(updated.nextDate, '2026-12-20');
      expect(updated.caseStage, 'बहस');
    });
  });

  group('Register filter', () {
    test('summon status remains a dedicated filter when copied', () {
      const filter = RegisterFilter(summonStatus: 'जारी', prosecutionOfficer: 'अधिकारी क');
      final copied = filter.copyWith(search: '12/2026');
      expect(copied.summonStatus, 'जारी');
      expect(copied.prosecutionOfficer, 'अधिकारी क');
      expect(copied.search, '12/2026');
    });
  });

  group('OCR text parsing', () {
    test('normalizes Devanagari digits before extracting case details', () {
      final result = PrintedOcrParser.parse(
        'मुकदमा संख्या: १२/२०२६\n'
        'अपराध संख्या: ३४/२०२६\n'
        'वर्ष: २०२६\n'
        'धारा: १०३ बीएनएस',
      );

      final values = {for (final c in result.candidates) c.key: c.value};
      expect(values['case_no'], '12/2026');
      expect(values['crime_no'], '34/2026');
      expect(values['year'], '2026');
      expect(values['sections'], '१०३ बीएनएस');
      expect(PrintedOcrParser.digits(values['sections']!), '103 बीएनएस');
      expect(result.rawText, contains('१२/२०२६'));
    });

    test('extracts case number, crime number and year', () {
      final result = PrintedOcrParser.parse(
        'Case No: 12/2026\nCrime No: 34/2026\nSections: 103 BNS',
      );

      final values = {for (final c in result.candidates) c.key: c.value};
      expect(values['case_no'], '12/2026');
      expect(values['crime_no'], '34/2026');
      expect(values['year'], '2026');
      expect(values['sections'], contains('103 BNS'));
    });
  });
}
