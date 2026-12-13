import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models/dak_record.dart';
import '../utils/constants.dart';
import '../utils/pdf_typography.dart';

/// Explicit user exports use the existing Hindi shaping and share services.
/// CSV is UTF-8 with a BOM for Excel; imported text is never a spreadsheet formula.
class DakExportService {
  static String spreadsheetCell(String value) {
    if (RegExp(r'^\s*[=+@\-]').hasMatch(value) ||
        value.startsWith('\t') ||
        value.startsWith('\r') ||
        value.startsWith('\n')) {
      return "'$value";
    }
    return value;
  }

  static String csv(List<DakRecord> records) {
    final keys = DakRecord.fieldLabels.keys.toList(growable: false);
    final rows = <List<String>>[
      [
        'डाक क्रमांक',
        'प्राप्ति तिथि',
        'श्रेणी',
        'स्थिति',
        'पेशी / नियत तिथि',
        'जुड़ा केस क्रमांक',
        ...keys.map((key) => DakRecord.fieldLabels[key]!),
        'टिप्पणी',
        'सूचना',
      ],
      for (final item in records)
        [
          item.serialNumber,
          item.receivedDate,
          item.category.label,
          item.status.label,
          item.effectiveDueDate,
          item.caseId?.toString() ?? '',
          ...keys.map(item.value),
          item.notes,
          item.informationText,
        ].map(spreadsheetCell).toList(),
    ];
    return '\uFEFF${const ListToCsvConverter().convert(rows)}';
  }

  static Future<void> shareCsv(List<DakRecord> records) async {
    final bytes = Uint8List.fromList(utf8.encode(csv(records)));
    await Share.shareXFiles(
      [
        XFile.fromData(
          bytes,
          mimeType: 'text/csv',
          name: 'dak_register_${AppConstants.todayYmd()}.csv',
        ),
      ],
      fileNameOverrides: ['dak_register_${AppConstants.todayYmd()}.csv'],
      subject: 'डाक रजिस्टर',
    );
  }

  static Future<Uint8List> pdf(List<DakRecord> records) async {
    final typography = await PdfTypography.load();
    try {
      final document = pw.Document();
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          maxPages: 1000,
          margin: const pw.EdgeInsets.all(28),
          header: (_) => typography.text(
            'कोर्ट पैरवी — डाक रजिस्टर',
            fontSize: 16,
            bold: true,
          ),
          build: (_) => [
            typography.text(
              'रिपोर्ट तिथि: ${AppConstants.formatDisplayDate(AppConstants.todayYmd())}   कुल डाक: ${records.length}',
            ),
            pw.SizedBox(height: 12),
            for (final item in records) ...[
              typography.text(
                '${item.serialNumber} • ${item.category.label}',
                bold: true,
                fontSize: 12,
              ),
              typography.text(
                'प्राप्ति: ${AppConstants.formatDisplayDate(item.receivedDate)}   स्थिति: ${item.status.label}',
              ),
              if (item.effectiveDueDate.isNotEmpty)
                typography.text(
                  'पेशी / नियत तिथि: ${AppConstants.formatDisplayDate(item.effectiveDueDate)}',
                ),
              if (item.caseId != null)
                typography.text('जुड़ा केस क्रमांक: ${item.caseId}'),
              for (final key in item.category.fieldKeys.where(
                (key) => key != 'next_date' && item.value(key).isNotEmpty,
              ))
                ..._lines(
                  typography,
                  '${DakRecord.fieldLabels[key]}: ${item.value(key)}',
                ),
              if (item.informationText.trim().isNotEmpty)
                ..._lines(typography, 'सूचना: ${item.informationText}'),
              if (item.notes.isNotEmpty)
                ..._lines(typography, 'टिप्पणी: ${item.notes}'),
              pw.SizedBox(height: 12),
              pw.Divider(),
            ],
          ],
        ),
      );
      return await document.save();
    } finally {
      typography.dispose();
    }
  }

  // A large address/note can span PDF pages instead of forming one unbreakable row.
  static Iterable<pw.Widget> _lines(
    PdfTypography typography,
    String value,
  ) sync* {
    // Break at whitespace, never in the middle of a Devanagari combining run.
    for (final line in value.split('\n')) {
      var chunk = '';
      for (final word in line.split(RegExp(r'\s+'))) {
        if (chunk.isNotEmpty && chunk.length + word.length > 250) {
          yield typography.text(chunk);
          chunk = '';
        }
        chunk = chunk.isEmpty ? word : '$chunk $word';
      }
      if (chunk.isNotEmpty) yield typography.text(chunk);
    }
  }

  static Future<void> sharePdf(List<DakRecord> records) async {
    await Printing.sharePdf(
      bytes: await pdf(records),
      filename: 'dak_register_${AppConstants.todayYmd()}.pdf',
    );
  }
}
