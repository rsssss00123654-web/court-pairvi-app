import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_text_shaper/pdf_text_shaper.dart';

/// Loads the app's licensed Unicode fonts and applies HarfBuzz shaping to
/// every PDF text run. A font-only ThemeData is not enough for Devanagari:
/// vowel-sign reordering and conjunct formation require OpenType shaping.
final class PdfTypography {
  PdfTypography._({required this.regularFont, required this.boldFont});

  final ShapedFont regularFont;
  final ShapedFont boldFont;
  bool _disposed = false;

  static Future<PdfTypography> load() async {
    final regularData = await rootBundle.load('assets/fonts/Hind-Regular.ttf');
    final regularBytes = regularData.buffer.asUint8List(
      regularData.offsetInBytes,
      regularData.lengthInBytes,
    );
    final regular = ShapedFont.fromBytes(
      regularBytes,
      name: 'Hind Regular',
    );

    try {
      final boldData = await rootBundle.load('assets/fonts/Hind-SemiBold.ttf');
      final boldBytes = boldData.buffer.asUint8List(
        boldData.offsetInBytes,
        boldData.lengthInBytes,
      );
      final bold = ShapedFont.fromBytes(
        boldBytes,
        name: 'Hind SemiBold',
      );
      return PdfTypography._(regularFont: regular, boldFont: bold);
    } catch (_) {
      regular.dispose();
      rethrow;
    }
  }

  pw.Widget text(
    String value, {
    double fontSize = 10,
    bool bold = false,
    PdfColor color = PdfColors.black,
    double lineHeight = 1.2,
    ShapedTextAlign align = ShapedTextAlign.start,
    int? maxLines,
  }) {
    _ensureAlive();
    return ShapedText(
      value,
      language: 'hi',
      maxLines: maxLines,
      style: ShapedTextStyle(
        font: bold ? boldFont : regularFont,
        fontSize: fontSize,
        color: color,
        lineHeight: lineHeight,
        align: align,
        preserveUnicodeText: true,
      ),
    );
  }

  /// Builds a page-spanning table with HarfBuzz-shaped text in every cell.
  /// The first row is repeated as the header on subsequent PDF pages.
  pw.Widget table({
    required List<String> headers,
    required List<List<String>> rows,
    List<double>? columnFlex,
    double fontSize = 8,
    double headerFontSize = 8,
    double horizontalPadding = 3,
    double verticalPadding = 4,
    PdfColor borderColor = PdfColors.black,
    double borderWidth = 0.6,
    PdfColor? headerBackground,
    PdfColor headerTextColor = PdfColors.black,
    PdfColor textColor = PdfColors.black,
    ShapedTextAlign headerAlign = ShapedTextAlign.center,
    ShapedTextAlign cellAlign = ShapedTextAlign.start,
  }) {
    _ensureAlive();
    if (headers.isEmpty) {
      throw ArgumentError('PDF table must contain at least one header.');
    }
    if (rows.any((row) => row.length != headers.length)) {
      throw ArgumentError('Every PDF table row must match the header count.');
    }
    if (columnFlex != null &&
        (columnFlex.length != headers.length ||
            columnFlex.any((value) => !value.isFinite || value <= 0))) {
      throw ArgumentError('PDF table column weights must be positive and match headers.');
    }

    final values = <List<String>>[headers, ...rows];
    final widths = <int, pw.TableColumnWidth>{
      for (var i = 0; i < headers.length; i++)
        i: pw.FlexColumnWidth(columnFlex?[i] ?? 1),
    };

    return pw.Table(
      columnWidths: widths,
      border: pw.TableBorder.all(color: borderColor, width: borderWidth),
      children: [
        for (var rowIndex = 0; rowIndex < values.length; rowIndex++)
          _buildTableRow(
            values[rowIndex],
            isHeader: rowIndex == 0,
            fontSize: rowIndex == 0 ? headerFontSize : fontSize,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            headerBackground: headerBackground,
            headerTextColor: headerTextColor,
            textColor: textColor,
            headerAlign: headerAlign,
            cellAlign: cellAlign,
          ),
      ],
    );
  }

  pw.TableRow _buildTableRow(
    List<String> values, {
    required bool isHeader,
    required double fontSize,
    required double horizontalPadding,
    required double verticalPadding,
    required PdfColor? headerBackground,
    required PdfColor headerTextColor,
    required PdfColor textColor,
    required ShapedTextAlign headerAlign,
    required ShapedTextAlign cellAlign,
  }) {
    return pw.TableRow(
      repeat: isHeader,
      decoration: isHeader && headerBackground != null
          ? pw.BoxDecoration(color: headerBackground)
          : null,
      children: [
        for (final value in values)
          pw.Container(
            alignment: isHeader ? pw.Alignment.center : pw.Alignment.centerLeft,
            padding: pw.EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: verticalPadding,
            ),
            child: text(
              value,
              fontSize: fontSize,
              bold: isHeader,
              color: isHeader ? headerTextColor : textColor,
              lineHeight: 1.18,
              align: isHeader ? headerAlign : cellAlign,
            ),
          ),
      ],
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    regularFont.dispose();
    if (!identical(regularFont, boldFont)) {
      boldFont.dispose();
    }
  }

  void _ensureAlive() {
    if (_disposed) {
      throw StateError('PDF typography has already been disposed.');
    }
  }
}
