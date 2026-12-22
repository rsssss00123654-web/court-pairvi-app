import '../utils/universal_parser_labels.dart';
import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;

import '../models/case_model.dart';
import '../utils/constants.dart';
import '../utils/case_identity.dart';
import '../utils/legal_alias_parser.dart';
import '../utils/smart_parser_core.dart';
import 'case_import_people.dart';
import 'case_import_document.dart';
import 'cnr_case_import.dart';
import 'case_parser_learning.dart';

class CaseImportRow {
  const CaseImportRow(this.location, this.item, this.notes, {this.people = const [], this.sourceFields = const {}, this.targetCaseId, this.approvedPrevious = const {}, this.saveAsDraft = false, this.sourceTable = '', this.retainUnresolved = false, this.approvedSeparate, this.sourceEvidence = const {}});
  final String location;
  final CaseModel item;
  final List<String> notes;
  final List<ImportedCasePerson> people;
  final Set<String> sourceFields;
  final Map<String,String> sourceEvidence;
  final int? targetCaseId;
  final Map<String, Object?> approvedPrevious;
  final bool saveAsDraft;
  /// In-memory table scope, never an app or database column.
  final String sourceTable;
  final bool retainUnresolved;
  /// In-memory distinction approval, not a persisted column.
  final String? approvedSeparate;
  CaseImportRow withReview(CaseModel value, List<ImportedCasePerson> persons, Set<String> fields, {int? targetId, Map<String, Object?> approved = const {}, bool draft = false, bool? retain, String? separate}) => CaseImportRow(location, value, notes, people: persons, sourceFields: fields, targetCaseId: targetId, approvedPrevious: approved, saveAsDraft: draft, sourceTable: sourceTable, retainUnresolved: retain ?? retainUnresolved, approvedSeparate: separate, sourceEvidence: sourceEvidence);
}

/// A reviewed mapping for one sheet. Indexes are zero-based. A null field
/// leaves the original cell in remarks. No source data is persisted here.
class CaseImportMapping {
  const CaseImportMapping(this.headerRow, this.columns);
  final int headerRow;
  final Map<int,String?> columns;
}

class CaseImportPreview {
  const CaseImportPreview(this.rows, this.issues, {
    this.sourceSheets = const {}, this.sourceMerges = const {},
    this.mappings = const {},
  });
  final List<CaseImportRow> rows;
  final List<String> issues;
  final Map<String,List<List<String>>> sourceSheets;
  final Map<String,List<ImportCellMerge>> sourceMerges;
  final Map<String,CaseImportMapping> mappings;
}

/// Local, read-only conversion. Nothing is written until the user confirms.
class CaseSpreadsheetImport {
  static const maxBytes = 8 * 1024 * 1024;
  static const maxRows = 10000;
  static const maxColumns = 128;
  static const maxCellLength = 32000;

  static String _digits(String value) => SmartParserCore.digits(value);

  static String _header(String value) =>
      SmartParserCore.label(_digits(value))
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
    'thana': ['थाना', 'पुलिस स्टेशन', 'police station', 'PS', 'P.S.', 'अपराध पंजीकृत थाना', 'FIR Police Station', 'अभियोग पंजीकृत थाना', 'मु0अ0सं0 का थाना'],
    'mukadma_no': [
      'वाद सं0/एसटी नं0',
      'मुकदमा संख्या',
      'वाद संख्या',
      'केस संख्या',
      'एसटी नं0',
      'case no',
      'case number',
      'registration number', 'वाद सं0', 'वाद सं', 'ST No', 'एसटी संख्या', 'case registration number', 'court case no',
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
      'crime number', 'FIR no. and year', 'अपराध सं0 व वर्ष', 'अभियोग संख्या', 'मु0अ0सं0/वर्ष', 'अ0सं0', 'मु0 अ0 सं0', 'FIR', 'FIR No/Year',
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
    'case_stage': ['मुकदमे की अवस्था', 'वर्तमान स्थिति', 'स्थिति', 'मुकदमे की वर्तमान स्थिति', 'अभियोग की स्थिति', 'case stage', 'मा0न्या0 में वर्तमान स्थिति', 'मा0न्या0 में स्थिति', 'अभियोग की वर्तमान स्थिति', 'अभियोग की वर्तमान स्थिति (साक्ष्य/313 तहत /हाजिरी )'],
    'next_date': [
      'नियत अग्रिम तिथि',
      'अग्रिम तिथि',
      'अगली तारीख पेशी', 'अगली पेशी की तारीख', 'next date',
      'तारीख पेशी',
      'next hearing date',
      'hearing date', 'अग्रिम नियत तिथि', 'अगली नियत तारीख', 'next hearing',
    ],
    'prosecution_officer': [
      'पैरवी हेतु नामित अधिकारी का नाम व मो0 नं0',
      'पैरवीकार',
      'अभियोजन अधिकारी',
      'prosecution officer', 'अभियोजन अधिकारी / पैरोकार', 'पैरोकार का नाम',
    ],
    'cognizance_date': [
      'मा0 न्या0 में संज्ञान का दिनांक',
      'मा0 न्यायालय में संज्ञान लेने का दिनांक',
      'न्यायालय संज्ञान दिनांक',
      'संज्ञान दिनांक',
      'cognizance date', 'न्यायालय संज्ञान दिनांक',
    ],
    'charge_frame_date': [
      'चार्ज फ्रेम (आरोप तय) कराया गया दिनांक',
      'आरोप तय दिनांक',
      'मा0 न्यायालय में आरोप तय होने का दिनांक',
      'charge frame date', 'चार्ज फ्रेम दिनांक', 'चार्ज फ्रेम का दिनांक', 'न्यायालय आरोप तय दिनांक',
    ],
    'chargesheet_date': [
      'आरोपपत्र प्रेषित दिनांक',
      'आरोप पत्र प्रेषित का दिनांक', 'chargesheet date', 'charge sheet date', 'आरोपपत्र दिनांक',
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
    'accused_relationship_source': ['अभियुक्त का संबंध', 'accused relationship'],
    'accused_relative_source': ['अभियुक्त के पिता का नाम', 'अभियुक्त के पिता / संबंधी का नाम', 'accused father name'],
    'accused_residence_source': ['अभियुक्त का पता', 'अभियुक्त का निवास', 'accused address'],
    'accused_station_source': ['अभियुक्त का थाना', 'अभियुक्त के निवास का थाना', 'accused residence police station'],
    'accused_district_source': ['अभियुक्त का जनपद', 'accused district'],
    'accused_custody_source': ['अभियुक्त की जमानत / हिरासत स्थिति', 'अभियुक्त की स्थिति', 'accused custody status'],
    'witness_relationship_source': ['साक्षी का संबंध', 'गवाह का संबंध', 'witness relationship'],
    'witness_relative_source': ['साक्षी के पिता / संबंधी का नाम', 'गवाह के पिता का नाम', 'साक्षी के पिता का नाम', 'witness father name'],
    'witness_residence_source': ['साक्षी का पता', 'गवाह का पता', 'witness address'],
    'witness_station_source': ['साक्षी का थाना', 'गवाह का थाना', 'witness residence police station'],
    'witness_district_source': ['साक्षी का जनपद', 'गवाह का जनपद', 'witness district'],
    'accused_pno_source': ['अभियुक्त का PNO','अभियुक्त का पीएनओ','accused PNO'],
    'witness_pno_source': ['साक्षी का PNO','गवाह का PNO','साक्षी का पीएनओ','गवाह का पीएनओ','witness PNO'],
    'witness_phone_source': ['साक्षी का मोबाइल नंबर', 'गवाह का मोबाइल नंबर', 'witness phone'],
    'witness_role_source': ['साक्षी का क्रम / भूमिका', 'गवाह का पद', 'साक्षी का पद', 'witness role'],
    'witness_exam_source': ['साक्षी की परीक्षा की स्थिति', 'गवाह की परीक्षा की स्थिति', 'witness exam status'],
    'witness_summon_source': ['साक्षी के समन / वारंट की स्थिति', 'गवाह का समन', 'witness summons status'],
    'witness_testimony_date_source': ['गवाह की गवाही तारीख', 'साक्षी की गवाही तारीख', 'witness testimony date'],
    'chief_exam': ['मुख्य परीक्षा'],
    'cross_exam': ['प्रति परीक्षा'],
    're_exam': ['पुनः परीक्षा'],
    'next_action': ['अग्रिम कार्यवाही'],
    'cnr_no': ['CNR', 'CNR number', 'CNR नंबर'],
    'remarks': ['अन्य विवरण', 'टिप्पणी', 'पैरवी की टिप्पणी', 'remarks', 'additional information'],
    'priority': ['मुकदमे की प्राथमिकता', 'प्राथमिकता'],
    'priority_reason': ['प्राथमिकता का कारण'],
    'pending_since_date': ['लंबित अवधि की आधार तारीख'],
    'pairvi_done_date': ['पैरवी पूर्ण दिनांक'],
    'file_category': ['फाइल श्रेणी'],
    'suchna_tag': ['सूचना श्रेणी'],
    'summon_status': ['मुकदमे की समन / वारंट स्थिति'],
    'custody_status': ['मुकदमे की हिरासत स्थिति'],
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

  /// Explicit allowlist shared by automatic and manually reviewed mappings.
  static const fieldLabels = <String,String>{
    'thana':'थाना (FIR वाला)', 'crime_no':'अपराध संख्या (FIR)',
    'year':'अपराध वर्ष', 'mukadma_no':'वाद / मुकदमा संख्या', 'cnr_no':'CNR',
    'sections':'धारा', 'parties':'पक्षकार', 'court_name':'न्यायालय',
    'case_stage':'मुकदमे की अवस्था', 'next_date':'तारीख पेशी',
    'prosecution_officer':'पैरोकार', 'file_category':'फाइल श्रेणी',
    'summon_status':'मुकदमे की समन स्थिति', 'custody_status':'हिरासत स्थिति',
    'disposal_status':'निस्तारण स्थिति', 'disposal_note':'निस्तारण विवरण',
    'chargesheet_date':'आरोपपत्र दिनांक', 'cognizance_date':'संज्ञान दिनांक',
    'charge_frame_date':'आरोप तय दिनांक', 'chief_exam':'मुख्य परीक्षा',
    'cross_exam':'प्रति परीक्षा', 're_exam':'पुनः परीक्षा',
    'remaining_witnesses':'शेष गवाह', 'next_action':'अग्रिम कार्यवाही',
    'pairvi_done_date':'पैरवी पूर्ण दिनांक', 'suchna_tag':'सूचना श्रेणी',
    'priority':'प्राथमिकता', 'priority_reason':'प्राथमिकता कारण',
    'pending_since_date':'लंबित अवधि आधार दिनांक', 'remarks':'पैरवी की टिप्पणी',
    'accused_source':'अभियुक्तों के नाम / विवरण',
    'witness_source':'गवाहों के नाम / विवरण',
    'scheduled_witness_source':'नियत तारीख पर तलब गवाह',
    'total_witness_source':'कुल गवाह संख्या',
    'examined_witness_source':'परीक्षित गवाह संख्या',
    'police_report_source':'CS / FR / पुलिस रिपोर्ट',
    'conviction_source':'सजा विवरण', 'acquittal_source':'दोषमुक्ति विवरण',
    'accused_relationship_source':'अभियुक्त का संबंध',
    'accused_relative_source':'अभियुक्त के पिता का नाम',
    'accused_residence_source':'अभियुक्त का पता',
    'accused_station_source':'अभियुक्त का थाना',
    'accused_district_source':'अभियुक्त का जनपद',
    'accused_custody_source':'अभियुक्त की जमानत / हिरासत स्थिति',
    'witness_relationship_source':'साक्षी का संबंध',
    'witness_relative_source':'साक्षी के पिता / संबंधी का नाम',
    'witness_residence_source':'साक्षी का पता',
    'witness_station_source':'साक्षी का थाना',
    'witness_district_source':'साक्षी का जनपद',
    'accused_pno_source':'अभियुक्त का PNO',
    'witness_pno_source':'साक्षी का PNO',
    'witness_phone_source':'साक्षी का मोबाइल नंबर',
    'witness_role_source':'साक्षी का क्रम / भूमिका',
    'witness_exam_source':'साक्षी की परीक्षा की स्थिति',
    'witness_summon_source':'साक्षी के समन / वारंट की स्थिति',
    'witness_testimony_date_source':'गवाह की गवाही तारीख',
  };

  static String? detectColumn(String label) {
    final exact = _keys[_header(label)];
    if (exact != null) return exact;
    // Shared exact aliases are safe for explicitly identified roles, but
    // a generic father/address never establishes a spreadsheet person's role.
    final shared = UniversalParserLabels.caseFields[SmartParserCore.label(label)];
    return switch(shared ?? CaseParserLearning.field(label)) {
      'case_no' => 'mukadma_no', 'crime_no' => 'crime_no',
      'year' => 'year', 'cnr' => 'cnr_no', 'sections' => 'sections',
      'next_date' => 'next_date', 'chargesheet_date' => 'chargesheet_date',
      'court' => 'court_name', 'thana' => 'thana',
      'accused' => 'accused_source', 'witness' => 'witness_source',
      'cognizance_date' => 'cognizance_date', 'charge_date' => 'charge_frame_date',
      _ => null,
    };
  }

  static CaseImportPreview remap(CaseImportPreview preview,
      Map<String,CaseImportMapping> mappings) =>
      fromSheets(preview.sourceSheets, merges:preview.sourceMerges,mappings:mappings);

  static String _date(String raw) {
    if (_blank(raw)) return '';
    return SmartParserCore.isoDate(raw, shortYear: true) ?? '';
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
    final isZip=bytes.length>=4&&bytes[0]==0x50&&bytes[1]==0x4b;
    final merges = format == 'xlsx'||isZip ? CaseImportDocument.xlsxMerges(bytes) : const <String,List<ImportCellMerge>>{};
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
    return (set.contains('crime_no') && set.length >= 2) ||
        (set.contains('cnr_no') && set.length >= 2) ||
        (set.contains('mukadma_no') && set.contains('court_name') && set.length>=3);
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

  static ({int row,List<String> labels})? _detectHeader(List<List<String>> rows,int i) {
    final direct=rows[i];
    final directKeys=direct.map(detectColumn).toList();
    final directCount=directKeys.whereType<String>().toSet().length;
    // Combining two rows requires evidence that both rows contain labels.
    // A title alone or an ordinary data row must never eat the next record.
    if(i+1<rows.length && directCount>=1){
      final next=rows[i+1];
      final nextCount=next.map(detectColumn).whereType<String>().toSet().length;
      final combined=_combinedHeader(direct,next);
      final keys=combined.map(detectColumn).toList();
      if(nextCount>=2 && _headerCandidate(keys) &&
          keys.whereType<String>().toSet().length>directCount &&
          keys.whereType<String>().toSet().length>nextCount &&
          !direct.any((v)=>RegExp(r'^\s*\d+\s*/\s*\d{2,4}\s*$').hasMatch(v))){
        return (row:i+1,labels:combined);
      }
    }
    return _headerCandidate(directKeys)?(row:i,labels:direct):null;
  }

  static CaseImportPreview fromSheets(Map<String, List<List<String>>> sheets, {
    Map<String,List<ImportCellMerge>> merges = const {},
    Map<String,CaseImportMapping> mappings = const {},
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
          rows.any((r)=>r.length>maxColumns||r.any((v)=>v.length>maxCellLength))) {
        throw const FormatException('तालिका में बहुत अधिक जानकारी है।');
      }
      if (rows.every((r)=>r.every((v)=>v.trim().isEmpty))) continue;
      final manual=mappings[sheet.key];
      var headerIndex=-1;
      var headers=<String>[];
      if(manual!=null){
        if(manual.headerRow< -1||manual.headerRow>=rows.length ||
            manual.columns.entries.any((e)=>e.key<0||e.key>=maxColumns||
                (e.value!=null&&!fieldLabels.containsKey(e.value)))){
          issues.add('शीट $sheetIndex: कॉलम चयन अमान्य है।');
          continue;
        }
        headerIndex=manual.headerRow;
        headers=headerIndex<0 ? List.generate(rows.fold<int>(0,(n,r)=>r.length>n?r.length:n),(i)=>'कॉलम ${i+1}') : rows[headerIndex];
      }else{
        for(var i=0;i<rows.length;i++){
          final header=_detectHeader(rows,i);
          if(header==null)continue;
          headerIndex=header.row;
          headers=header.labels;
          break;
        }
      }
      if(headerIndex<0 && manual==null){
        issues.add('शीट $sheetIndex (${sheet.key}): शीर्षक नहीं मिला। कॉलम पहचान में स्वयं चुनें।');
        continue;
      }
      List<String?> keysFor(List<String> labels,{CaseImportMapping? override}) {
        final n=override==null?labels.length:override.columns.keys.fold<int>(
            labels.length,(n,k)=>k>=n?k+1:n);
        return List.generate(n,(c)=>override!=null&&override.columns.containsKey(c)
            ?override.columns[c] : c<labels.length?detectColumn(labels[c]):null);
      }
      var keys=keysFor(headers,override:manual);
      void applyMerges(int header,int end){
        final contextColumns=<int>{};
        for(var c=0;c<keys.length;c++){
          final key=keys[c];
          // Do not copy a potentially conflicting duplicate header.
          if(const {'thana','accused_source','court_name'}.contains(key) &&
              keys.where((v)=>v==key).length==1)contextColumns.add(c);
        }
        CaseImportDocument.fillMergedContext(rows,merges[sheet.key]??const [],
          headerRow:header,endRow:end,columns:contextColumns);
      }
      // Identify every independent table before filling any merged context.
      // A manual mapping applies to the first chosen table; later explicit
      // headers are mapped independently.
      final blocks=<({int start,int header,List<String> labels,List<String?> keys})>[
        (start:headerIndex,header:headerIndex,labels:headers,keys:keys),
      ];
      for(var i=headerIndex+1;i<rows.length;i++){
        final header=_detectHeader(rows,i);
        if(header==null)continue;
        blocks.add((start:i,header:header.row,labels:header.labels,keys:keysFor(header.labels)));
        i=header.row;
      }
      for(var blockIndex=0;blockIndex<blocks.length;blockIndex++){
        final block=blocks[blockIndex];
        headers=block.labels;
        keys=block.keys;
        final end=blockIndex+1<blocks.length?blocks[blockIndex+1].start:rows.length;
        applyMerges(block.header,end);
        for(var i=block.header+1;i<end;i++){
        final row = rows[i];
        if (row.every((v) => v.trim().isEmpty)) continue;

        if (row.take(3).any((v) => RegExp(r'^\s*(कुल योग|योग|कुल|total|grand total)\s*$', caseSensitive: false).hasMatch(v))) continue;
        final location = 'शीट $sheetIndex (${sheet.key}), पंक्ति ${i + 1}';
        final data = <String, dynamic>{};
        final notes = <String>[];
        final extra = <String>[];
        final origins=<String,String>{};
        final evidence = <String,String>{};
        final ambiguousEvidence = <String>{};
        final conflicts=<String>{};
        final districts=<String>{};
        for (var j = 0; j < row.length; j++) {
          final value = row[j].trim();
          if (value.isEmpty) continue;
          final key = j < keys.length ? keys[j] : null;
          final label = j < headers.length && headers[j].trim().isNotEmpty
              ? headers[j].replaceAll(RegExp(r'\s+'), ' ').trim()
              : 'कॉलम ${j + 1}';
          // District is retained in remarks, not an additional case column.
          final normalizedLabel=_header(label);
          if(const {'firdistrict','crimedistrict','अपराधकाजनपद','अपराधजनपद',
            'firजनपद','अभियोगकाजनपद','अपराधपंजीकृतजनपद','अपराधिकइतिहासजनपद',
            'सम्पूर्णआपराधिकइतिहासजनपद','जनपदवगैरकासम्पूर्णआपराधिकइतिहासजनपद'}.contains(normalizedLabel) ||
            (normalizedLabel=='district'&&headers.any((h)=>_header(h)=='ps')&&
             !headers.any((h)=>_header(h).contains('residence')))){
            if(!_blank(value))districts.add(value.replaceAll(RegExp(r'\s+'),' '));
          }
          if (key != null) {
            if (CaseParserLearning.field(label) != null && value.length <= 500) {
              if (evidence.containsKey(label) && evidence[label] != value) {
                ambiguousEvidence.add(label);
                evidence.remove(label);
              } else if (!ambiguousEvidence.contains(label)) { evidence[label] = value; }
            }
            if(conflicts.contains(key)){
              extra.add('$label: $value');
            }else if(!data.containsKey(key)||_blank(data[key].toString())){
              data[key]=value;
              origins[key]=label;
            }else if(!_blank(value)&&data[key]!=value){
              if(key=='remarks'){
                data[key]='${data[key]}\n$label: $value';
              }else{
                extra.add('${origins[key]}: ${data.remove(key)}');
                extra.add('$label: $value');
                conflicts.add(key);
                notes.add('कॉलम टकराव: ${fieldLabels[key]??key}; मूल मान टिप्पणी में हैं।');
              }
            }
            if (key.endsWith('_source') && key != 'accused_source' && key != 'witness_source') {
              extra.add('$label: $value');
            }
          } else if (_header(label) != 'id') {
            extra.add('$label: $value');
          }
        }
        String get(String key) => (data[key] ?? '').toString().trim();
        // Keep otherwise unmapped nonempty records for draft review. A
        // recognized totals-only sheet has no case header and is not activated.
        if(!['crime_no','cnr_no','mukadma_no','sections','accused_source','witness_source']
            .any((k)=>!_blank(get(k))) && conflicts.isEmpty){
          if(extra.isEmpty&&data.values.every((v)=>_blank(v.toString())))continue;
          notes.add('मुख्य पहचान उपलब्ध नहीं; मूल जानकारी ड्राफ्ट में रख सकते हैं।');
        }
        for(final district in districts)extra.add('${CaseIdentity.districtLabel}$district');
        if(districts.map(CaseIdentity.normalize).toSet().length>1){
          notes.add('FIR जनपद के अलग मान मिले; समीक्षा आवश्यक।');
        }
        if(conflicts.isNotEmpty){
          issues.add('$location: दोहराए हुए कॉलमों में अलग मान हैं; समीक्षा करें।');
        }
        var crime = _digits(get('crime_no'));
        var year = int.tryParse(_digits(get('year')).replaceFirst(RegExp(r'\.0+$'), ''));
        crime = crime.replaceFirst(RegExp(r'\.0+$'), '');
        final fir = RegExp(r'^(\d+)\s*/\s*(\d{2}|\d{4})$').firstMatch(crime);
        if (fir != null) {
          final suffix = int.parse(fir[2]!);
          final inferred = fir[2]!.length == 2
              ? (year != null && year >= 1900 && year <= 2100 &&
                    year % 100 == suffix ? year : suffix < 50 ? 2000 + suffix : null)
              : suffix;
          if (inferred == null || (!_blank(get('year')) && year == null) ||
              (year != null && year != inferred)) {
            issues.add('$location: अपराध वर्ष और अपराध संख्या का वर्ष अलग है।');
            extra.add('मूल अपराध वर्ष: ${get('year')}');
            notes.add('दो अलग अपराध वर्ष मिले; सही वर्ष भरें।');
            year=null;
          }else{
            year=inferred;
          }
          extra.add('मूल अपराध संख्या: $crime');
          crime = fir[1]!;
        }
        final validCnr = CnrCaseImport.normalizeCnr(get('cnr_no')) != null;
        final validCrime = SmartParserCore.caseNumber(crime) != null && !crime.contains('/') && !_blank(crime);
        final validYear = year != null && year >= 1900 && year <= 2100;
        if (!validCnr && !validCrime && !_blank(crime)) {
          issues.add('$location: अपराध संख्या स्पष्ट नहीं; मूल मान समीक्षा में है।');
        }
        if (!validCrime && !_blank(crime)) extra.add('मूल अपराध संख्या: $crime');
        if (!validYear && !_blank(get('year'))) extra.add('मूल अपराध वर्ष: ${get('year')}');
        data['crime_no'] = validCrime ? crime : '';
        data['year'] = validYear && !conflicts.contains('year') ? year : 0;
        if (!validCnr && (!validCrime || !validYear || _blank(get('thana')))) {
          notes.add('पहचान अधूरी है; सुरक्षित करने से पहले थाना, FIR/वर्ष या CNR भरें।');
        }
        if(_blank(get('thana')))data['thana']='';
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
          // The short stage heading does not designate a disposal field.
          // Preserve its unknown source wording as a review note instead.
          final stageText = _header(origins['case_stage']??'')==_header('वर्तमान स्थिति')
              ? '' : extra.where((v)=>v.startsWith('मूल मुकदमे की स्थिति:')).join(' ');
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
          if (raw.isNotEmpty && normalized.isEmpty && !_blank(raw)) {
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
        // Unknown categorical values must not turn into a different real status.
        final categories=<String,List<String>>{
          'custody_status':AppConstants.custodyOptions,
          'summon_status':AppConstants.caseSummonStatuses,
          'file_category':AppConstants.fileCategories,
          'priority':['high','normal','low'],
        };
        final priorityAlias=const {'उच्च':'high','सामान्य':'normal','कम':'low'}[get('priority')];
        if(priorityAlias!=null)data['priority']=priorityAlias;
        for(final entry in categories.entries){
          final raw=get(entry.key);
          if(raw.isNotEmpty&&!entry.value.contains(raw)){
            if(!_blank(raw))extra.add('${fieldLabels[entry.key]}: $raw');
            data[entry.key]='';
          }
        }
        final knownFields = <String>{
          for (final entry in data.entries)
            if (CaseModel.csvHeaders.contains(entry.key) && !_blank(entry.value.toString())) entry.key,
        };
        final accused = get('accused_source');
        final witnesses = get('witness_source');
        final people = <ImportedCasePerson>[
          ...ImportedCasePerson.parse(accused, witness: false),
          ...ImportedCasePerson.parse(witnesses, witness: true),
        ];
        // For several people, separately exported fields must have explicit,
        // consecutive person numbers. Otherwise leave the source in remarks.
        for(final isWitness in [false,true]){
          final indexes=[for(var p=0;p<people.length;p++)if(people[p].witness==isWitness)p];
          final prefix=isWitness?'witness':'accused';
          String value(String field,int person){
            final source=get('${prefix}_${field}_source');
            if(_blank(source))return '';
            final values=ImportedCasePerson.alignedValues(source,indexes.length);
            if(values==null){
              notes.add('व्यक्ति के अलग कॉलम का क्रम स्पष्ट नहीं; मूल विवरण टिप्पणी में है।');
              return '';
            }
            return values[person];
          }
          for(var p=0;p<indexes.length;p++){
            final pos=indexes[p];
            final old=people[pos];
            final pno=value('pno',p);
            final phone=isWitness?value('phone',p):'';
            final externalPno=ImportedCasePerson.normalizedPno(pno);
            final inName=LegalAliasParser.pno(old.name);
            if(pno.isNotEmpty && externalPno==null) {
              notes.add('अलग PNO कॉलम का मान अमान्य है; मूल विवरण टिप्पणी में है।');
            } else if(inName!=null && externalPno!=null && inName!=externalPno) {
              notes.add('एक व्यक्ति के दो अलग PNO मिले; पुष्टि से पहले PNO खाली है।');
            }
            final externalPhone=ImportedCasePerson.normalizedPhone(phone);
            if(phone.isNotEmpty&&externalPhone==null) {
              notes.add('अलग मोबाइल कॉलम का मान अमान्य है; मूल विवरण टिप्पणी में है।');
            } else if(old.phone.isNotEmpty&&externalPhone!=null&&old.phone!=externalPhone) {
              notes.add('एक व्यक्ति के दो अलग मोबाइल नंबर मिले; पुष्टि से पहले मोबाइल खाली है।');
            }
            people[pos]=old.withSeparateFields(
              relationship:value('relationship',p),relativeName:value('relative',p),
              residence:value('residence',p),policeStation:value('station',p),
              district:value('district',p),
              phone:phone,pno:pno,
              role:isWitness?value('role',p):'',
              exam:isWitness?value('exam',p):'',
              summon:isWitness?value('summon',p):'',
              custody:isWitness?'':value('custody',p),
              testimonyDate:isWitness?_date(value('testimony_date',p)):'',
            );
          }
        }
        if (accused.isNotEmpty) {
          extra.add('अभियुक्त का मूल विवरण: $accused');
          if (_blank(get('parties')) && people.any((p)=>!p.witness)) data['parties']='अभियुक्त: ${people.where((p)=>!p.witness).map((p)=>p.name).join(', ')}';
        }
        if (witnesses.isNotEmpty) {
          extra.add('समस्त गवाहों का मूल विवरण: $witnesses');
        }
        final scheduled = ImportedCasePerson.parse(get('scheduled_witness_source'), witness: true);
        if (scheduled.isNotEmpty && get('next_date').isNotEmpty) {
          for (final person in scheduled) {
            final matching = people.where((p) => p.witness && p.identityKey == person.identityKey).toList();
            if (matching.length == 1 && matching.single.testimonyDate.isEmpty) {
              final index = people.indexOf(matching.single);
              people[index] = matching.single.withTestimonyDate(get('next_date'),linked:true);
            } else {
              notes.add('तलब गवाह का स्पष्ट मिलान नहीं मिला; मूल विवरण टिप्पणी में है।');
            }
          }
        }
        // An external sheet is not evidence of bail, summons, or disposal.
        if (!data.containsKey('custody_status')) data['custody_status'] = '';
        if (!data.containsKey('summon_status')) data['summon_status'] = '';
        if (!data.containsKey('case_stage')) data['case_stage'] = '';
        if (_blank(get('court_name'))) data['court_name'] = '';
        if (!data.containsKey('file_category')) data['file_category'] = '';
        if (_blank(get('case_stage'))) data['case_stage'] = '';
        if (const {'high','low'}.contains(get('priority')) && _blank(get('priority_reason'))) {
          extra.add('मूल प्राथमिकता: ${get('priority')}');
          data['priority'] = 'normal';
          knownFields.remove('priority');
          notes.add('प्राथमिकता का कारण उपलब्ध नहीं; समीक्षा करें।');
        }
        if (_blank(get('disposal_status'))) data['disposal_status'] = '';
        if (_blank(get('remaining_witnesses'))) data['remaining_witnesses'] = '';
        // Only the original parties column may update an existing case caption.
        final remarks = get('remarks');
        data['remarks'] = [
          if (remarks.isNotEmpty) remarks,
          if (extra.isNotEmpty) 'मूल तालिका से:\n${extra.join('\n')}',
        ].join('\n\n');
        if (data['remarks'].toString().trim().isNotEmpty) knownFields.add('remarks');
        knownFields.removeAll(conflicts.where((k)=>k!='remarks'));
        if(data['year']==0)knownFields.remove('year');
        result.add(
          CaseImportRow(
            location,
            CaseModel.fromMap(data),
            List.unmodifiable(notes.toSet()),
            people: List.unmodifiable(people),
            sourceFields: Set.unmodifiable(knownFields),
            sourceTable: '$sheetIndex:$blockIndex',
            sourceEvidence: Map.unmodifiable(evidence),
          ),
        );
        }
      }
    }
    return CaseImportPreview(
      List.unmodifiable(result),
      List.unmodifiable(issues),
      sourceSheets: sheets,
      sourceMerges: merges,
      mappings: Map.unmodifiable(mappings),
    );
  }
}
