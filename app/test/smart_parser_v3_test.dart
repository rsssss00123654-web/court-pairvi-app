import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/cnr_case_import.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:court_pairvi_register/utils/smart_parser_core.dart';

void main() {
  test('shared dates preserve calendar validity and explicit modern short years', () {
    expect(SmartParserCore.isoDate('१५/१२/२६', shortYear: true), '2026-12-15');
    expect(SmartParserCore.isoDate('15/12/99', shortYear: true), isNull);
    expect(PrintedOcrParser.date('15 दिसम्बर 2026'), '2026-12-15');
    expect(CnrCaseImport.parseDate('१५ दिसम्बर २०२६'), DateTime(2026, 12, 15));
    expect(PrintedOcrParser.date('29/02/2025'), isNull);
    expect(PrintedOcrParser.date('15/12/26'), isNull);
    expect(SmartParserCore.caseNumber('००७८ / २०२६'), '0078/2026');
    expect(SmartParserCore.caseNumber('वाहन 123'), isNull);
  });

  test('fuzzy matching only resolves unique generic labels', () {
    expect(SmartParserCore.uniqueLabel('न्यायलय', {'न्यायालय': 'court'}), 'court');
    expect(SmartParserCore.uniqueLabel('अपराध 12', {'अपराध 13': 'crime'}), isNull);
    expect(SmartParserCore.uniqueLabel('abcdef', {'abcdeg':'one','abcdeh':'two'}), isNull);
    final result = DakOcrParser.parse('आत्मसमर्पण प्रार्थना पत्र\n'
      'अपराध सँख्या: 25/2026\nन्यायलय: CJM-18\nआवेदक: रामू\nनियत तिथि: 15/12/26');
    expect(result.fields['crime_no'], '25/2026');
    expect(result.fields['court_name'], 'CJM-18');
    expect(result.fields['next_date'], '2026-12-15');
    expect(result.evidence['court_name'], contains('न्यायलय'));
  });

  test('warrants and notices are distinct logical types with legacy storage ID', () {
    final headings = {
      'NBW वारंट': DakRecord.nbwType, 'BW वारंट': DakRecord.bwType,
      'गिरफ्तारी का अधिपत्र': DakRecord.arrestType,
      'अभियुक्त सम्मन': DakRecord.accusedSummonsType,
    };
    for (final item in headings.entries) {
      final result = DakOcrParser.parse(item.key + '\nअभियुक्त: राम\n'
        'न्यायालय: CJM-18\nअपराध संख्या: 12/2026\nतारीख पेशी: 15/12/26');
      expect(result.category, DakCategory.other);
      expect(result.fields['subject'], item.value);
      expect(result.fields['accused_name'], 'राम');
      final record = DakRecord(category: result.category!,
        receivedDate: '2026-12-01', fields: result.fields);
      record.validate();
      expect(record.mainCategoryLabel, isNot('मुसन्ना'));
      expect(record.letterTypeLabel, item.value);
    }
  });

  test('different warrant types cannot merge', () {
    final a = DakIntakeService.fromText('BW वारंट\nअभियुक्त: राम').single;
    final b = DakIntakeService.fromText('NBW वारंट\nअभियुक्त: राम').single;
    expect(() => DakIntakeService.merge([a, b]), throwsFormatException);
  });

  test('explicit witness relation and adjacent address retain role scope', () {
    final result = DakOcrParser.parse('साक्षी सम्मन\nसाक्षी: राजेश कुमार पुत्र राम प्रसाद\n'
      'निवासी ग्राम शाहपुर थाना जैदपुर जनपद बाराबंकी\nतारीख पेशी: 15 दिसम्बर 2026');
    expect(result.fields['recipient_name'],
      'राजेश कुमार पुत्र राम प्रसाद निवासी ग्राम शाहपुर थाना जैदपुर जनपद बाराबंकी');
    expect(result.fields['father_name'], 'राम प्रसाद');
    expect(result.fields['address'], contains('शाहपुर'));
    expect(result.fields['next_date'], '2026-12-15');
    expect(result.fieldReview('recipient_name'), 'source_evidence');
    expect(result.missingReviewKeys, contains('case_no'));
  });

  test('opponent address is not mapped as applicant address', () {
    final result = DakOcrParser.parse('173(4) BNSS प्रार्थना पत्र\n'
      'प्रार्थी: राम\nपता: ग्राम अ\nविपक्षी: श्याम\nपता: ग्राम ब\nअपराध संख्या: 12/2026');
    expect(result.fields['address'], 'ग्राम अ');
    expect(result.fields['opponent_address'], 'ग्राम ब');
    expect(result.fields['crime_no'], isNull);
  });

  test('short year in previous hearing, invalid dates and conflicting OCR stay unfilled', () {
    final result = DakOcrParser.parse('आत्मसमर्पण सूचना\n'
      'पिछली पेशी: 15/12/26\nतारीख पेशी: 31/02/26');
    expect(result.fields['next_date'], isNull);
    final conflict = DakOcrParser.parse('आत्मसमर्पण सूचना\n'
      'तारीख पेशी: 15/12/26\nतारीख पेशी: 16/12/26');
    expect(conflict.fields['next_date'], isNull);
    expect(conflict.fieldReview('next_date'), 'conflict');
  });
}
