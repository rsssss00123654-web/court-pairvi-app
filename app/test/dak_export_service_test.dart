import 'package:csv/csv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Hindi CSV preserves multiline values without executing spreadsheet formulas', () {
    final csv = DakExportService.csv(const [
      DakRecord(
        receivedDate: '2026-12-12',
        serialNumber: 'DAK/2026/000001',
        category: DakCategory.other,
        fields: {
          'subject': '=HYPERLINK("https://example.invalid")',
          'recipient_name': 'नाम, परिचय\nपता',
        },
        informationText: '=सूचना, पहली पंक्ति\nदूसरी पंक्ति',
        notes: ' \t+SUM(1,2)',
      ),
    ]);
    expect(csv.startsWith('\uFEFF'), isTrue);
    final rows = const CsvToListConverter(shouldParseNumbers: false)
        .convert(csv.substring(1));
    expect(rows.length, 2);
    final header = rows.first.cast<String>();
    expect(
      header,
      containsAll([
        'डाक क्रमांक',
        'प्राप्ति तिथि',
        'श्रेणी',
        'विषय',
        'टिप्पणी',
      ]),
    );
    expect(rows[1][header.indexOf('सूचना')], "'=सूचना, पहली पंक्ति\nदूसरी पंक्ति");
    expect(rows[1][header.indexOf('विषय')], startsWith("'=HYPERLINK"));
    expect(
      rows[1][header.indexOf('प्राप्तकर्ता / साक्षी का नाम')],
      'नाम, परिचय\nपता',
    );
    expect(rows[1][header.indexOf('टिप्पणी')], "' \t+SUM(1,2)");
  });

  test(
    'spreadsheet formula prefixes and tab/newline attacks are neutralized',
    () {
      for (final value in [
        '=1+1',
        '+1',
        '-1',
        '@SUM(A1)',
        '   =1',
        '\t@A1',
        '\r-2',
        '\n+3',
      ]) {
        expect(DakExportService.spreadsheetCell(value), "'$value");
      }
      for (final value in ['राम', '125/2026', 'CJM-18', '', 'न्यायालय\nADR']) {
        expect(DakExportService.spreadsheetCell(value), value);
      }
    },
  );

  test('Hindi PDF spans records and long correspondence notes', () async {
    final bytes = await DakExportService.pdf([
      DakRecord(
        receivedDate: '2026-12-12',
        serialNumber: 'DAK/2026/000001',
        category: DakCategory.mediation,
        fields: const {
          'court_name': 'ADR',
          'recipient_name': 'क्षत्रिय श्याम',
          'father_name': 'नियुक्ति प्रसाद',
          'address': 'ग्राम रामपुर जिला मथुरा',
        },
        informationText: List.filled(80, 'लिखी हुई सूचना।').join('\n'),
        notes: List.filled(50, 'मध्यस्थता केन्द्र का नोटिस प्राप्त।').join(' '),
      ),
      const DakRecord(
        receivedDate: '2026-12-12',
        serialNumber: 'DAK/2026/000002',
        category: DakCategory.surrenderApplication,
        fields: {'applicant_name': 'राम प्रसाद'},
      ),
    ]);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });
}
