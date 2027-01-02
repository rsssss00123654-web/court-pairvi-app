import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/pending_summons_row.dart';
import 'constants.dart';
import 'pdf_typography.dart';
import 'officer_report_pdf.dart';

class PendingSummonsPdf {
  /// PDF table rows cannot split across pages. Keep the same serial on the
  /// first row and preserve long names/party lists through continuation rows.
  static List<List<String>> tableRows(List<PendingSummonsRow> rows) {
    final result = <List<String>>[];
    for (var i = 0; i < rows.length; i++) {
      final cells = rows[i].cells(i + 1);
      final parts = cells.map((cell) =>
          OfficerReportPdf.splitCell(cell, maxClusters: 60)).toList();
      var count = 1;
      for (final part in parts) {
        if (part.length > count) count = part.length;
      }
      for (var row = 0; row < count; row++) {
        result.add([for (final part in parts)
          row < part.length ? part[row] : '']);
      }
    }
    return result;
  }

  static Future<Uint8List> build(String station, String date,
      List<PendingSummonsRow> rows) async {
    if (station.trim().isEmpty || rows.isEmpty ||
        rows.any((r) => r.thana != station || r.nextDate != date)) {
      throw ArgumentError('एक थाना और एक अग्रिम तिथि आवश्यक है।');
    }
    final typography = await PdfTypography.load();
    try {
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(22),
        maxPages: 500,
        header: (context) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          typography.text('लंबित साक्षी समन तामील सूची', fontSize: 16, bold: true),
          pw.SizedBox(height: 3),
          typography.text('थाना: $station   |   नियत दिनांक: ${AppConstants.formatDisplayDate(date)}   |   कुल साक्षी: ${rows.length}', fontSize: 11),
          pw.SizedBox(height: 8),
        ]),
        footer: (context) => pw.Align(alignment: pw.Alignment.centerRight,
            child: typography.text('${context.pageNumber} / ${context.pagesCount}', fontSize: 9)),
        build: (_) => [
          typography.table(
            headers: PendingSummonsRow.headers,
            rows: tableRows(rows),
            headerFontSize: 10,
            headerBackground: PdfColors.grey200,
            fontSize: 10,
            horizontalPadding: 5,
            verticalPadding: 5,
            columnFlex: const [0.55, 1.05, 1.2, 1.5, 1.25, 1.45, 1.15, 1],
          ),
          pw.SizedBox(height: 10),
          typography.text('कृपया उपरोक्त साक्षियों के लंबित समनों की तामील कराकर नियत तिथि से पूर्व अवगत कराना सुनिश्चित करें।', fontSize: 11),
        ],
      ));
      return await doc.save();
    } finally {
      typography.dispose();
    }
  }
}
