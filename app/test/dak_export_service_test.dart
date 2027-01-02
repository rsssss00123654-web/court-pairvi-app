import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const records = [
    DakRecord(
      id: 11,
      receivedDate: '2026-12-13',
      category: DakCategory.witnessSummons,
      fields: {
        'court_name': 'सीजेएम 18',
        'crime_no': '001/2026',
        'recipient_name': 'नमूना साक्षी',
      },
      notes: 'गोपनीय टिप्पणी',
    ),
    DakRecord(
      id: 12,
      receivedDate: '2026-12-12',
      category: DakCategory.other,
      fields: {'subject': 'छोड़ी हुई डाक', 'court_name': 'अचयनित न्यायालय'},
    ),
  ];

  test('export rejects oversized selected document text before encoding', () {
    final large = 'x' * DakRecord.maxSourceTextLength;
    final many = List.generate(50, (i) => DakRecord(id: i + 1,
      receivedDate: '2026-12-13', sourceText: large));
    expect(() => DakExportService.table(many, columns: ['source_text']),
      throwsFormatException);
    expect(DakExportService.table(many, columns: ['received_date']), hasLength(51));
  });

  test(
    'only selected record IDs and ordered columns reach the exported grid',
    () {
      final grid = DakExportService.table(
        records,
        recordIds: {11},
        columns: ['crime_no', 'court_name'],
      );
      expect(grid, [
        ['अपराध संख्या', 'न्यायालय का नाम'],
        ['001/2026', 'सीजेएम 18'],
      ]);
      final csv = DakExportService.csv(
        records,
        recordIds: {11},
        columns: ['crime_no', 'court_name'],
      );
      expect(
        const CsvToListConverter(shouldParseNumbers: false)
            .convert(csv.substring(1)),
        grid,
      );
      expect(csv, isNot(contains('गोपनीय टिप्पणी')));
      expect(csv, isNot(contains('छोड़ी हुई डाक')));
    },
  );

  test('combined role columns preserve distinct parties and do not add mobile or notes', () {
    const applicant = 'नमूना आवेदक पति नमूना परिजन निवासी पहला गाँव';
    const opponent = 'नमूना विपक्षी पुत्र नमूना पिता निवासी दूसरा गाँव';
    const petition = DakRecord(
      receivedDate: '2026-12-13',
      category: DakCategory.application1734,
      fields: {'applicant_name': applicant, 'opponent_name': opponent},
      notes: 'अचयनित गोपनीय टिप्पणी',
    );
    const columns = ['applicant_identity', 'opponent_identity'];
    final suggested = DakExportService.suggestedColumns([petition]);
    expect(suggested, containsAll(columns));
    expect(suggested, isNot(contains('person_details')));
    expect(suggested, isNot(contains('witness_phone')));
    final grid = DakExportService.table([petition], columns: columns);
    expect(grid[1], [applicant, opponent]);
    final csv = DakExportService.csv([petition], columns: columns);
    expect(
      const CsvToListConverter(shouldParseNumbers: false)
          .convert(csv.substring(1)),
      grid,
    );
    expect(csv, isNot(contains(petition.notes)));
    final workbook = excel.Excel.decodeBytes(
      DakExportService.xlsx([petition], columns: columns),
    );
    expect(workbook['डाक'].rows[1].map((cell) => cell!.value.toString()), [
      applicant,
      opponent,
    ]);
  });

  test(
    'legacy name-only export does not silently include related private fields',
    () {
      const witness = DakRecord(
        receivedDate: '2026-12-13',
        category: DakCategory.witnessSummons,
        fields: {
          'recipient_name': 'नमूना साक्षी',
          'father_name': 'नमूना पिता',
          'address': 'नमूना पता',
          'witness_phone': '9000000001',
        },
      );
      expect(
        DakExportService.table([witness], columns: ['recipient_name'])[1],
        ['नमूना साक्षी'],
      );
      final combined = DakExportService.table(
        [witness],
        columns: ['recipient_identity'],
      )[1].single;
      expect(
        combined,
        allOf(
          contains('नमूना साक्षी'),
          contains('नमूना पिता'),
          contains('नमूना पता'),
        ),
      );
      expect(combined, isNot(contains('9000000001')));
      expect(DakExportService.value(witness, 'witness_phone'), '9000000001');
      final newRecord = witness.copyWith(
        fields: const {
          'recipient_name': 'नमूना साक्षी पुत्र नमूना पिता निवासी नमूना पता',
          'witness_phone': '9000000001',
        },
      );
      expect(
        DakExportService.value(newRecord, 'recipient_name'),
        'नमूना साक्षी',
      );
      expect(
        DakExportService.value(newRecord, 'recipient_identity'),
        contains('निवासी नमूना पता'),
      );
    },
  );

  test('name-only export safely strips ambiguous identity suffixes by row', () {
    const witness = DakRecord(
      receivedDate: '2026-12-13',
      category: DakCategory.witnessSummons,
      fields: {
        'recipient_name':
            '1. नमूना पहला पुत्र नमूना पिता निवासी पहला गाँव\n'
            '2. नमूना दूसरा पति नमूना संबंधी निवासी दूसरा गाँव',
        'witness_phone': '9000000001',
      },
    );
    expect(
      DakExportService.value(witness, 'recipient_name'),
      '1. नमूना पहला\n2. नमूना दूसरा',
    );
    expect(
      DakExportService.value(witness, 'recipient_identity'),
      contains('नमूना पिता निवासी पहला गाँव'),
    );
    final ambiguous = witness.copyWith(
      fields: const {'recipient_name': 'ग्राम उदाहरण थाना नमूना'},
    );
    expect(DakExportService.value(ambiguous, 'recipient_name'), isEmpty);
  });

  test('empty selections and stale unknown column keys fail without broadening selection', () {
    expect(
      () => DakExportService.table(records, columns: []),
      throwsFormatException,
    );
    expect(
      () => DakExportService.table(records, recordIds: {}),
      throwsFormatException,
    );
    expect(
      () => DakExportService.table(records, recordIds: {999}),
      throwsFormatException,
    );
    expect(
      () => DakExportService.table(records, columns: ['unknown']),
      throwsFormatException,
    );
  });

  test('XLSX round trip preserves only selected literal text, dates and leading zeroes', () {
    const formulaText = '=HYPERLINK("https://example.invalid")';
    final bytes = DakExportService.xlsx(
      [records.first.copyWith(notes: formulaText), records.last],
      recordIds: {11},
      columns: ['crime_no', 'notes', 'received_date'],
    );
    expect(bytes.take(2), [0x50, 0x4b]);
    final workbook = excel.Excel.decodeBytes(bytes);
    expect(workbook.tables.keys, ['डाक']);
    final rows = workbook['डाक'].rows;
    expect(rows.length, 2);
    expect(rows[0].map((cell) => cell!.value.toString()), [
      'अपराध संख्या',
      'टिप्पणी',
      'प्राप्ति तिथि',
    ]);
    expect(rows[1].map((cell) => cell!.value.toString()), [
      '001/2026',
      formulaText,
      '2026-12-13',
    ]);
    expect(rows[1].every((cell) => cell!.value is excel.TextCellValue), isTrue);
  });

  test('original source text exports only when selected, with an explicit XLSX cell limit', () {
    final source = 'मूलपाठ' * 6000;
    final record = records.first.copyWith(sourceText: source);
    expect(DakExportService.table([record], columns: ['source_text']), [
      ['मूल डाक का पाठ'],
      [source],
    ]);
    final csv = DakExportService.csv([record], columns: ['source_text']);
    expect(csv, contains(source));
    expect(
      () => DakExportService.xlsx([record], columns: ['source_text']),
      throwsFormatException,
    );
    expect(DakExportService.xlsx([record], columns: ['crime_no']), isNotEmpty);
    expect(
      () => DakExportService.xlsx(
        [record.copyWith(sourceText: List.filled(255, 'पंक्ति').join('\n'))],
        columns: ['source_text'],
      ),
      throwsFormatException,
    );
  });

  test(
    'saved columns survive reopen and discard only obsolete preference keys',
    () async {
      final store = _MemoryStore();
      final preferences = DakExportPreferences(store);
      await preferences.save(['court_name', 'crime_no']);
      expect(await DakExportPreferences(store).load(), [
        'crime_no',
        'court_name',
      ]);
      store.value = jsonEncode(['unknown_old_key', 'notes']);
      expect(await preferences.load(), ['notes']);
      store.value = 'invalid json';
      expect(await preferences.load(), DakExportService.defaultColumns);
    },
  );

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
    expect(
      rows[1][header.indexOf('सूचना')],
      "'=सूचना, पहली पंक्ति\nदूसरी पंक्ति",
    );
    expect(rows[1][header.indexOf('विषय')], startsWith("'=HYPERLINK"));
    expect(
      rows[1][header.indexOf('साक्षी / प्राप्तकर्ता (नाम एवं पता)')],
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
        '\u0001=1+1',
        '\ufeff@SUM(A1)',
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

class _MemoryStore implements SecureValueStore {
  String? value;
  @override
  Future<String?> read(String key) async => value;
  @override
  Future<void> write(String key, String value) async => this.value = value;
}
