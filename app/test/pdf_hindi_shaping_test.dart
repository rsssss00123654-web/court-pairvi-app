import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_text_shaper/pdf_text_shaper.dart';
import 'package:court_pairvi_register/utils/pdf_typography.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Hindi conjuncts and matras are shaped in generated PDF reports', () async {
    final typography = await PdfTypography.load();
    try {
      const sample =
          'अधिकारी सूचना प्रारूप क्षत्रिय नियुक्ति प्राधिकारी गवाही तामील';

      expect(
        ShapedFontDiagnostics(typography.regularFont).supports(sample),
        isTrue,
        reason: ShapedFontDiagnostics(typography.regularFont).report(sample),
      );
      expect(
        ShapedFontDiagnostics(typography.boldFont).supports(sample),
        isTrue,
        reason: ShapedFontDiagnostics(typography.boldFont).report(sample),
      );

      final document = pw.Document();
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          build: (_) => [
            typography.text(sample, fontSize: 16, bold: true),
            pw.SizedBox(height: 12),
            typography.table(
              headers: const ['क्र.सं.', 'थाना', 'विवरण'],
              rows: const [
                ['1', 'महेपुर', 'सम्मन तामील हेतु गवाह सूची'],
                ['2', 'रामनगर', 'नियुक्ति / प्राधिकारी / क्षत्रिय'],
              ],
              columnFlex: const [0.5, 1, 3],
              fontSize: 10,
              headerFontSize: 10,
            ),
          ],
        ),
      );

      final bytes = await document.save();
      expect(bytes.length, greaterThan(1000));
      expect(bytes.sublist(0, 5), ascii.encode('%PDF-'));
    } finally {
      typography.dispose();
    }
  });
}
