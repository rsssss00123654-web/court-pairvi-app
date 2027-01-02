import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/case_model.dart';
import '../models/case_register_tools.dart';
import '../utils/constants.dart';
import '../utils/pdf_typography.dart';

/// An editable draft, not an issued or authenticated court document.
class WitnessSummonsDraft {
  static String build(CaseModel item, WitnessItem witness) {
    if (item.id == null || witness.caseId != item.id) {
      throw ArgumentError('साक्षी का मुकदमा मेल नहीं खाता।');
    }
    final lines = <String>[];
    void add(String label, String value) {
      if (value.trim().isNotEmpty) lines.add('$label: ${value.trim()}');
    }
    add('न्यायालय', item.courtName);
    add('मुकदमा संख्या', item.mukadmaNo);
    final crime = item.crimeNo.trim();
    add('अपराध संख्या', crime.isNotEmpty && !crime.contains('/') &&
        item.year > 0 ? '$crime/${item.year}' : crime);
    add('थाना', item.thana);
    add('धारा', item.sections);
    add('पक्षकार', item.parties);
    add('साक्षी', witness.name);
    add('संबंधित व्यक्ति', [
      witness.details.relationship, witness.details.relativeName,
    ].where((s) => s.trim().isNotEmpty).join(' '));
    add('पता', [
      witness.details.residence,
      if (witness.details.policeStation.isNotEmpty)
        'थाना ${witness.details.policeStation}',
      if (witness.details.district.isNotEmpty)
        'जनपद ${witness.details.district}',
    ].where((s) => s.trim().isNotEmpty).join(', '));
    add('तारीख पेशी', CaseRegisterTools.validDate(item.nextDate)
        ? AppConstants.formatDisplayDate(item.nextDate) : '');
    return lines.join('\n');
  }

  static List<String> missing(CaseModel item, WitnessItem witness) => [
    if (witness.name.trim().isEmpty) 'साक्षी का नाम',
    if (witness.details.residence.trim().isEmpty) 'साक्षी का पता',
    if (item.courtName.trim().isEmpty) 'न्यायालय',
    if (item.mukadmaNo.trim().isEmpty && item.crimeNo.trim().isEmpty)
      'मुकदमा / अपराध संख्या',
    if (!CaseRegisterTools.validDate(item.nextDate)) 'तारीख पेशी',
  ];

  static Future<Uint8List> pdf(String body) async {
    if (body.trim().isEmpty || body.length > 12000) {
      throw const FormatException('समन का पाठ खाली है या बहुत लंबा है।');
    }
    final typography = await PdfTypography.load();
    try {
      final document = pw.Document();
      document.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        header: (_) => typography.text(
          'साक्षी सम्मन — केवल समीक्षा हेतु मसौदा',
          bold: true, fontSize: 16,
        ),
        footer: (_) => typography.text(
          'यह न्यायालय द्वारा जारी या हस्ताक्षरित सम्मन नहीं है।',
          fontSize: 9,
        ),
        build: (_) => [
          for (final line in body.split('\n'))
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 4),
              child: typography.text(line, fontSize: 12),
            ),
        ],
      ));
      return await document.save();
    } finally {
      typography.dispose();
    }
  }
}
