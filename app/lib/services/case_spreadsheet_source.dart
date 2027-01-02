part of 'case_spreadsheet_import.dart';

abstract final class _CaseSpreadsheetSource {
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
    if (bytes.isEmpty || bytes.length > CaseSpreadsheetImport.maxBytes) {
      throw const FormatException('फ़ाइल खाली है या 8 MB से बड़ी है।');
    }
    final format = extension.toLowerCase();
    if (format == 'csv') {
      var text = _decodeCsvText(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      final rows = BoundedCsv.rows(text, delimiter: _csvSeparator(text),
          maxRows: CaseSpreadsheetImport.maxRows,
          maxColumns: CaseSpreadsheetImport.maxColumns,
          // One encoding-prefix character is removed before semantic limits.
          maxCellLength: CaseSpreadsheetImport.maxCellLength + 1);
      return CaseSpreadsheetImport.fromSheets({'CSV': RegisterCsvCodec.decodeRows(rows)});
    }
    if (format == 'docx') {
      final tables = CaseImportDocument.wordTables(bytes);
      return CaseSpreadsheetImport.fromSheets(tables.sheets, merges: tables.merges);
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
      if (sheet.maxColumns > CaseSpreadsheetImport.maxColumns ||
          sheet.maxRows > CaseSpreadsheetImport.maxRows ||
          count + sheet.maxRows > CaseSpreadsheetImport.maxRows) {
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
    return CaseSpreadsheetImport.fromSheets(sheets, merges: merges);
  }

  static String _decodeCsvText(List<int> bytes) {
    if (bytes.length >= 2 &&
        ((bytes[0] == 255 && bytes[1] == 254) || (bytes[0] == 254 && bytes[1] == 255))) {
      if (bytes.length.isOdd) throw const FormatException('UTF-16 CSV अधूरी है।');
      final little = bytes[0] == 255;
      final text = StringBuffer();
      for (var i = 2; i < bytes.length; i += 2) {
        text.writeCharCode(little ? bytes[i] | (bytes[i+1] << 8) : (bytes[i] << 8) | bytes[i+1]);
      }
      return text.toString();
    }
    return utf8.decode(bytes);
  }

  static String _csvSeparator(String text) {
    final scores = <String, int>{',': 0, ';': 0, '\t': 0};
    var quoted = false;
    var lines = 0;
    for (var i = 0; i < text.length && i < 65536 && lines < 30; i++) {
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

}
