import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/case_model.dart';
import 'constants.dart';

class PdfReportHelper {
  /// न्यायालय-वार कॉज़-लिस्ट या Operation Conviction प्रगति रिपोर्ट PDF जनरेट व शेयर करता है
  static Future<void> generateAndShareReport({
    required String title,
    required List<CaseModel> cases,
  }) async {
    final doc = pw.Document();
    final today = AppConstants.formatDisplayDate(AppConstants.todayYmd());
    final convCount = cases.where((c) => c.disposalStatus == 'सज़ा (Conviction)').length;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(20),
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Court Pairvi Register - $title', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Text('Report Date: $today  |  Total Cases: ${cases.length}  |  Convictions: $convCount', style: const pw.TextStyle(fontSize: 10)),
              ],
            ),
          ),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF102A43)),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            headers: ['S.No', 'Court / Category', 'Mukadma / Crime No', 'Parties & Sections', 'Stage / Status', 'Next Date', 'Remarks'],
            data: List.generate(cases.length, (i) {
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
            }),
          ),
        ],
      ),
    );

    await Printing.sharePdf(
      bytes: await doc.save(),
      filename: 'pairvi_report_${AppConstants.todayYmd()}.pdf',
    );
  }
}
