import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/officer_report_columns.dart';
import 'pdf_typography.dart';

class OfficerReportBand {
  const OfficerReportBand(this.columns, this.widths);
  final List<OfficerReportColumn> columns;
  final List<double> widths;

  List<String> get headers => columns.map((c) => c.label).toList();

  List<String> values(OfficerReportRecord record, int index) =>
      columns.map((c) => record.value(c, index)).toList();

  /// Table rows cannot span pages. Use bounded continuation rows.
  List<List<String>> rows(OfficerReportRecord record, int index) {
    final valuesForCase = values(record, index);
    final parts = [
      for (var i = 0; i < columns.length; i++)
        OfficerReportPdf.splitCell(valuesForCase[i],
          maxClusters: math.max(40, ((widths[i] - 10) / 13).floor() * 10)),
    ];
    final count = parts.fold<int>(1, (n, p) => math.max(n, p.length));
    return List.generate(count, (row) => [
      for (final p in parts) row < p.length ? p[row] : '',
    ]);
  }
}

class OfficerReportPdf {
  static const margin = 24.0;

  static PdfPageFormat pageFormat(int count) =>
      count > 4 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;

  static List<OfficerReportBand> bands(Set<OfficerReportColumn> selected) {
    final columns = OfficerReportColumns.ordered(selected);
    if (columns.isEmpty) throw ArgumentError('No report columns selected.');
    final format = pageFormat(columns.length);
    final available = format.width - 2 * margin;
    final limit = columns.length > 4 ? 6 : 4;
    final result = <OfficerReportBand>[];
    for (var start = 0; start < columns.length; start += limit) {
      final group = columns.sublist(start, math.min(start + limit, columns.length));
      const minimum = 90.0;
      final extra = available - minimum * group.length;
      final totalWeight = group.fold<double>(0, (sum, c) => sum + c.weight);
      result.add(OfficerReportBand(group, [
        for (final c in group) minimum + extra * c.weight / totalWeight,
      ]));
    }
    return result;
  }

  /// Preserve Unicode graphemes and every character, preferring whitespace.
  static List<String> splitCell(String text, {required int maxClusters}) {
    if (maxClusters < 1) throw ArgumentError.value(maxClusters);
    if (text.isEmpty) return [''];
    final clusters = text.characters.toList();
    final result = <String>[];
    var start = 0;
    while (start < clusters.length) {
      var end = start;
      var breaks = 0;
      var whitespace = -1;
      while (end < clusters.length && end - start < maxClusters) {
        final cluster = clusters[end];
        if (cluster.contains('\n') || cluster.contains('\r')) {
          if (++breaks > 8) break;
        }
        end++;
        if (cluster.trim().isEmpty) whitespace = end;
      }
      if (end < clusters.length && whitespace > start &&
          whitespace - start >= (end - start) ~/ 2) {
        end = whitespace;
      }
      result.add(clusters.sublist(start, end).join());
      start = end;
    }
    return result;
  }

  static Future<Uint8List> build({
    required List<OfficerReportRecord> records,
    required Set<OfficerReportColumn> columns,
    required String reportDate,
    String title = 'अधिकारी सूचना प्रारूप',
  }) async {
    if (records.isEmpty) throw ArgumentError('No report cases selected.');
    final layout = bands(columns);
    final format = pageFormat(columns.length);
    final typography = await PdfTypography.load();
    try {
      final doc = pw.Document();
      pw.Widget table(OfficerReportBand band, List<List<String>> rows) =>
          typography.table(
            headers: band.headers,
            rows: rows,
            columnFlex: band.widths,
            fontSize: 10,
            headerFontSize: 10,
            horizontalPadding: 4,
            verticalPadding: 5,
            headerBackground: PdfColors.grey200,
            borderColor: PdfColors.grey700,
            borderWidth: 0.5,
          );

      final allRows = [
        for (var i = 0; i < records.length; i++)
          [for (final band in layout) band.rows(records[i], i)],
      ];
      final simple = layout.length == 1 &&
          allRows.every((caseRows) => caseRows.single.length == 1);
      pw.Widget heading(String? recordLabel) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          typography.text(title, fontSize: 14, bold: true),
          typography.text('रिपोर्ट दिनांक: $reportDate', fontSize: 10),
          if (recordLabel != null) typography.text(recordLabel, fontSize: 10),
          pw.SizedBox(height: 8),
        ],
      );

      if (simple) {
        doc.addPage(pw.MultiPage(
          pageFormat: format,
          margin: const pw.EdgeInsets.all(margin),
          maxPages: math.max(20, records.length + 2),
          header: (_) => heading(null),
          build: (_) => [
            table(layout.single, [
              for (final caseRows in allRows) caseRows.single.single,
            ]),
          ],
        ));
      } else {
        // Keep wide/long records together, using only a layout ordinal.
        for (var i = 0; i < records.length; i++) {
          final caseRows = allRows[i];
          final maxPages = math.max(20,
              caseRows.fold<int>(0, (n, rows) => n + rows.length) + layout.length + 2);
          doc.addPage(pw.MultiPage(
            pageFormat: format,
            margin: const pw.EdgeInsets.all(margin),
            maxPages: maxPages,
            header: (_) => heading('रिकॉर्ड ${i + 1} / ${records.length}'),
            build: (_) => [
              for (var b = 0; b < layout.length; b++) ...[
                if (b > 0) pw.SizedBox(height: 12),
                table(layout[b], caseRows[b]),
              ],
            ],
          ));
        }
      }
      return await doc.save();
    } finally {
      typography.dispose();
    }
  }
}
