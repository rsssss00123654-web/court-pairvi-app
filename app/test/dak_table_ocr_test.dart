import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_ocr_parser.dart';
void main() {
  test('different document-detail columns are read independently from one row', () {
    final result = DakOcrParser.parse(
      'पर्चा फैसला\nन्यायालय | फैसला तिथि | परिणाम\nCJM-18 | 12/12/2026 | निस्तारित',
    );
    expect(result.requiresDocumentSplit, isFalse);
    expect(result.fields['document_details'], contains('12/12/2026'));
    expect(result.fields['document_details'], contains('निस्तारित'));
    expect(result.fields['next_date'], isNull);
  });


  test('one explicit dak table row is read without inventing evidence', () {
    const header='न्यायालय | अपराध संख्या | साक्षी का नाम | तारीख पेशी';
    const row='CJM-18 | 125/2026 | राम सिंह | 25/12/2026';
    final parsed=DakOcrParser.parse('साक्षी सम्मन\n$header\n$row');
    expect(parsed.category,DakCategory.witnessSummons);
    expect(parsed.fields['crime_no'],'125/2026');
    expect(parsed.fields['recipient_name'],'राम सिंह');
    expect(parsed.fields['next_date'],'2026-12-25');
    expect(parsed.evidence['crime_no'],'$header\n$row');
  });
  test('multiple table rows never collapse different witnesses into one dak', () {
    final parsed=DakOcrParser.parse('साक्षी सम्मन\nअपराध संख्या | साक्षी | तारीख पेशी\n125/2026 | राम | 25/12/2026\n125/2026 | मोहन | 25/12/2026');
    expect(parsed.requiresDocumentSplit,isTrue);
    expect(parsed.fields,isEmpty);
  });
  test('explicit wrapped OCR number and hearing date are read conservatively', () {
    final parsed=DakOcrParser.parse('साक्षी सम्मन\nअपराध संख्या:\n१२५/२०२६\nदिनांक पेशी:\n25/12/2026');
    expect(parsed.fields['crime_no'],'125/2026');
    expect(parsed.fields['next_date'],'2026-12-25');
  });
  test('incomplete or unrecognized table columns cannot become false scalar fields', () {
    final incomplete = DakOcrParser.parse('साक्षी सम्मन\nन्यायालय | अपराध संख्या | साक्षी');
    expect(incomplete.requiresDocumentSplit,isTrue);
    expect(incomplete.fields,isEmpty);
    final unknown = DakOcrParser.parse('साक्षी सम्मन\nन्यायालय | अपराध संख्या | अज्ञात शीर्षक\nCJM-18 | 125/2026 | राम');
    expect(unknown.requiresDocumentSplit,isTrue);
    expect(unknown.fields,isEmpty);
  });
  test('wrapped CRLF input retains the explicit field role', () {
    final parsed=DakOcrParser.parse('साक्षी सम्मन\r\nअपराध संख्या:\r\n१२५/२०२६');
    expect(parsed.fields['crime_no'],'125/2026');
  });
  test('unlabelled issue date is not converted to hearing date', () {
    final parsed=DakOcrParser.parse('साक्षी सम्मन\nजारी दिनांक: 10/12/2026');
    expect(parsed.fields['next_date'],isNull);
  });
}
