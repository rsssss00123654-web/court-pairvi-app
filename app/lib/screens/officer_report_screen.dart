import 'dart:convert';
import 'dart:io';
import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_text_shaper/pdf_text_shaper.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../utils/constants.dart';
import '../utils/pdf_typography.dart';

class OfficerReportScreen extends StatefulWidget {
  const OfficerReportScreen({super.key});

  @override
  State<OfficerReportScreen> createState() => _OfficerReportScreenState();
}

class _OfficerReportScreenState extends State<OfficerReportScreen> {
  List<CaseModel> _allCases = [];
  final Set<int> _selectedIds = {};
  String _activeTag = 'ALL_TAGGED'; // ALL_TAGGED, ALL_CASES, or specific tag name
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await DatabaseHelper.instance.getAllCases();
    if (!mounted) return;
    setState(() {
      _allCases = list;
      _syncSelectionForActiveTag();
      _loading = false;
    });
  }

  List<String> get _availableTags {
    final set = <String>{};
    for (final c in _allCases) {
      if (c.suchnaTag.trim().isNotEmpty) set.add(c.suchnaTag.trim());
    }
    return set.toList()..sort();
  }

  List<CaseModel> get _visibleCases {
    if (_activeTag == 'ALL_CASES') return _allCases;
    if (_activeTag == 'ALL_TAGGED') {
      final tagged = _allCases.where((c) => c.suchnaTag.trim().isNotEmpty).toList();
      return tagged.isEmpty ? _allCases : tagged;
    }
    return _allCases.where((c) => c.suchnaTag.trim() == _activeTag).toList();
  }

  void _syncSelectionForActiveTag() {
    _selectedIds.clear();
    for (final c in _visibleCases) {
      if (c.id != null && (_activeTag != 'ALL_CASES' || c.suchnaTag.isNotEmpty)) {
        _selectedIds.add(c.id!);
      }
    }
  }

  List<CaseModel> get _selectedCases =>
      _visibleCases.where((c) => c.id != null && _selectedIds.contains(c.id)).toList();

  String get _reportHeading {
    if (_activeTag == 'ALL_TAGGED' || _activeTag == 'ALL_CASES') return 'अधिकारी सूचना प्रारूप';
    return 'सूचना — $_activeTag';
  }

  Future<void> _exportExcelCsv() async {
    final list = _selectedCases;
    if (list.isEmpty) return;
    const headers = [
      'क्र0स0', 'थाना', 'मु0अ0सं0', 'धारा', 'आरोप पत्र प्रेषित का दिनांक',
      'मा0 न्यायालय में संज्ञान लेने का दिनांक', 'मा0 न्यायालय में आरोप तय होने का दिनांक',
      'मुख्य परीक्षा', 'प्रति परीक्षा', 'पुनः परीक्षा', 'शेष गवाह', 'अग्रिम कार्यवाही', 'अग्रिम तिथि',
    ];
    final rows = <List<dynamic>>[headers];
    for (int i = 0; i < list.length; i++) {
      final c = list[i];
      rows.add([
        i + 1, c.thana, c.crimeNo, c.sections,
        AppConstants.formatDisplayDate(c.chargesheetDate),
        AppConstants.formatDisplayDate(c.cognizanceDate),
        AppConstants.formatDisplayDate(c.chargeFrameDate),
        c.chiefExam, c.crossExam, c.reExam, c.remainingWitnesses,
        c.nextAction.isNotEmpty ? c.nextAction : c.caseStage,
        AppConstants.formatDisplayDate(c.nextDate),
      ]);
    }
    await DatabaseHelper.instance.recordAuditEvent(
      eventType: 'report.exported',
      entityType: 'report',
      details: {'format': 'csv', 'case_count': list.length},
    );
    final csvText = '\uFEFF${const ListToCsvConverter().convert(rows)}';
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/adhikari_suchna_${AppConstants.todayYmd()}.csv');
    await file.writeAsString(csvText, encoding: utf8);
    await Share.shareXFiles([XFile(file.path)], subject: _reportHeading);
  }

  Future<void> _exportLandscapePdf() async {
    final list = _selectedCases;
    if (list.isEmpty) return;

    final typography = await PdfTypography.load();
    try {
      final doc = pw.Document();
      final headers = [
        'क्र.सं.', 'थाना', 'मु.अ.सं.', 'धाराएँ', 'आरोप पत्र दिनांक',
        'न्यायालय में संज्ञान दिनांक', 'आरोप तय दिनांक', 'मुख्य परीक्षा',
        'प्रति परीक्षा', 'पुनः परीक्षा', 'शेष गवाह', 'अग्रिम कार्यवाही', 'अग्रिम तिथि',
      ];
      final rows = List.generate(list.length, (i) {
        final c = list[i];
        return [
          '${i + 1}', c.thana, c.crimeNo, c.sections,
          AppConstants.formatDisplayDate(c.chargesheetDate),
          AppConstants.formatDisplayDate(c.cognizanceDate),
          AppConstants.formatDisplayDate(c.chargeFrameDate),
          c.chiefExam, c.crossExam, c.reExam, c.remainingWitnesses,
          c.nextAction.isNotEmpty ? c.nextAction : c.caseStage,
          AppConstants.formatDisplayDate(c.nextDate),
        ];
      });

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(14),
          build: (_) => [
            typography.text(
              'अधिकारी सूचना प्रारूप (${AppConstants.formatDisplayDate(AppConstants.todayYmd())})',
              fontSize: 14,
              bold: true,
              lineHeight: 1.25,
            ),
            pw.SizedBox(height: 8),
            typography.table(
              headers: headers,
              rows: rows,
              columnFlex: [
                0.45, 0.95, 0.78, 0.80, 1.15, 1.45, 1.10,
                0.95, 0.95, 0.95, 0.78, 1.55, 0.92,
              ],
              fontSize: 7,
              headerFontSize: 7,
              horizontalPadding: 2,
              verticalPadding: 4,
              headerBackground: PdfColors.white,
              borderColor: PdfColors.black,
              borderWidth: 0.6,
              headerAlign: ShapedTextAlign.center,
              cellAlign: ShapedTextAlign.center,
            ),
          ],
        ),
      );

      final bytes = await doc.save();
      await DatabaseHelper.instance.recordAuditEvent(
        eventType: 'report.exported',
        entityType: 'report',
        details: {'format': 'pdf', 'case_count': list.length},
      );
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'adhikari_suchna_${AppConstants.todayYmd()}.pdf',
      );
    } finally {
      typography.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final tags = _availableTags;
    final visible = _visibleCases;

    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _tagChip('सूचना फ़ाइलें', 'ALL_TAGGED'),
                    ...tags.map((t) => _tagChip(t, t)),
                    _tagChip('सभी मुकदमे', 'ALL_CASES'),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$_reportHeading (${_selectedCases.length} चयनित)',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                    ),
                  ),
                  FilledButton(onPressed: _selectedCases.isEmpty ? null : _exportExcelCsv, child: const Text('Excel (.csv)')),
                  const SizedBox(width: 6),
                  OutlinedButton(onPressed: _selectedCases.isEmpty ? null : _exportLandscapePdf, child: const Text('PDF')),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? const Center(child: Text('इस सूचना श्रेणी में अभी कोई मुकदमा नहीं जुड़ा है।'))
              : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (_, i) {
                    final c = visible[i];
                    final selected = c.id != null && _selectedIds.contains(c.id);
                    return CheckboxListTile(
                      value: selected,
                      title: Text('मु0अ0सं0 ${c.crimeNo} (${c.thana.isEmpty ? "-" : c.thana}) — ${c.parties}'),
                      subtitle: Text(
                        '${c.suchnaTag.isNotEmpty ? "[${c.suchnaTag}] " : ""}धारा: ${c.sections} | अग्रिम तिथि: ${AppConstants.formatDisplayDate(c.nextDate)}',
                      ),
                      onChanged: (v) {
                        setState(() {
                          if (v == true && c.id != null) {
                            _selectedIds.add(c.id!);
                          } else {
                            _selectedIds.remove(c.id);
                          }
                        });
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _tagChip(String label, String key) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(label, style: const TextStyle(fontSize: 12)),
          selected: _activeTag == key,
          onSelected: (_) => setState(() {
            _activeTag = key;
            _syncSelectionForActiveTag();
          }),
        ),
      );
}
