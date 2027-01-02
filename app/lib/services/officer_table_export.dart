import 'dart:convert';
import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;
import '../models/officer_report_columns.dart';
import '../utils/register_csv_codec.dart';

/// All report formats share the explicit column allowlist and data extraction.
class OfficerTableExport {
  static List<List<String>> rows(List<OfficerReportRecord> records,
      Set<OfficerReportColumn> columns) {
    if(records.isEmpty||columns.isEmpty)throw ArgumentError('Select records and columns.');
    final ordered=OfficerReportColumns.ordered(columns);
    return [
      ordered.map((c)=>c.label).toList(),
      for(var i=0;i<records.length;i++)
        ordered.map((c)=>records[i].value(c,i)).toList(),
    ];
  }

  static String safeCsvValue(String value) => RegisterCsvCodec.spreadsheetValue(value);

  static List<int> csv(List<OfficerReportRecord> records,Set<OfficerReportColumn> columns) =>
      utf8.encode('\uFEFF${const ListToCsvConverter().convert(
          rows(records,columns).map((r)=>r.map(safeCsvValue).toList()).toList())}');

  static List<int> xlsx(List<OfficerReportRecord> records,Set<OfficerReportColumn> columns) {
    final workbook=excel.Excel.createExcel();
    final sheet=workbook['Sheet1'];
    for(final row in rows(records,columns)){
      // Always text: preserves leading zeroes and prevents formula execution.
      sheet.appendRow(row.map(excel.TextCellValue.new).toList());
    }
    final bytes=workbook.save();
    if(bytes==null||bytes.isEmpty)throw StateError('Excel export failed.');
    return bytes;
  }
}
