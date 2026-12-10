import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/case_model.dart';
import 'constants.dart';
import 'pdf_typography.dart';

class PdfReportHelper {
  /// न्यायालय-वार कॉज़-लिस्ट या Operation Conviction प्रगति रिपोर्ट PDF जनरेट व शेयर करता है।
  static Future<void> generateAndShareReport({
    required String title,
    required List<CaseModel> cases,
  }) async {
    final typography = await PdfTypography.load();
    try {
      final doc = pw.Document();
      final today = AppConstants.formatDisplayDate(AppConstants.todayYmd());
      final convCount =
          cases.where((c) => c.disposalStatus == 'सज़ा (Conviction)').length;

      final rows = List.generate(cases.length, (i) {
        final c = cases[i];
        return [
          '${i + 1}',
          '${c.courtName}\n${c.fileCategory}',
          'Case: ${c.mukadmaNo}\nCrime: ${c.crimeNo} (${c.year})',
          '${c.parties}\nSec: ${c.sections}',
          '${c.caseStage}\n${c.custodyStatus} | ${c.disposalStatus}',
          AppConstants.formatDisplayDate(c.nextDate),
          c.remarks.isEmpty ? '-' : c.remarks,
        ];
      });

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(20),
          build: (_) => [
            typography.text(
              'Court Pairvi Register - $title',
              fontSize: 16,
              bold: true,
              lineHeight: 1.25,
            ),
            pw.SizedBox(height: 4),
            typography.text(
              'Report Date: $today  |  Total Cases: ${cases.length}  |  Convictions: $convCount',
              fontSize: 10,
              lineHeight: 1.2,
            ),
            pw.SizedBox(height: 10),
            typography.table(
              headers: const [
                'S.No',
                'Court / Category',
                'Mukadma / Crime No',
                'Parties & Sections',
                'Stage / Status',
                'Next Date',
                'Remarks',
              ],
              rows: rows,
              columnFlex: const [0.45, 1.1, 1.25, 1.7, 1.35, 0.9, 1.35],
              headerFontSize: 9,
              fontSize: 8.5,
              horizontalPadding: 4,
              verticalPadding: 5,
              headerBackground: const PdfColor.fromInt(0xFF102A43),
              headerTextColor: PdfColors.white,
              textColor: PdfColors.black,
              borderColor: PdfColors.grey600,
              borderWidth: 0.6,
            ),
          ],
        ),
      );

      final bytes = await doc.save();
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'pairvi_report_${AppConstants.todayYmd()}.pdf',
      );
    } finally {
      typography.dispose();
    }
  }
}
