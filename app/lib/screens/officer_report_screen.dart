import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../utils/constants.dart';
import '../models/officer_report_columns.dart';
import '../utils/officer_report_pdf.dart';
import '../utils/secure_settings.dart';
import 'officer_report_column_picker.dart';
import '../ui/app_choices.dart';

class OfficerReportScreen extends StatefulWidget {
  const OfficerReportScreen({super.key, this.columnStore, this.loadCases});
  final SecureValueStore? columnStore;
  final Future<List<CaseModel>> Function()? loadCases;

  @override
  State<OfficerReportScreen> createState() => _OfficerReportScreenState();
}

class _OfficerReportScreenState extends State<OfficerReportScreen> {
  List<CaseModel> _allCases = [];
  final Set<int> _selectedIds = {};
  String _activeTag =
      'ALL_TAGGED'; // ALL_TAGGED, ALL_CASES, or specific tag name
  bool _loading = true, _failed = false, _exporting = false;
  Set<OfficerReportColumn> _columns = {};
  bool _columnLoadFailed = false;
  SecureValueStore get _columnStore => widget.columnStore ?? SecureSettings.valueStore;
  bool get _canPdf => !_exporting && _selectedCases.isNotEmpty && _columns.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final list = await (widget.loadCases?.call() ?? DatabaseHelper.instance.getAllCases());
      Set<OfficerReportColumn> columns = {};
      var columnLoadFailed = false;
      try {
        columns = await OfficerReportColumns.load(_columnStore);
      } catch (_) {
        columnLoadFailed = true;
      }
      if (!mounted) return;
      setState(() {
        _allCases = list;
        _columns = columns;
        _columnLoadFailed = columnLoadFailed;
        _syncSelectionForActiveTag();
        _loading = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          _loading = false;
          _failed = true;
        });
    }
  }

  Future<void> _chooseColumns() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final selected = await Navigator.of(context).push<Set<OfficerReportColumn>>(
        MaterialPageRoute(builder: (_) => OfficerReportColumnPicker(selected: _columns)),
      );
      if (!mounted || selected == null) return;
      await OfficerReportColumns.save(_columnStore, selected);
      if (mounted) setState(() {
        _columns = {...selected};
        _columnLoadFailed = false;
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('कॉलम चयन सुरक्षित नहीं हुआ। फिर कोशिश करें।')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _share(bool pdf) async {
    if (_exporting || _selectedCases.isEmpty || (pdf && _columns.isEmpty)) return;
    setState(() => _exporting = true);
    try {
      if (pdf) {
        await _previewPdf();
      } else {
        await _exportExcelCsv();
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('रिपोर्ट तैयार या साझा नहीं हुई। फिर कोशिश करें।'),
          ),
        );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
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
      final tagged = _allCases
          .where((c) => c.suchnaTag.trim().isNotEmpty)
          .toList();
      return tagged.isEmpty ? _allCases : tagged;
    }
    return _allCases.where((c) => c.suchnaTag.trim() == _activeTag).toList();
  }

  void _syncSelectionForActiveTag() {
    _selectedIds.clear();
    for (final c in _visibleCases) {
      if (c.id != null &&
          (_activeTag != 'ALL_CASES' || c.suchnaTag.isNotEmpty)) {
        _selectedIds.add(c.id!);
      }
    }
  }

  List<CaseModel> get _selectedCases => _visibleCases
      .where((c) => c.id != null && _selectedIds.contains(c.id))
      .toList();

  String get _reportHeading {
    if (_activeTag == 'ALL_TAGGED' || _activeTag == 'ALL_CASES')
      return 'अधिकारी सूचना प्रारूप';
    return 'सूचना — $_activeTag';
  }

  Future<void> _exportExcelCsv() async {
    final list = _selectedCases;
    if (list.isEmpty) return;
    const headers = [
      'क्र0स0',
      'थाना',
      'मु0अ0सं0',
      'धारा',
      'आरोप पत्र प्रेषित का दिनांक',
      'मा0 न्यायालय में संज्ञान लेने का दिनांक',
      'मा0 न्यायालय में आरोप तय होने का दिनांक',
      'मुख्य परीक्षा',
      'प्रति परीक्षा',
      'पुनः परीक्षा',
      'शेष गवाह',
      'अग्रिम कार्यवाही',
      'अग्रिम तिथि',
    ];
    final rows = <List<dynamic>>[headers];
    for (int i = 0; i < list.length; i++) {
      final c = list[i];
      rows.add([
        i + 1,
        c.thana,
        c.crimeNo,
        c.sections,
        AppConstants.formatDisplayDate(c.chargesheetDate),
        AppConstants.formatDisplayDate(c.cognizanceDate),
        AppConstants.formatDisplayDate(c.chargeFrameDate),
        c.chiefExam,
        c.crossExam,
        c.reExam,
        c.remainingWitnesses,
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
    final file = File(
      '${dir.path}/adhikari_suchna_${AppConstants.todayYmd()}.csv',
    );
    await file.writeAsString(csvText, encoding: utf8);
    await Share.shareXFiles([XFile(file.path)], subject: _reportHeading);
  }

  Future<void> _previewPdf() async {
    // Freeze exactly what was selected. Preview and share use the same bytes.
    final list = List<CaseModel>.of(_selectedCases);
    final columns = Set<OfficerReportColumn>.of(_columns);
    if (list.isEmpty || columns.isEmpty) return;
    final records = await OfficerReportRecord.load(
      cases: list,
      columns: columns,
      loadAccused: DatabaseHelper.instance.getAccused,
      loadWitnesses: (id) => DatabaseHelper.instance.getWitnesses(id),
    );
    final bytes = await OfficerReportPdf.build(
      records: records,
      columns: columns,
      reportDate: AppConstants.formatDisplayDate(AppConstants.todayYmd()),
    );
    if (!mounted) return;
    final approved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (previewContext) => Scaffold(
          appBar: AppBar(title: const Text('PDF पूर्वावलोकन')),
          body: PdfPreview(
            build: (_) async => bytes,
            allowPrinting: false,
            allowSharing: false,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                key: const ValueKey('report-preview-confirm'),
                onPressed: () => Navigator.pop(previewContext, true),
                icon: const Icon(Icons.share),
                label: const Text('रिपोर्ट साझा करें'),
              ),
            ),
          ),
        ),
      ),
    );
    if (approved != true || !mounted) return;
    await DatabaseHelper.instance.recordAuditEvent(
      eventType: 'report.exported',
      entityType: 'report',
      details: {'format': 'pdf', 'case_count': list.length,
        'column_count': columns.length},
    );
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'adhikari_suchna_${AppConstants.todayYmd()}.pdf',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Center(
        child: CircularProgressIndicator(
          semanticsLabel: 'सूचना सूची लोड हो रही है',
        ),
      );
    if (_failed)
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('सूचना की सूची नहीं खुली।'),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('फिर कोशिश करें'),
              ),
            ],
          ),
        ),
      );
    final visible = _visibleCases;
    return CustomScrollView(
      key: const ValueKey('screen-report'),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'अधिकारी सूचना',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'मुकदमे और PDF के कॉलम चुनें। PDF देखकर ही साझा करें।',
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: const ValueKey('report-choose-columns'),
                    onPressed: _exporting ? null : _chooseColumns,
                    icon: const Icon(Icons.checklist),
                    label: const Text('चुनी हुई जानकारी'),
                  ),
                ),
                Text('PDF: ${_columns.length} / ${OfficerReportColumn.values.length} कॉलम चुने हैं'),
                if (_columnLoadFailed)
                  const Text('पिछला चयन नहीं खुला। चुनी हुई जानकारी से कॉलम दोबारा चुनें।'),
                if (_columns.isEmpty)
                  const Text('PDF बनाने के लिए कम से कम एक कॉलम चुनें।'),
                const SizedBox(height: 8),
                AppChoiceField<String>(
                  id: 'report-category',
                  label: 'कौन-सी सूचना?',
                  value: _activeTag,
                  options: [
                    const AppChoiceOption(
                      value: 'ALL_TAGGED',
                      label: 'सूचना वाले मुकदमे',
                    ),
                    for (final tag in _availableTags)
                      AppChoiceOption(value: tag, label: tag),
                    const AppChoiceOption(
                      value: 'ALL_CASES',
                      label: 'सभी मुकदमे',
                    ),
                  ],
                  onChanged: _exporting
                      ? null
                      : (value) {
                          if (value != null)
                            setState(() {
                              _activeTag = value;
                              _syncSelectionForActiveTag();
                            });
                        },
                ),
                const SizedBox(height: 12),
                Text(
                  '${_selectedCases.length} मुकदमे चुने हैं',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('report-share-pdf'),
                      onPressed: _canPdf ? () => _share(true) : null,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('PDF साझा करें'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('report-share-csv'),
                      onPressed: _exporting || _selectedCases.isEmpty
                          ? null
                          : () => _share(false),
                      icon: const Icon(Icons.table_chart_outlined),
                      label: const Text('CSV साझा करें'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('report-preview-pdf'),
                      onPressed: _canPdf ? () => _share(true) : null,
                      icon: const Icon(Icons.visibility_outlined),
                      label: const Text('PDF देखें'),
                    ),
                  ],
                ),
                const Text('कॉलम चयन केवल PDF के लिए है। CSV पुराने निर्धारित प्रारूप में बनेगी।'),
                if (_exporting) const LinearProgressIndicator(),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        if (visible.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('इस सूचना में अभी कोई मुकदमा नहीं है।'),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (_, index) {
                final item = visible[index];
                return Card(
                  child: CheckboxListTile(
                    key: ValueKey('report-case-${item.id}'),
                    controlAffinity: ListTileControlAffinity.leading,
                    value: item.id != null && _selectedIds.contains(item.id),
                    title: Text('${item.crimeNo} · ${item.parties}'),
                    subtitle: Text(
                      'थाना: ${item.thana.isEmpty ? "दर्ज नहीं" : item.thana}\nधारा: ${item.sections}\nअगली तारीख: ${AppConstants.formatDisplayDate(item.nextDate)}',
                    ),
                    onChanged: _exporting || item.id == null
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _selectedIds.add(item.id!);
                            } else {
                              _selectedIds.remove(item.id);
                            }
                          }),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
