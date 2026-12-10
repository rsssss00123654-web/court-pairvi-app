import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/pending_summons_row.dart';
import 'constants.dart';

class PendingSummonsPdf {
  static Future<Uint8List> build(String station, String date,
      List<PendingSummonsRow> rows) async {
    if (station.trim().isEmpty || rows.isEmpty ||
        rows.any((r) => r.thana != station || r.nextDate != date)) {
      throw ArgumentError('एक थाना और एक अग्रिम तिथि आवश्यक है।');
    }
    // Reuse fonts already bundled for the officer report; never download fonts.
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Hind-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Hind-SemiBold.ttf'));
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(22),
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      maxPages: 500,
      header: (context) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('लंबित साक्षी समन तामील सूची', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 3),
        pw.Text('थाना: $station   |   नियत दिनांक: ${AppConstants.formatDisplayDate(date)}   |   कुल साक्षी: ${rows.length}', style: const pw.TextStyle(fontSize: 11)),
        pw.SizedBox(height: 8),
      ]),
      footer: (context) => pw.Align(alignment: pw.Alignment.centerRight,
          child: pw.Text('${context.pageNumber} / ${context.pagesCount}', style: const pw.TextStyle(fontSize: 9))),
      build: (_) => [
        pw.TableHelper.fromTextArray(
          headers: PendingSummonsRow.headers,
          data: List.generate(rows.length, (i) => rows[i].cells(i + 1)),
          headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          cellStyle: const pw.TextStyle(fontSize: 10),
          cellPadding: const pw.EdgeInsets.all(5),
          columnWidths: const {
            0: pw.FlexColumnWidth(0.55), 1: pw.FlexColumnWidth(1.05),
            2: pw.FlexColumnWidth(1.2), 3: pw.FlexColumnWidth(1.5),
            4: pw.FlexColumnWidth(1.25), 5: pw.FlexColumnWidth(1.45),
            6: pw.FlexColumnWidth(1.15), 7: pw.FlexColumnWidth(1),
          },
        ),
        pw.SizedBox(height: 10),
        pw.Text('कृपया उपरोक्त साक्षियों के लंबित समनों की तामील कराकर नियत तिथि से पूर्व अवगत कराना सुनिश्चित करें।', style: const pw.TextStyle(fontSize: 11)),
      ],
    ));
    return doc.save();
  }
}
