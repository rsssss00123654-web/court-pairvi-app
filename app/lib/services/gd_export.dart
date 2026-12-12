import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../utils/gd_text_builder.dart';
import '../utils/pdf_typography.dart';

/// Explicit exports of the frozen report body. These operations never save a
/// report, change its entered status or invoke any OCR/AI provider.
class GdExport {
  static const maxBodyChars = GdTextBuilder.maxBodyChars;
  static const maxPdfLines = 10000;

  static void _validateBody(String bodyText) {
    if (bodyText.trim().isEmpty) {
      throw const FormatException('GD रिपोर्ट का पाठ खाली है।');
    }
    if (bodyText.length > maxBodyChars) {
      throw const FormatException('GD रिपोर्ट 2,00,000 अक्षरों तक रखें।');
    }
  }

  /// Plain black prose on white A4, with no automatic body heading, table,
  /// serial number, date, footer or GD number. A heading is opt-in only.
  static Future<Uint8List> pdf(String bodyText, {String? heading}) async {
    _validateBody(bodyText);
    if (heading != null && heading.length > 300) {
      throw const FormatException('PDF का शीर्षक 300 अक्षरों तक रखें।');
    }
    final lines = RegExp(r'\r\n|\r|\n').allMatches(bodyText).length + 1;
    if (lines > maxPdfLines) {
      throw const FormatException(
        'PDF के लिए रिपोर्ट में 10,000 से अधिक पंक्तियाँ न रखें।',
      );
    }
    final typography = await PdfTypography.load();
    try {
      final document = pw.Document(title: heading);
      document.addPage(
        pw.MultiPage(
          pageTheme: pw.PageTheme(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(36),
            buildBackground: (_) => pw.FullPage(
              ignoreMargins: true,
              child: pw.Container(color: PdfColors.white),
            ),
          ),
          maxPages: 400,
          build: (_) => [
            if (heading != null && heading.isNotEmpty) ...[
              typography.text(heading, fontSize: 14, bold: true),
              pw.SizedBox(height: 12),
            ],
            // ShapedText already spans pages and wraps oversized words at Unicode
            // grapheme boundaries. Do not slice Devanagari by code units or add
            // artificial record headers while paginating the canonical body.
            typography.text(
              bodyText.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
              fontSize: 12,
              lineHeight: 1.25,
            ),
          ],
        ),
      );
      return await document.save();
    } finally {
      typography.dispose();
    }
  }

  static Future<void> sharePdf(
    String bodyText, {
    String fileName = 'gd-report.pdf',
    String? heading,
  }) async {
    if (fileName.isEmpty ||
        fileName.length > 120 ||
        RegExp(r'[/\\\x00]').hasMatch(fileName) ||
        !fileName.toLowerCase().endsWith('.pdf')) {
      throw const FormatException('PDF का फ़ाइल नाम अमान्य है।');
    }
    await Printing.sharePdf(
      bytes: await pdf(bodyText, heading: heading),
      filename: fileName,
    );
  }

  static Future<void> printPdf(String bodyText, {String? heading}) async {
    final bytes = await pdf(bodyText, heading: heading);
    await Printing.layoutPdf(
      name: 'gd-report.pdf',
      format: PdfPageFormat.a4,
      dynamicLayout: false,
      onLayout: (_) async => bytes,
    );
  }

  /// Clipboard receives the exact frozen report body, including its spacing.
  static Future<void> copyText(String bodyText) async {
    _validateBody(bodyText);
    await Clipboard.setData(ClipboardData(text: bodyText));
  }
}
