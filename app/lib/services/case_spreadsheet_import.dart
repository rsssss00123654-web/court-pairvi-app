import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;

import '../models/case_model.dart';
import 'case_import_people.dart';
import 'case_import_document.dart';
import 'cnr_case_import.dart';

class CaseImportRow {
  const CaseImportRow(this.location, this.item, this.notes, {this.people = const [], this.sourceFields = const {}, this.targetCaseId, this.approvedPrevious = const {}});
  final String location;
  final CaseModel item;
  final List<String> notes;
  final List<ImportedCasePerson> people;
  final Set<String> sourceFields;
  final int? targetCaseId;
  final Map<String, Object?> approvedPrevious;
  CaseImportRow withReview(CaseModel value, List<ImportedCasePerson> persons, Set<String> fields, {int? targetId, Map<String, Object?> approved = const {}}) => CaseImportRow(location, value, notes, people: persons, sourceFields: fields, targetCaseId: targetId, approvedPrevious: approved);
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
          .replaceAll(RegExp(r'[\s._/():\-–—]+'), '')
          .replaceAll('न्यायलय', 'न्यायालय')
          .replaceAll('परिक्षित', 'परीक्षित')
          .replaceAll('परिक्षण', 'परीक्षण')
          .replaceAll('साक्षियो', 'साक्षियों')
          .replaceAll('\uFEFF', '');

  static bool _blank(String value) =>
      value.trim().isEmpty ||
      const {
        '-',
        '--',
        '—',
        'nil',
        'null',
        'n/a', 'na', 'n.a.', 'not available', 'निल',
        'ना',
        'नहीं',
      }.contains(value.trim().toLowerCase());

  static const _aliases = <String, List<String>>{
    'thana': ['थाना', 'पुलिस स्टेशन', 'police station', 'PS', 'P.S.'],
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
      'मु0अ0सं0-', 'मु0 अ0 सं0', 'मु0 अ0 सं0-', 'क्राइम नंबर',
      'अपराध सं0',
      'मु0अ0सं0',
      'अपराध संख्या',
      'मुकदमा अपराध संख्या',
      'अपराध संख्या (FIR)',
      'FIR number',
      'FIR no',
      'crime number', 'अ0सं0', 'मु0 अ0 सं0', 'FIR', 'FIR No/Year',
    ],
    'year': ['वर्ष', 'अपराध वर्ष', 'FIR year', 'crime year'],
    'sections': [
      'धारा',
      'धाराएँ',
      'अधिनियम और धाराएँ',
      'section',
      'act sections', 'Act/Section', 'sections of law',
    ],
    'parties': ['पक्षकार', 'वादी बनाम', 'case title'],
    'court_name': [
      'मा0न्या0 का नाम',
      'न्यायालय',
      'न्यायालय का नाम',
      'court name', 'कोर्ट', 'मा0 न्यायालय का नाम',
    ],
    'case_stage': ['मुकदमे की अवस्था', 'स्थिति', 'मुकदमे की वर्तमान स्थिति', 'अभियोग की स्थिति', 'case stage', 'मा0न्या0 में वर्तमान स्थिति', 'मा0न्या0 में स्थिति', 'अभियोग की वर्तमान स्थिति', 'अभियोग की वर्तमान स्थिति (साक्ष्य/313 तहत /हाजिरी )'],
    'next_date': [
      'नियत अग्रिम तिथि',
      'अग्रिम तिथि',
      'अगली तारीख पेशी', 'अगली पेशी की तारीख', 'next date',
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
      'charge frame date', 'चार्ज फ्रेम दिनांक', 'चार्ज फ्रेम का दिनांक',
    ],
    'chargesheet_date': [
      'आरोपपत्र प्रेषित दिनांक',
      'आरोप पत्र प्रेषित का दिनांक',
    ],
    'remaining_witnesses': ['परीक्षण हेतु शेष गवाहों की सं0', 'शेष गवाह', 'अपरीक्षित गवाह', 'अपरीक्षित साक्षी', 'परीक्षण शेष साक्षी की संख्या', 'परिक्षण शेष साक्षियो कि संख्या'],
    'total_witness_source': ['कुल गवाह', 'कुल गवाहों की संख्या', 'कुल साक्षी की संख्या', 'कुल साक्षियो कि संख्या'],
    'examined_witness_source': ['परीक्षित गवाह', 'परीक्षित साक्षी की संख्या', 'परिक्षित साक्षियो कि संख्या', 'परीक्षित कराये गये गवाहों की सं0'],
    'scheduled_witness_source': ['नियत तिथि पर तलब गवाह का नाम व पता', 'तलब गवाह का नाम', 'scheduled witness'],
    'police_report_source': ['Status', 'आरोप पत्र संख्या व दिनांक', 'आरो पत्र संख्या व दिनांक', 'आरोपपत्र संख्या व दिनांक', 'चार्जशीट संख्या व दिनांक'],
    'conviction_source': ['सजा का विवरण', 'सजा विवरण', 'दोषसिद्ध होने पर सजा का विवरण'],
    'acquittal_source': ['दोषमुक्त', 'दोष्मुक्त का विवरण', 'दोषमुक्ति का विवरण'],
    'disposal_status': ['निस्तारण की स्थिति', 'निस्तारण स्थिति', 'disposal status'],
    'disposal_note': ['सजा / निस्तारण विवरण', 'निस्तारण विवरण'],
    'chief_exam': ['मुख्य परीक्षा'],
    'cross_exam': ['प्रति परीक्षा'],
    're_exam': ['पुनः परीक्षा'],
    'next_action': ['अग्रिम कार्यवाही'],
    'cnr_no': ['CNR', 'CNR number', 'CNR नंबर'],
    'remarks': ['अन्य विवरण', 'टिप्पणी', 'पैरवी की टिप्पणी'],
    'accused_source': ['अभियुक्त का नाम', 'अभियुक्त', 'accused name', 'नाम पता अभियुक्त', 'नाम पता अभि0', 'नाम पता अभि', 'नाम पता अभियुक्तगण', 'नाम/पता अभियुक्त', 'अभियुक्त का नाम / दर्ज पहचान', 'अभियुक्त का नाम पता', 'Total Accused', 'बनाम'],
    'witness_source': [
      'समस्त गवाहों का विवरण नाम/पता',
      'साक्षी का नाम',
      'गवाह का नाम', 'गवाहों का नाम पता', 'साक्षी का नाम / दर्ज पहचान', 'साक्षियों का विवरण', 'witness name', 'witnesses',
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
      var text = _decodeCsvText(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      final rows = CsvToListConverter(
        fieldDelimiter: _csvSeparator(text),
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
    if (format == 'docx') {
      final tables = CaseImportDocument.wordTables(bytes);
      return fromSheets(tables.sheets, merges: tables.merges);
    }
    if (!const {'xls', 'xlsx', 'xl'}.contains(format)) {
      throw const FormatException('CSV, XLS, XLSX या DOCX फ़ाइल चुनें।');
    }
    final merges = format == 'xlsx' ? CaseImportDocument.xlsxMerges(bytes) : const <String,List<ImportCellMerge>>{};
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
    return fromSheets(sheets, merges: merges);
  }

  static String _decodeCsvText(List<int> bytes) {
    if (bytes.length >= 2 &&
        ((bytes[0] == 255 && bytes[1] == 254) || (bytes[0] == 254 && bytes[1] == 255))) {
      if (bytes.length.isOdd) throw const FormatException('UTF-16 CSV अधूरी है।');
      final little = bytes[0] == 255;
      return String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2)
          little ? bytes[i] | (bytes[i+1] << 8) : (bytes[i] << 8) | bytes[i+1],
      ]);
    }
    return utf8.decode(bytes);
  }

  static String _csvSeparator(String text) {
    final scores = <String, int>{',': 0, ';': 0, '\t': 0};
    var quoted = false;
    var lines = 0;
    for (var i = 0; i < text.length && lines < 30; i++) {
      final ch = text[i];
      if (ch == '"') {
        if (quoted && i + 1 < text.length && text[i+1] == '"') {
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (!quoted) {
        if (ch == '\n') lines++;
        if (scores.containsKey(ch)) scores[ch] = scores[ch]! + 1;
      }
    }
    return scores.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  static bool _headerCandidate(List<String?> keys) {
    final set = keys.whereType<String>().toSet();
    return (set.contains('crime_no') && set.length >= 3) || (set.contains('cnr_no') && set.length >= 2);
  }

  static List<String> _combinedHeader(List<String> top, List<String> bottom) {
    final n = top.length > bottom.length ? top.length : bottom.length;
    return [
      for (var i = 0; i < n; i++)
        if (i < bottom.length && bottom[i].trim().isNotEmpty &&
            _keys.containsKey(_header(bottom[i])))
          bottom[i]
        else if (i < top.length && top[i].trim().isNotEmpty &&
            _keys.containsKey(_header(top[i])))
          top[i]
        else if (i < bottom.length && bottom[i].trim().isNotEmpty)
          [if (i < top.length && top[i].trim().isNotEmpty) top[i], bottom[i]].join(' ')
        else if (i < top.length)
          top[i]
        else ''
    ];
  }

  static CaseImportPreview fromSheets(Map<String, List<List<String>>> sheets, {
    Map<String,List<ImportCellMerge>> merges = const {},
  }) {
    final result = <CaseImportRow>[];
    final issues = <String>[];
    var total = 0;
    var sheetIndex = 0;
    for (final sheet in sheets.entries) {
      final rows = sheet.value.map((r)=>List<String>.of(r)).toList();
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
      var headers = <String>[];
      for (var i = 0; i < rows.length && i < 200; i++) {
        final direct = rows[i];
        final directKeys = direct.map((v) => _keys[_header(v)]).toList();
        if (i + 1 < rows.length) {
          final combined = _combinedHeader(direct, rows[i+1]);
          final keys = combined.map((v) => _keys[_header(v)]).toList();
          if (_headerCandidate(keys) &&
              rows[i+1].where((v) => _keys.containsKey(_header(v))).length >= 2 &&
              keys.whereType<String>().toSet().length > directKeys.whereType<String>().toSet().length) {
            headerIndex = i + 1;
            headers = combined;
            break;
          }
        }
        if (_headerCandidate(directKeys)) {
          headerIndex = i;
          headers = direct;
          break;
        }
      }
      if (headerIndex < 0) {
        issues.add('शीट $sheetIndex: मुकदमों के कॉलम नहीं मिले (संख्यात्मक सारांश हो सकता है)।');
        continue;
      }
      final keys = headers.map((h) => _keys[_header(h)]).toList();
      final mapped = keys.whereType<String>().toList();
      if (mapped.toSet().length != mapped.length) {
        issues.add('शीट $sheetIndex: एक ही प्रकार के कॉलम दो बार हैं।');
        continue;
      }
      CaseImportDocument.fillMergedContext(rows, merges[sheet.key] ?? const [],
        headerRow: headerIndex, columns: {
          for(var c=0;c<keys.length;c++)
            if(const {'thana','accused_source','court_name'}.contains(keys[c])) c,
        });
      for (var i = headerIndex + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.every((v) => v.trim().isEmpty)) continue;
        if (_headerCandidate(row.map((v) => _keys[_header(v)]).toList())) continue;
        if (row.take(3).any((v) => RegExp(r'^\s*(कुल योग|योग|कुल|total|grand total)\s*$', caseSensitive: false).hasMatch(v))) continue;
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
            if (key.endsWith('_source') && key != 'accused_source' && key != 'witness_source') {
              extra.add('$label: $value');
            }
          } else if (_header(label) != 'id') {
            extra.add('$label: $value');
          }
        }
        String get(String key) => (data[key] ?? '').toString().trim();
        var crime = _digits(get('crime_no'));
        var year = int.tryParse(_digits(get('year')).replaceFirst(RegExp(r'\.0+$'), ''));
        crime = crime.replaceFirst(RegExp(r'\.0+$'), '');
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
        final validCnr = CnrCaseImport.normalizeCnr(get('cnr_no')) != null;
        final validCrime = RegExp(r'^\d+$').hasMatch(crime) && !_blank(crime);
        final validYear = year != null && year >= 1900 && year <= 2100;
        if (!validCnr && !validCrime && !_blank(crime)) {
          issues.add(
            '$location: थाना, अपराध संख्या या वैध अपराध वर्ष नहीं मिला।',
          );
          continue;
        }
        if (!validCrime && !_blank(crime)) extra.add('मूल अपराध संख्या: $crime');
        if (!validYear && !_blank(get('year'))) extra.add('मूल अपराध वर्ष: ${get('year')}');
        data['crime_no'] = validCrime ? crime : '';
        data['year'] = validYear ? year : 0;
        if (!validCnr && (!validCrime || !validYear || _blank(get('thana')))) {
          notes.add('पहचान अधूरी है; सुरक्षित करने से पहले थाना, FIR/वर्ष या CNR भरें।');
        }
        if (_blank(get('mukadma_no'))) {
          data['mukadma_no'] = '';
          notes.add('वाद संख्या उपलब्ध नहीं; बाद में भरें।');
        }
        final cnr = get('cnr_no');
        if (cnr.isNotEmpty && CnrCaseImport.normalizeCnr(cnr) == null) {
          extra.add('मूल CNR: $cnr');
          data['cnr_no'] = '';
          notes.add('CNR की जाँच आवश्यक है।');
        } else if (cnr.isNotEmpty) {
          data['cnr_no'] = CnrCaseImport.normalizeCnr(cnr)!;
        }
        final policeReport = get('police_report_source');
        if (_blank(get('chargesheet_date')) &&
            RegExp(r'(?:\bCS\b|आरोप\s*पत्र)', caseSensitive: false).hasMatch(policeReport)) {
          final dates = RegExp(r'\d{1,2}[./-]\d{1,2}[./-](?:\d{4}|\d{2})(?!\d)').allMatches(policeReport).toList();
          if (dates.length == 1) data['chargesheet_date'] = dates.single[0]!;
        }
        if (!_blank(get('case_stage'))) {
          final rawStage = get('case_stage');
          final stage = rawStage.toLowerCase().replaceAll(' ', '');
          final mapped = const {
            'हाजिरी':'हाज़िरी', 'हाज़िरी':'हाज़िरी', 'साक्ष्य':'साक्ष्य',
            'गवाही':'साक्ष्य', 'आरोप':'आरोप', 'बहस':'बहस', 'निर्णय':'निर्णय',
            'evidence':'साक्ष्य', 'appearance':'हाज़िरी', 'argument':'बहस',
          }[stage];
          if (mapped != null) {
            data['case_stage'] = mapped;
          } else {
            extra.add('मूल मुकदमे की स्थिति: $rawStage');
            data['case_stage'] = '';
            notes.add('मुकदमे की स्थिति की समीक्षा करें।');
          }
        }
        final rawDisposition = get('disposal_status');
        if (!_blank(rawDisposition)) {
          final status = const {
            'लंबित':'लंबित','pending':'लंबित','विचाराधीन':'लंबित',
            'सज़ा (Conviction)':'सज़ा (Conviction)','convicted':'सज़ा (Conviction)',
            'दोषमुक्ति (Acquittal)':'दोषमुक्ति (Acquittal)','acquitted':'दोषमुक्ति (Acquittal)',
            'अन्य निस्तारण':'अन्य निस्तारण','case disposed':'अन्य निस्तारण',
          }[rawDisposition] ?? const {
            'pending':'लंबित','convicted':'सज़ा (Conviction)','acquitted':'दोषमुक्ति (Acquittal)',
            'case disposed':'अन्य निस्तारण',
          }[rawDisposition.toLowerCase()];
          if (status == null) {
            extra.add('मूल निस्तारण स्थिति: $rawDisposition');
            data['disposal_status']='';
          } else {
            data['disposal_status']=status;
          }
        } else {
          final stageText = extra.where((v)=>v.startsWith('मूल मुकदमे की स्थिति:')).join(' ');
          if (RegExp(r':\s*(?:विचाराधीन(?:\s*न्यायालय)?|case pending)\s*$',caseSensitive:false).hasMatch(stageText)) {
            data['disposal_status']='लंबित';
          } else if(RegExp(r':\s*case\s+disposed\s*$',caseSensitive:false).hasMatch(stageText)) {
            data['disposal_status']='अन्य निस्तारण';
          }
        }
        if (!_blank(get('conviction_source')) || !_blank(get('acquittal_source'))) {
          if(_blank(get('disposal_note')))data['disposal_note']=[
            if(!_blank(get('conviction_source'))) 'सजा विवरण: ${get('conviction_source')}',
            if(!_blank(get('acquittal_source'))) 'दोषमुक्ति विवरण: ${get('acquittal_source')}',
          ].join('\n');
          notes.add('सजा/दोषमुक्ति का विवरण मिला; पूरे मुकदमे का निस्तारण जाँचें।');
        }
        final remaining = get('remaining_witnesses');
        if (!_blank(remaining)) {
          final n = int.tryParse(_digits(remaining).replaceFirst(RegExp(r'\.0+$'), ''));
          if (n == null || n < 0) {
            extra.add('मूल शेष गवाह: $remaining');
            data['remaining_witnesses'] = '';
            notes.add('शेष गवाह की संख्या स्पष्ट नहीं।');
          } else {
            data['remaining_witnesses'] = '$n';
          }
        }
        final totalCount = int.tryParse(_digits(get('total_witness_source')));
        final examinedCount = int.tryParse(_digits(get('examined_witness_source')));
        final remainingCount = int.tryParse(get('remaining_witnesses'));
        if (totalCount != null && examinedCount != null &&
            (examinedCount > totalCount ||
             (remainingCount != null && examinedCount + remainingCount != totalCount))) {
          notes.add('गवाहों की कुल, परीक्षित और शेष संख्या का मिलान करें।');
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
        final orderedDates = [
          get('chargesheet_date'),get('cognizance_date'),get('charge_frame_date'),
        ].where((s)=>s.isNotEmpty).toList();
        if(orderedDates.asMap().entries.any((e)=>e.key>0&&e.value.compareTo(orderedDates[e.key-1])<0)){
          notes.add('आरोपपत्र, संज्ञान और आरोप तय तारीखों का क्रम जाँचें।');
        }
        final knownFields = <String>{
          for (final entry in data.entries)
            if (CaseModel.csvHeaders.contains(entry.key) && !_blank(entry.value.toString())) entry.key,
        };
        final accused = get('accused_source');
        final witnesses = get('witness_source');
        if (!_blank(accused)) {
          extra.add('अभियुक्त का मूल विवरण: $accused');
          if (_blank(get('parties'))) data['parties'] = 'अभियुक्त: $accused';
        }
        if (!_blank(witnesses)) {
          extra.add('समस्त गवाहों का मूल विवरण: $witnesses');
        }
        final people = <ImportedCasePerson>[
          ...ImportedCasePerson.parse(accused, witness: false),
          ...ImportedCasePerson.parse(witnesses, witness: true),
        ];
        final scheduled = ImportedCasePerson.parse(get('scheduled_witness_source'), witness: true);
        if (scheduled.isNotEmpty && get('next_date').isNotEmpty) {
          for (final person in scheduled) {
            final matching = people.where((p) => p.witness && p.identityKey == person.identityKey).toList();
            if (matching.length == 1) {
              final index = people.indexOf(matching.single);
              people[index] = matching.single.withTestimonyDate(get('next_date'));
            } else {
              notes.add('तलब गवाह का स्पष्ट मिलान नहीं मिला; मूल विवरण टिप्पणी में है।');
            }
          }
        }
        // An external sheet is not evidence of bail, summons, or disposal.
        if (!data.containsKey('custody_status')) data['custody_status'] = '';
        if (!data.containsKey('summon_status')) data['summon_status'] = '';
        if (!data.containsKey('case_stage')) data['case_stage'] = '';
        if (!data.containsKey('court_name')) data['court_name'] = '';
        if (!data.containsKey('disposal_status')) data['disposal_status'] = '';
        if (!_blank(get('parties'))) knownFields.add('parties');
        final remarks = get('remarks');
        data['remarks'] = [
          if (remarks.isNotEmpty) remarks,
          if (extra.isNotEmpty) 'मूल तालिका से:\n${extra.join('\n')}',
        ].join('\n\n');
        if (data['remarks'].toString().trim().isNotEmpty) knownFields.add('remarks');
        result.add(
          CaseImportRow(
            location,
            CaseModel.fromMap(data),
            List.unmodifiable(notes.toSet()),
            people: List.unmodifiable(people),
            sourceFields: Set.unmodifiable(knownFields),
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
