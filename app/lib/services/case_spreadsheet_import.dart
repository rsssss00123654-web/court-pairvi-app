import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;

import '../models/case_model.dart';
import 'cnr_case_import.dart';

class CaseImportRow {
  const CaseImportRow(this.location, this.item, this.notes);
  final String location;
  final CaseModel item;
  final List<String> notes;
}

class CaseImportPreview {
  const CaseImportPreview(this.rows, this.issues);
  final List<CaseImportRow> rows;
  final List<String> issues;
}

/// Local, read-only conversion. Nothing is written until the user confirms.
class CaseSpreadsheetImport {
  static const maxBytes = 8 * 1024 * 1024;
  static const maxRows = 10000;
  static const maxColumns = 128;
  static const maxCellLength = 32000;

  static String _digits(String value) => value.replaceAllMapped(
    RegExp(r'[०-९]'),
    (m) => '${m[0]!.codeUnitAt(0) - 0x0966}',
  );

  static String _header(String value) =>
      _digits(value)
          .toLowerCase()
          .replaceAll(RegExp(r'[\s._/():\-]+'), '')
          .replaceAll('\uFEFF', '');

  static bool _blank(String value) =>
      value.trim().isEmpty ||
      const {
        '-',
        '--',
        '—',
        'nil',
        'null',
        'n/a',
        'ना',
        'नहीं',
      }.contains(value.trim().toLowerCase());

  static const _aliases = <String, List<String>>{
    'thana': ['थाना', 'पुलिस स्टेशन', 'police station'],
    'mukadma_no': [
      'वाद सं0/एसटी नं0',
      'मुकदमा संख्या',
      'वाद संख्या',
      'केस संख्या',
      'एसटी नं0',
      'case no',
      'case number',
      'registration number',
    ],
    'crime_no': [
      'अपराध सं0',
      'मु0अ0सं0',
      'अपराध संख्या',
      'मुकदमा अपराध संख्या',
      'अपराध संख्या (FIR)',
      'FIR number',
      'FIR no',
      'crime number',
    ],
    'year': ['वर्ष', 'अपराध वर्ष', 'FIR year', 'crime year'],
    'sections': [
      'धारा',
      'धाराएँ',
      'अधिनियम और धाराएँ',
      'section',
      'act sections',
    ],
    'parties': ['पक्षकार', 'वादी बनाम', 'case title'],
    'court_name': [
      'मा0न्या0 का नाम',
      'न्यायालय',
      'न्यायालय का नाम',
      'court name',
    ],
    'case_stage': ['मुकदमे की अवस्था', 'स्थिति', 'case stage'],
    'next_date': [
      'नियत अग्रिम तिथि',
      'अग्रिम तिथि',
      'अगली तारीख पेशी',
      'तारीख पेशी',
      'next hearing date',
      'hearing date',
    ],
    'prosecution_officer': [
      'पैरवी हेतु नामित अधिकारी का नाम व मो0 नं0',
      'पैरवीकार',
      'अभियोजन अधिकारी',
      'prosecution officer',
    ],
    'cognizance_date': [
      'मा0 न्या0 में संज्ञान का दिनांक',
      'मा0 न्यायालय में संज्ञान लेने का दिनांक',
      'न्यायालय संज्ञान दिनांक',
      'संज्ञान दिनांक',
      'cognizance date',
    ],
    'charge_frame_date': [
      'चार्ज फ्रेम (आरोप तय) कराया गया दिनांक',
      'आरोप तय दिनांक',
      'मा0 न्यायालय में आरोप तय होने का दिनांक',
      'charge frame date',
    ],
    'chargesheet_date': [
      'आरोपपत्र प्रेषित दिनांक',
      'आरोप पत्र प्रेषित का दिनांक',
    ],
    'remaining_witnesses': ['परीक्षण हेतु शेष गवाहों की सं0', 'शेष गवाह'],
    'chief_exam': ['मुख्य परीक्षा'],
    'cross_exam': ['प्रति परीक्षा'],
    're_exam': ['पुनः परीक्षा'],
    'next_action': ['अग्रिम कार्यवाही'],
    'cnr_no': ['CNR', 'CNR number', 'CNR नंबर'],
    'remarks': ['अन्य विवरण', 'टिप्पणी', 'पैरवी की टिप्पणी'],
    'accused_source': ['अभियुक्त का नाम', 'अभियुक्त', 'accused name'],
    'witness_source': [
      'समस्त गवाहों का विवरण नाम/पता',
      'साक्षी का नाम',
      'गवाह का नाम',
    ],
  };

  static final _keys = <String, String>{
    for (final name in CaseModel.csvHeaders.where((v) => v != 'id'))
      _header(name): name,
    for (final entry in _aliases.entries)
      for (final label in entry.value) _header(label): entry.key,
  };

  static String _date(String raw) {
    if (_blank(raw)) return '';
    var value = _digits(raw.trim());
    final short = RegExp(r'^(\d{1,2})[./-](\d{1,2})[./-](\d{2})$')
        .firstMatch(value);
    if (short != null) {
      final y = int.parse(short[3]!);
      value = '${short[1]}-${short[2]}-${y < 50 ? 2000 + y : 1900 + y}';
    } else {
      value = value.replaceAll('.', '-');
    }
    final date = CnrCaseImport.parseDate(value);
    return date == null ? '' : _ymd(date.year, date.month, date.day);
  }

  static String _ymd(int year, int month, int day) =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';

  static String _cell(excel.CellValue? value) {
    if (value == null) return '';
    if (value is excel.DateCellValue) {
      return _ymd(value.year, value.month, value.day);
    }
    if (value is excel.DateTimeCellValue) {
      return _ymd(value.year, value.month, value.day);
    }
    if (value is excel.FormulaCellValue) {
      // Do not evaluate formulas or fetch external workbook links.
      return value.cachedValue == null
          ? '[सूत्र का सुरक्षित परिणाम उपलब्ध नहीं]'
          : value.cachedValue!;
    }
    if (value is excel.DoubleCellValue) {
      final number = value.value;
      if (number.isFinite &&
          number == number.truncateToDouble() &&
          number.abs() < 9007199254740992)
        return number.toInt().toString();
    }
    return value.toString();
  }

  static CaseImportPreview decode(List<int> bytes, String extension) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('फ़ाइल खाली है या 8 MB से बड़ी है।');
    }
    final format = extension.toLowerCase();
    if (format == 'csv') {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      final rows = const CsvToListConverter(
        eol: '\n',
        shouldParseNumbers: false,
        allowInvalid: false,
      ).convert(text);
      return fromSheets({
        'CSV': [
          for (final row in rows) row.map((value) => value.toString()).toList(),
        ],
      });
    }
    if (!const {'xls', 'xlsx', 'xl'}.contains(format)) {
      throw const FormatException('CSV, XLS या XLSX फ़ाइल चुनें।');
    }
    final workbook = excel.Excel.decodeBytes(bytes);
    final sheets = <String, List<List<String>>>{};
    var count = 0;
    for (final entry in workbook.tables.entries) {
      final sheet = entry.value;
      if (sheet.maxColumns > maxColumns ||
          sheet.maxRows > maxRows ||
          count + sheet.maxRows > maxRows) {
        throw const FormatException(
          'Excel में बहुत अधिक पंक्तियाँ या कॉलम हैं।',
        );
      }
      count += sheet.maxRows;
      sheets[entry.key] = [
        for (final row in sheet.rows)
          [for (final cell in row) _cell(cell?.value)],
      ];
    }
    return fromSheets(sheets);
  }

  static CaseImportPreview fromSheets(Map<String, List<List<String>>> sheets) {
    final result = <CaseImportRow>[];
    final issues = <String>[];
    var total = 0;
    var sheetIndex = 0;
    for (final rows in sheets.values) {
      sheetIndex++;
      total += rows.length;
      if (total > maxRows ||
          rows.any(
            (r) =>
                r.length > maxColumns || r.any((v) => v.length > maxCellLength),
          )) {
        throw const FormatException('तालिका में बहुत अधिक जानकारी है।');
      }
      if (rows.every((r) => r.every((v) => v.trim().isEmpty))) continue;
      var headerIndex = -1;
      for (var i = 0; i < rows.length && i < 30; i++) {
        final keys = rows[i].map((v) => _keys[_header(v)]).toSet();
        if (keys.contains('crime_no') &&
            keys.contains('thana') &&
            (keys.contains('mukadma_no') || keys.contains('cnr_no'))) {
          headerIndex = i;
          break;
        }
      }
      if (headerIndex < 0) {
        issues.add('शीट $sheetIndex: मुकदमों के कॉलम नहीं मिले।');
        continue;
      }
      final headers = rows[headerIndex];
      final keys = headers.map((h) => _keys[_header(h)]).toList();
      final mapped = keys.whereType<String>().toList();
      if (mapped.toSet().length != mapped.length) {
        issues.add('शीट $sheetIndex: एक ही प्रकार के कॉलम दो बार हैं।');
        continue;
      }
      for (var i = headerIndex + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.every((v) => v.trim().isEmpty)) continue;
        final location = 'शीट $sheetIndex, पंक्ति ${i + 1}';
        final data = <String, dynamic>{};
        final notes = <String>[];
        final extra = <String>[];
        for (var j = 0; j < row.length; j++) {
          final value = row[j].trim();
          if (value.isEmpty) continue;
          final key = j < keys.length ? keys[j] : null;
          final label = j < headers.length && headers[j].trim().isNotEmpty
              ? headers[j].replaceAll(RegExp(r'\s+'), ' ').trim()
              : 'कॉलम ${j + 1}';
          if (key != null) {
            data[key] = value;
          } else if (_header(label) != 'id') {
            extra.add('$label: $value');
          }
        }
        String get(String key) => (data[key] ?? '').toString().trim();
        var crime = _digits(get('crime_no'));
        var year = int.tryParse(_digits(get('year')));
        final fir = RegExp(r'^(\d+)\s*/\s*(\d{2}|\d{4})$').firstMatch(crime);
        if (fir != null) {
          final suffix = int.parse(fir[2]!);
          final inferred = fir[2]!.length == 2
              ? (suffix < 50 ? 2000 + suffix : 1900 + suffix)
              : suffix;
          if (year != null && year != inferred) {
            issues.add('$location: अपराध वर्ष और अपराध संख्या का वर्ष अलग है।');
            continue;
          }
          extra.add('मूल अपराध संख्या: $crime');
          crime = fir[1]!;
          year = inferred;
        }
        if (_blank(crime) ||
            _blank(get('thana')) ||
            year == null ||
            year < 1900 ||
            year > 2100) {
          issues.add(
            '$location: थाना, अपराध संख्या या वैध अपराध वर्ष नहीं मिला।',
          );
          continue;
        }
        data['crime_no'] = crime;
        data['year'] = year;
        if (_blank(get('mukadma_no'))) {
          data['mukadma_no'] = '';
          notes.add('वाद संख्या उपलब्ध नहीं; बाद में भरें।');
        }
        final cnr = get('cnr_no');
        if (cnr.isNotEmpty && CnrCaseImport.normalizeCnr(cnr) == null) {
          extra.add('मूल CNR: $cnr');
          data['cnr_no'] = '';
          notes.add('CNR की जाँच आवश्यक है।');
        }
        for (final key in [
          'next_date',
          'cognizance_date',
          'charge_frame_date',
          'chargesheet_date',
          'pairvi_done_date',
          'pending_since_date',
        ]) {
          final raw = get(key);
          final normalized = _date(raw);
          if (!_blank(raw) && normalized.isEmpty) {
            extra.add('मूल $key: $raw');
            notes.add('एक तारीख स्पष्ट नहीं है; मूल विवरण सुरक्षित है।');
          }
          data[key] = normalized;
        }
        final accused = get('accused_source');
        final witnesses = get('witness_source');
        if (!_blank(accused)) {
          extra.add('अभियुक्त का मूल विवरण: $accused');
          if (_blank(get('parties'))) data['parties'] = 'अभियुक्त: $accused';
        }
        if (!_blank(witnesses)) {
          extra.add('समस्त गवाहों का मूल विवरण: $witnesses');
        }
        // An external sheet is not evidence of bail, summons, or disposal.
        if (!data.containsKey('custody_status')) data['custody_status'] = '';
        if (!data.containsKey('summon_status')) data['summon_status'] = '';
        if (!data.containsKey('case_stage')) data['case_stage'] = '';
        final remarks = get('remarks');
        data['remarks'] = [
          if (remarks.isNotEmpty) remarks,
          if (extra.isNotEmpty) 'मूल तालिका से:\n${extra.join('\n')}',
        ].join('\n\n');
        result.add(
          CaseImportRow(
            location,
            CaseModel.fromMap(data),
            List.unmodifiable(notes.toSet()),
          ),
        );
      }
    }
    return CaseImportPreview(
      List.unmodifiable(result),
      List.unmodifiable(issues),
    );
  }
}
