import 'dart:async';
import 'dart:convert';
import '../utils/secure_settings.dart';
import 'officer_report_screen.dart';

import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/case_register_tools.dart';
import '../models/case_draft.dart';
import '../utils/constants.dart';
import 'case_detail_screen.dart';
import 'case_form_screen.dart';
import 'bulk_case_delete_screen.dart';
import '../ui/app_choices.dart';
import '../ui/app_fields.dart';
import '../ui/register_table.dart';

class RegisterFilter {
  final String search;
  final String preset;
  final String? dateFrom;
  final String? dateTo;
  final String? courtName;
  final String? thana;
  final String? caseStage;
  final String? fileCategory;
  final String? custodyStatus;
  final String? disposalStatus;
  final String? summonStatus;
  final String? prosecutionOfficer;
  final int? year;
  final bool ascending;

  const RegisterFilter({
    this.search = '',
    this.preset = 'all',
    this.dateFrom,
    this.dateTo,
    this.courtName,
    this.thana,
    this.caseStage,
    this.fileCategory,
    this.custodyStatus,
    this.disposalStatus,
    this.summonStatus,
    this.prosecutionOfficer,
    this.year,
    this.ascending = true,
  });

  RegisterFilter copyWith({
    String? search,
    String? preset,
    String? dateFrom,
    String? dateTo,
    String? courtName,
    String? thana,
    String? caseStage,
    String? fileCategory,
    String? custodyStatus,
    String? disposalStatus,
    String? summonStatus,
    String? prosecutionOfficer,
    int? year,
    bool? ascending,
    bool clearDates = false,
  }) => RegisterFilter(
    search: search ?? this.search,
    preset: preset ?? this.preset,
    dateFrom: clearDates ? null : (dateFrom ?? this.dateFrom),
    dateTo: clearDates ? null : (dateTo ?? this.dateTo),
    courtName: courtName ?? this.courtName,
    thana: thana ?? this.thana,
    caseStage: caseStage ?? this.caseStage,
    fileCategory: fileCategory ?? this.fileCategory,
    custodyStatus: custodyStatus ?? this.custodyStatus,
    disposalStatus: disposalStatus ?? this.disposalStatus,
    summonStatus: summonStatus ?? this.summonStatus,
    prosecutionOfficer: prosecutionOfficer ?? this.prosecutionOfficer,
    year: year ?? this.year,
    ascending: ascending ?? this.ascending,
  );
}

class RegisterScreen extends StatefulWidget {
  final RegisterFilter initialFilter;
  final bool initialMissingOnly;
  final VoidCallback onDataChanged;
  const RegisterScreen({
    super.key,
    required this.initialFilter,
    required this.onDataChanged,
    this.initialMissingOnly = false,
  });

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  late RegisterFilter _filter;
  final _searchCtrl = TextEditingController();
  List<CaseModel> _cases = [];
  List<CaseDraft> _drafts = [];
  int _draftCount = 0;
  int _archivedCount = 0;
  int _recycleBinCount = 0;
  bool _draftsMode = false;
  bool _archivedMode = false;
  bool _recycleBinMode = false;
  bool _draftLoadError = false;
  bool _loading = true;
  bool _caseLoadError = false;
  bool _bulkBusy = false;
  bool _missingOnly = false;
  bool _compact = false;
  Timer? _searchDebounce;
  int _loadRequest = 0;
  static const _pageSize = 100;
  bool _moreRows = false;
  int _pageOffset = 0;
  bool _loadingMore = false;
  static const _savedFilterKey = 'case_register_filter_v2';
  Future<void> _savedFilter(String action) async {
    try {
      if (action == 'save') {
        await SecureSettings.write(_savedFilterKey, jsonEncode({
          'preset': _filter.preset, 'dateFrom': _filter.dateFrom, 'dateTo': _filter.dateTo,
          'courtName': _filter.courtName, 'thana': _filter.thana,
          'caseStage': _filter.caseStage, 'fileCategory': _filter.fileCategory,
          'custodyStatus': _filter.custodyStatus, 'disposalStatus': _filter.disposalStatus,
          'summonStatus': _filter.summonStatus, 'year': _filter.year,
          'prosecutionOfficer': _filter.prosecutionOfficer,
          'ascending': _filter.ascending, 'missingOnly': _missingOnly,
        }));
      } else if (action == 'delete') {
        await SecureSettings.delete(_savedFilterKey);
      } else {
        final raw = await SecureSettings.read(_savedFilterKey);
        if (!mounted) return;
        if (raw == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('पहले पसंदीदा फ़िल्टर सुरक्षित करें।')));
          return;
        }
        final data = jsonDecode(raw);
        if (data is! Map) throw const FormatException('Invalid saved filter');
        String? value(String key) => data[key] is String ? data[key] as String : null;
        final preset = value('preset');
        final year = data['year'];
        _searchCtrl.clear();
        setState(() {
          _filter = RegisterFilter(
            preset: const {'all','today','week','days15','overdue','custom'}.contains(preset)
              ? preset! : 'all',
            dateFrom: value('dateFrom'), dateTo: value('dateTo'),
            courtName: value('courtName'), thana: value('thana'),
            caseStage: value('caseStage'), fileCategory: value('fileCategory'),
            custodyStatus: value('custodyStatus'), disposalStatus: value('disposalStatus'),
            summonStatus: value('summonStatus'),
            prosecutionOfficer: value('prosecutionOfficer'),
            year: year is int && year >= 1900 && year <= 2100 ? year : null,
            ascending: data['ascending'] != false,
          );
          _missingOnly = data['missingOnly'] == true;
        });
        await _loadData();
        return;
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(action == 'save' ? 'पसंदीदा फ़िल्टर सुरक्षित हुआ।' : 'सुरक्षित फ़िल्टर हट गया।')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पसंदीदा फ़िल्टर का काम पूरा नहीं हुआ।')));
    }
  }

  Future<void> _exportVisible() async {
    if (_loading || _caseLoadError) return;
    final request = _loadRequest;
    final List<CaseModel> snapshot;
    try { snapshot = List<CaseModel>.unmodifiable(await _allMatchingCases()); }
    catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('रिपोर्ट के मुकदमे नहीं मिले। फिर प्रयास करें।')));
      return;
    }
    if (!mounted || request != _loadRequest || snapshot.isEmpty) return;
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => OfficerReportScreen(
        initialAllCases: true, loadCases: () async => snapshot,
      ),
    ));
  }

  static const _viewKey = 'case_register_view_v2';
  static const _viewLabels = <String, String>{
    'mukadma_no': 'मुकदमा संख्या', 'crime_no': 'अपराध संख्या',
    'year': 'वर्ष', 'parties': 'पक्षकार', 'court_name': 'न्यायालय',
    'thana': 'थाना', 'sections': 'धारा', 'next_date': 'पेशी की तारीख',
    'case_stage': 'चरण', 'disposal_status': 'स्थिति',
    'file_category': 'श्रेणी', 'cnr_no': 'CNR',
    'summon_status': 'समन स्थिति', 'custody_status': 'अभिरक्षा',
    'prosecution_officer': 'अभियोजन अधिकारी',
  };
  static const _defaultColumns = [
    'crime_no', 'year', 'parties', 'court_name', 'next_date', 'disposal_status',
  ];
  RegisterTableSettings _view = const RegisterTableSettings(columns: _defaultColumns);
  int _viewRevision = 0;

  Future<void> _loadView() async {
    final revision = _viewRevision;
    final value = await RegisterTableSettings.load(_viewKey, _viewLabels, _defaultColumns);
    if (mounted && revision == _viewRevision) setState(() => _view = value);
  }
  void _setView(RegisterTableSettings value) {
    ++_viewRevision;
    setState(() => _view = value);
    unawaited(value.save(_viewKey).catchError((Object _) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('व्यू का चुनाव याद नहीं रखा जा सका।')));
    }));
  }
  void _openTableCase(CaseModel item) {
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => CaseDetailScreen(caseItem: item, onUpdated: () {
        widget.onDataChanged();
        if (mounted) _loadData();
      }),
    ));
  }

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _missingOnly = widget.initialMissingOnly;
    _searchCtrl.text = _filter.search;
    _loadView();
    _loadData();
    _loadDraftCount();
  }

  @override
  void didUpdateWidget(covariant RegisterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMissingOnly != widget.initialMissingOnly) {
      _missingOnly = widget.initialMissingOnly;
    }
    if (oldWidget.initialFilter != widget.initialFilter) {
      _filter = widget.initialFilter;
      _searchCtrl.text = _filter.search;
      _loadData();
      _loadDraftCount();
    }
  }

  void _scheduleSearchLoad() {
    _searchDebounce?.cancel();
    // Invalidate the previous result before the debounce window starts.
    ++_loadRequest;
    setState(() => _loading = true);
    _searchDebounce = Timer(const Duration(milliseconds: 300), _loadData);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<List<CaseModel>> _queryCases({int? limit, int offset = 0}) async {
    final filter = _filter;
    final archived = _archivedMode, deleted = _recycleBinMode;
    final db = DatabaseHelper.instance;
    final List<CaseModel> results;
      if (archived) {
        results = await db.getArchivedCases(
          query: filter.search,
          ascending: filter.ascending, limit: limit, offset: offset,
        );
      } else if (deleted) {
        results = await db.getDeletedCases(
          query: filter.search,
          ascending: filter.ascending, limit: limit, offset: offset,
        );
      } else {
        String? from = filter.dateFrom, to = filter.dateTo;
        var overdueOnly = false;
        if (filter.preset == 'today') {
          from = AppConstants.todayYmd();
          to = from;
        } else if (filter.preset == 'week') {
          from = AppConstants.addDaysYmd(1);
          to = AppConstants.addDaysYmd(7);
        } else if (filter.preset == 'days15') {
          from = AppConstants.todayYmd();
          to = AppConstants.addDaysYmd(15);
        } else if (filter.preset == 'overdue') {
          overdueOnly = true;
        }
        results = await db.getFilteredCases(
          query: filter.search,
          dateFrom: from,
          dateTo: to,
          overdueOnly: overdueOnly,
          hearingReviewOnly: const {'today', 'week', 'days15'}.contains(filter.preset),
          courtName: filter.courtName,
          thana: filter.thana,
          caseStage: filter.caseStage,
          fileCategory: filter.fileCategory,
          custodyStatus: filter.custodyStatus,
          disposalStatus: filter.disposalStatus,
          summonStatus: filter.summonStatus,
          prosecutionOfficer: filter.prosecutionOfficer,
          year: filter.year,
          smartSearch: true,
          ascending: filter.ascending, limit: limit, offset: offset,
        );
      }
    return results;
  }

  Future<List<CaseModel>> _allMatchingCases() async {
    final missing = _missingOnly && !_archivedMode && !_recycleBinMode;
    final rows = await _queryCases();
    return missing ? rows.where((c) => CaseRegisterTools.missingFields(c).isNotEmpty).toList() : rows;
  }

  Future<void> _loadData() async {
    _searchDebounce?.cancel();
    if (_draftsMode) {
      await _loadDrafts();
      return;
    }
    if (!mounted) return;
    final request = ++_loadRequest;
    setState(() {
      _pageOffset = 0;
      _moreRows = false;
      _loadingMore = false;
      _loading = true;
      _caseLoadError = false;
    });
    try {
      await _fetchPage(request, append: false);
    } catch (_) {
      if (mounted && request == _loadRequest) {
        setState(() { _cases = []; _loading = false; _caseLoadError = true; });
      }
    }
  }

  Future<void> _fetchPage(int request, {required bool append}) async {
    final missing = _missingOnly && !_archivedMode && !_recycleBinMode;
    var offset = append ? _pageOffset : 0;
    final page = <CaseModel>[];
    var more = true;
    // Incomplete-case filter is evaluated with the same Dart validator;
    // fetch bounded SQL pages until the visible page is full.
    while (more && page.length < _pageSize) {
      final rows = await _queryCases(limit: _pageSize, offset: offset);
      if (!mounted || request != _loadRequest) return;
      offset += rows.length;
      more = rows.length == _pageSize;
      page.addAll(missing ? rows.where((c) => CaseRegisterTools.missingFields(c).isNotEmpty) : rows);
    }
    if (!mounted || request != _loadRequest) return;
    final previousIds = append ? _cases.map((c) => c.id).toSet() : <int?>{};
    setState(() {
      _cases = [if (append) ..._cases, ...page.where((c) => previousIds.add(c.id))];
      _pageOffset = offset;
      _moreRows = more;
      _loading = false;
      _loadingMore = false;
    });
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_moreRows) return;
    final request = _loadRequest;
    setState(() => _loadingMore = true);
    try { await _fetchPage(request, append: true); }
    catch (_) {
      if (mounted && request == _loadRequest) {
        setState(() => _loadingMore = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('अगले मुकदमे नहीं मिले। फिर कोशिश करें।')));
      }
    }
  }

  Future<void> _loadDraftCount() async {
    try {
      final db = DatabaseHelper.instance;
      final counts = await Future.wait([
        db.getCaseDraftCount(),
        db.getArchivedCaseCount(),
        db.getDeletedCaseCount(),
      ]);
      if (!mounted) return;
      setState(() {
        _draftCount = counts[0];
        _archivedCount = counts[1];
        _recycleBinCount = counts[2];
      });
    } catch (_) {
      // Keep the register usable if a count query is temporarily unavailable.
    }
  }

  Future<void> _loadDrafts() async {
    if (!mounted) return;
    final request = ++_loadRequest;
    setState(() {
      _loading = true;
      _draftLoadError = false;
    });
    try {
      final drafts = await DatabaseHelper.instance.getCaseDrafts(
        query: _filter.search,
      );
      final draftCount = await DatabaseHelper.instance.getCaseDraftCount();
      if (!mounted || request != _loadRequest) return;
      setState(() {
        _drafts = drafts;
        _draftCount = draftCount;
        _loading = false;
        _draftLoadError = false;
      });
    } catch (_) {
      if (!mounted || request != _loadRequest) return;
      setState(() {
        _loading = false;
        _draftLoadError = true;
      });
    }
  }

  void _showDrafts() {
    if (_draftsMode) return;
    setState(() {
      _draftsMode = true;
      _archivedMode = false;
      _recycleBinMode = false;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  void _showCases() {
    if (!_draftsMode && !_archivedMode && !_recycleBinMode) return;
    setState(() {
      _draftsMode = false;
      _archivedMode = false;
      _recycleBinMode = false;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  void _showArchived() {
    if (_archivedMode) return;
    setState(() {
      _draftsMode = false;
      _archivedMode = true;
      _recycleBinMode = false;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  void _showRecycleBin() {
    if (_recycleBinMode) return;
    setState(() {
      _draftsMode = false;
      _archivedMode = false;
      _recycleBinMode = true;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  Future<void> _resumeDraft(CaseDraft draft) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CaseFormScreen(initialDraft: draft)),
    );
    if (result == 'activated' && mounted) {
      setState(() {
        _draftsMode = false;
        _archivedMode = false;
        _recycleBinMode = false;
        _filter = const RegisterFilter();
        _searchCtrl.clear();
      });
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
    } else if (result == 'draft_saved' && mounted) {
      await _loadData();
      await _loadDraftCount();
    }
  }

  Future<void> _deleteDraft(CaseDraft draft) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ड्राफ्ट हटाएँ?'),
        content: Text(
          '"${draft.title}" ड्राफ्ट स्थायी रूप से हट जाएगा। कोई सक्रिय मुकदमा नहीं हटेगा।',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('ड्राफ्ट हटाएँ'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final deleted = await DatabaseHelper.instance.deleteCaseDraft(draft.id);
      if (!mounted) return;
      if (deleted != 1) throw StateError('ड्राफ्ट रिकॉर्ड नहीं मिला।');
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ड्राफ्ट हटा दिया गया।')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ड्राफ्ट नहीं हटाया जा सका: $e')),
        );
      }
    }
  }

  String _formatDraftDate(String value) {
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return 'समय उपलब्ध नहीं';
    final local = parsed.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year.toString().padLeft(4, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day-$month-$year • $hour:$minute';
  }

  Widget _draftCard(CaseDraft draft) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.edit_note,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  draft.title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const Chip(
                label: Text('ड्राफ्ट'),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'अंतिम सुरक्षित: ${_formatDraftDate(draft.updatedAtUtc)}',
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => _resumeDraft(draft),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: const Text('जारी रखें'),
              ),
              OutlinedButton.icon(
                onPressed: () => _deleteDraft(draft),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('हटाएँ'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _openSuchnaPicker(CaseModel c) async {
    if (c.id == null) return;
    final customCtrl = TextEditingController();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'मु.अ.सं. ${c.crimeNo} • ${c.parties}',
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              AppChoiceGroup<String>(
                id: 'register-suchna-${c.id}',
                label: 'किस प्रकार की सूचना में जोड़ें?',
                value: c.suchnaTag,
                options: AppConstants.suchnaTypes
                    .map((type) => AppChoiceOption(value: type, label: type))
                    .toList(),
                onChanged: (value) {
                  if (value != null) Navigator.pop(ctx, value);
                },
              ),
              const SizedBox(height: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: customCtrl,
                    decoration: const InputDecoration(
                      labelText: 'या नई सूचना श्रेणी लिखें',
                      hintText: 'जैसे: हाईकोर्ट संदर्भ / विशेष अभियान',
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () {
                      final txt = customCtrl.text.trim();
                      if (txt.isNotEmpty) Navigator.pop(ctx, txt);
                    },
                    child: const Text('जोड़ें'),
                  ),
                ],
              ),
              if (c.suchnaTag.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: () => Navigator.pop(ctx, '__CLEAR__'),
                  icon: Icon(
                    Icons.remove_circle_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  label: Text(
                    '"${c.suchnaTag}" सूचना से हटाएँ',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    customCtrl.dispose();

    if (chosen == null) return;
    final newTag = chosen == '__CLEAR__' ? '' : chosen;
    try {
      final updated = await DatabaseHelper.instance.updateSuchnaTag(
        c.id!,
        newTag,
      );
      if (!mounted) return;
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला');
      widget.onDataChanged();
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newTag.isEmpty
                ? 'मुकदमा सूचना फ़ाइल से हटा दिया गया'
                : 'मुकदमा "$newTag" सूचना फ़ाइल में जुड़ गया',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('सूचना अपडेट नहीं हुई: $e')));
      }
    }
  }

  Future<void> _clearSuchnaTag(CaseModel c) async {
    if (c.id == null || c.suchnaTag.isEmpty) return;
    try {
      final updated = await DatabaseHelper.instance.updateSuchnaTag(c.id!, '');
      if (!mounted) return;
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला');
      widget.onDataChanged();
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('मुकदमा सूचना फ़ाइल से हटा दिया गया')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('सूचना नहीं हटाई जा सकी: $e')));
      }
    }
  }

  List<CaseModel> get _visibleCases =>
      _missingOnly && !_archivedMode && !_recycleBinMode
      ? _cases
            .where((c) => CaseRegisterTools.missingFields(c).isNotEmpty)
            .toList()
      : _cases;

  Future<void> _advancedFilters() async {
    final result = await showModalBottomSheet<RegisterFilter>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
        child: FractionallySizedBox(
          heightFactor: .9,
          child: _RegisterFiltersDialog(initialFilter: _filter),
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() => _filter = result);
      await _loadData();
    }
  }

  Future<void> _bulkDelete() async {
    if (_bulkBusy || _loading || _caseLoadError ||
        _draftsMode || _archivedMode || _recycleBinMode) return;
    setState(() => _bulkBusy = true);
    try {
      final request = _loadRequest;
      final candidates = (await _allMatchingCases()).where(CaseRegisterTools.canBulkDelete).toList(growable: false);
      if (!mounted || request != _loadRequest || candidates.isEmpty) return;
      final selected = await Navigator.of(context).push<List<CaseModel>>(
        MaterialPageRoute(builder: (_) => BulkCaseDeleteScreen(cases: candidates)));
      if (!mounted || selected == null || selected.isEmpty) return;
      final reason = await _askReason(
        title: '${selected.length} मुकदमे रीसायकल बिन में भेजें?',
        label: 'हटाने का कारण *',
        confirmLabel: 'रीसायकल बिन में भेजें',
        explanation: 'सिर्फ चुने मुकदमे रजिस्टर से हटेंगे। साक्षी, कार्यवाही और दस्तावेज सुरक्षित रहेंगे। हटाए हुए से वापस ला सकेंगे।',
      );
      if (!mounted || reason == null) return;
      final changed = await DatabaseHelper.instance.bulkDeleteCases(
        expectedCases: selected, reason: reason);
      if (!mounted) return;
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$changed मुकदमे रीसायकल बिन में भेजे गए।'),
          action: SnackBarAction(label: 'हटाए हुए देखें', onPressed: _showRecycleBin),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('समूह हटाना पूरा नहीं हुआ। सूची ताज़ा करके फिर चुनें।')));
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Future<void> _bulkEdit() async {
    if (_bulkBusy ||
        _loading ||
        _caseLoadError ||
        _draftsMode ||
        _archivedMode ||
        _recycleBinMode)
      return;
    setState(() => _bulkBusy = true);
    try {
    final request = _loadRequest;
    final candidates = (await _allMatchingCases())
        .where((c) => c.id != null)
        .toList(growable: false);
    if (!mounted || request != _loadRequest || candidates.isEmpty) return;
    if (candidates.length > CaseRegisterTools.maxBulk) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('पहले फ़िल्टर लगाकर अधिकतम 200 मुकदमे चुनें।'),
        ),
      );
      return;
    }

      final selected = <int>{};
      var field = 'file_category';
      var value = AppConstants.fileCategories.first;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final values = field == 'file_category'
                ? AppConstants.fileCategories
                : ['', ...AppConstants.suchnaTypes];
            final affected = candidates
                .where(
                  (c) =>
                      selected.contains(c.id) &&
                      CaseRegisterTools.fieldValue(c, field) != value,
                )
                .length;
            return AlertDialog(
              title: const Text('समूह संपादन — चयन व पूर्वावलोकन'),
              content: SizedBox(
                width: 500,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppChoiceGroup<String>(
                        id: 'bulk-field',
                        label: 'क्या बदलना है?',
                        value: field,
                        options: const [
                          AppChoiceOption(
                            value: 'file_category',
                            label: 'फाइल श्रेणी',
                          ),
                          AppChoiceOption(
                            value: 'suchna_tag',
                            label: 'सूचना का प्रकार',
                          ),
                        ],
                        onChanged: (next) {
                          if (next != null)
                            setDlg(() {
                              field = next;
                              value = field == 'file_category'
                                  ? AppConstants.fileCategories.first
                                  : '';
                            });
                        },
                      ),
                      AppChoiceField<String>(
                        id: 'bulk-value-$field',
                        label: 'नया मान चुनें',
                        value: value,
                        options: values
                            .map(
                              (entry) => AppChoiceOption(
                                value: entry,
                                label: entry.isEmpty
                                    ? 'सूचना हटाएँ'
                                    : AppFieldRegistry.optionLabel(
                                        field,
                                        entry,
                                      ),
                              ),
                            )
                            .toList(),
                        onChanged: (next) {
                          if (next != null) setDlg(() => value = next);
                        },
                      ),
                      TextButton(
                        onPressed: () => setDlg(() {
                          if (selected.length == candidates.length) {
                            selected.clear();
                          } else {
                            selected.addAll(candidates.map((c) => c.id!));
                          }
                        }),
                        child: Text(
                          selected.length == candidates.length
                              ? 'सभी हटाएँ'
                              : 'दिख रहे सभी चुनें',
                        ),
                      ),
                      Text('चयनित: ${selected.length} | बदलेंगे: $affected'),
                      ...List.generate(candidates.length, (i) {
                        final c = candidates[i];
                        final old = CaseRegisterTools.fieldValue(c, field);
                        return CheckboxListTile(
                          value: selected.contains(c.id),
                          title: Text(
                            '${c.mukadmaNo} | ${c.crimeNo} | ${c.parties}',
                          ),
                          subtitle: Text(
                            '${old.isEmpty ? "दर्ज नहीं" : old} → ${value.isEmpty ? "दर्ज नहीं" : value}',
                          ),
                          onChanged: (v) => setDlg(() {
                            if (v == true) {
                              selected.add(c.id!);
                            } else {
                              selected.remove(c.id);
                            }
                          }),
                        );
                      }),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('रद्द'),
                ),
                FilledButton(
                  onPressed: affected == 0
                      ? null
                      : () => Navigator.pop(ctx, true),
                  child: const Text('पुष्टि व लागू करें'),
                ),
              ],
            );
          },
        ),
      );
      if (confirmed != true || !mounted) return;
      final changed = await DatabaseHelper.instance.bulkEditCaseMetadata(
        field: field,
        value: value,
        expectedValues: {
          for (final c in candidates)
            if (selected.contains(c.id))
              c.id!: CaseRegisterTools.fieldValue(c, field),
        },
      );
      if (!mounted) return;
      widget.onDataChanged();
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$changed मुकदमों में बदलाव सुरक्षित हुआ।')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('समूह बदलाव विफल। सूची ताज़ा करके पुनः प्रयास करें।'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = !_draftsMode && !_archivedMode && !_recycleBinMode;
    final total = _draftsMode ? _drafts.length : _visibleCases.length;
    final count = total;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('register-search'),
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _loadData(),
                        decoration: InputDecoration(
                          suffixIcon: _searchCtrl.text.isEmpty ? null : IconButton(
                            key: const ValueKey('register-clear-query'),
                            tooltip: 'खोज साफ़ करें',
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              _filter = _filter.copyWith(search: '');
                              _loadData();
                            },
                          ),
                          labelText: 'मुकदमा खोजें',
                          hintText: _draftsMode
                              ? 'ड्राफ्ट, मुकदमा या पक्षकार'
                              : 'नाम, अपराध संख्या या धारा',
                          prefixIcon: const Icon(Icons.search),
                        ),
                        onChanged: (value) {
                          _filter = _filter.copyWith(search: value);
                          _scheduleSearchLoad();
                        },
                      ),
                    ),
                    if (!_draftsMode)
                      IconButton(
                        key: const ValueKey('register-sort'),
                        tooltip: _filter.ascending
                            ? 'नई तारीख पहले दिखाएँ'
                            : 'पुरानी तारीख पहले दिखाएँ',
                        icon: Icon(
                          _filter.ascending
                              ? Icons.arrow_upward
                              : Icons.arrow_downward,
                        ),
                        onPressed: () {
                          setState(
                            () => _filter = _filter.copyWith(
                              ascending: !_filter.ascending,
                            ),
                          );
                          _loadData();
                        },
                      ),
                  ],
                ),
        ),
        Expanded(
          child: CustomScrollView(
      key: const ValueKey('screen-register'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Card(
                  child: ExpansionTile(
                    key: const PageStorageKey('register-view-options'),
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    title: Text(_draftsMode
                        ? 'ड्राफ्ट ($_draftCount)'
                        : _archivedMode
                            ? 'संग्रह ($_archivedCount)'
                            : _recycleBinMode
                                ? 'हटाए हुए ($_recycleBinCount)'
                                : _compact
                                    ? 'चालू मुकदमे • संक्षिप्त सूची'
                                    : 'चालू मुकदमे • विस्तृत सूची'),
                    subtitle: const Text('सूची बदलें • ड्राफ्ट, संग्रह, हटाए हुए'),
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            key: const ValueKey('register-view-active'),
                            label: const Text('चालू मुकदमे'),
                            showCheckmark: true,
                            selected: active,
                            onSelected: (_) => _showCases(),
                          ),
                          ChoiceChip(
                            key: const ValueKey('register-view-drafts'),
                            label: Text('ड्राफ्ट ($_draftCount)'),
                            showCheckmark: true,
                            selected: _draftsMode,
                            onSelected: (_) => _showDrafts(),
                          ),
                          ChoiceChip(
                            key: const ValueKey('register-view-archive'),
                            label: Text('संग्रह ($_archivedCount)'),
                            showCheckmark: true,
                            selected: _archivedMode,
                            onSelected: (_) => _showArchived(),
                          ),
                          ChoiceChip(
                            key: const ValueKey('register-view-deleted'),
                            label: Text('हटाए हुए ($_recycleBinCount)'),
                            showCheckmark: true,
                            selected: _recycleBinMode,
                            onSelected: (_) => _showRecycleBin(),
                          ),
                        ],
                      ),
                      if (active) const Divider(),
                      if (active)
                        Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              key: const ValueKey('register-compact'),
                              label: const Text('संक्षिप्त सूची'),
                              selected: _compact,
                              onSelected: (_) => setState(() => _compact = true),
                            ),
                            ChoiceChip(
                              key: const ValueKey('register-detailed'),
                              label: const Text('विस्तृत सूची'),
                              selected: !_compact,
                              onSelected: (_) => setState(() => _compact = false),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                if (active) ...[
                  RegisterViewControls(settings: _view, labels: _viewLabels,
                    defaults: _defaultColumns, onChanged: _setView),
                  const SizedBox(height: 8),
                  Text(
                    'पेशी की तारीख',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _chip('सभी', 'all'),
                      _chip('आज', 'today'),
                      _chip('7 दिन', 'week'),
                      _chip('15 दिन', 'days15'),
                      _chip('पिछली तारीख', 'overdue'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilterChip(
                    key: const ValueKey('register-missing-only'),
                    label: const Text('अधूरी जानकारी'),
                    showCheckmark: true,
                    selected: _missingOnly,
                    onSelected: (value) { setState(() => _missingOnly = value); _loadData(); },
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('register-filters'),
                        onPressed: _advancedFilters,
                        icon: const Icon(Icons.filter_list),
                        label: const Text('और फ़िल्टर'),
                      ),
                      TextButton.icon(
                        key: const ValueKey('register-reset'),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {
                            _filter = const RegisterFilter();
                            _missingOnly = false;
                          });
                          _loadData();
                        },
                        icon: const Icon(Icons.restart_alt),
                        label: const Text('फ़िल्टर हटाएँ'),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'पसंदीदा फ़िल्टर',
                        onSelected: _savedFilter,
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'save', child: Text('वर्तमान फ़िल्टर सुरक्षित करें')),
                          PopupMenuItem(value: 'load', child: Text('सुरक्षित फ़िल्टर लगाएँ')),
                          PopupMenuItem(value: 'delete', child: Text('सुरक्षित फ़िल्टर हटाएँ')),
                        ],
                        child: const Padding(padding: EdgeInsets.all(10), child: Text('पसंदीदा फ़िल्टर')),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('register-export-visible'),
                        onPressed: _loading || _caseLoadError || _visibleCases.isEmpty ? null : _exportVisible,
                        icon: const Icon(Icons.ios_share),
                        label: const Text('चुनी सूची की रिपोर्ट'),
                      ),
                      TextButton.icon(
                        key: const ValueKey('register-bulk-edit'),
                        onPressed: _loading || _caseLoadError || _bulkBusy
                            ? null
                            : _bulkEdit,
                        icon: const Icon(Icons.checklist),
                        label: const Text('कई मुकदमे बदलें'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('register-bulk-delete'),
                        onPressed: _loading || _caseLoadError || _bulkBusy ||
                            !_visibleCases.any(CaseRegisterTools.canBulkDelete)
                            ? null : _bulkDelete,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('कई मुकदमे हटाएँ'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                if (!_loading && !(_draftsMode ? _draftLoadError : _caseLoadError))
                  Text(
                    '$count ${_draftsMode ? 'ड्राफ्ट' : 'मुकदमे'} मिले',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
              ],
            ),
          ),
        ),
        if (_loading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (_draftsMode && _draftLoadError ||
            !_draftsMode && _caseLoadError)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const Text('सूची नहीं खुली।'),
                  OutlinedButton.icon(
                    onPressed: _loadData,
                    icon: const Icon(Icons.refresh),
                    label: const Text('फिर कोशिश करें'),
                  ),
                ],
              ),
            ),
          )
        else if (count == 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _draftsMode ? 'अभी कोई ड्राफ्ट नहीं है।' : 'इस खोज में कोई मुकदमा नहीं मिला। नाम या फ़िल्टर बदलकर देखें।',
              ),
            ),
          )
        else if (active && _view.table)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              child: RegisterTable<CaseModel>(
                rows: _visibleCases.take(count).toList(), settings: _view, labels: _viewLabels,
                value: (item, key) => key == 'next_date'
                  ? AppConstants.formatDisplayDate(item.nextDate)
                  : item.toMap()[key]?.toString() ?? '',
                onOpen: _openTableCase,
                statusColor: (item, context) => item.disposalStatus == 'लंबित'
                  ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
            sliver: SliverList.builder(
              itemCount: count,
              itemBuilder: (_, index) => _draftsMode
                  ? _draftCard(_drafts[index])
                  : _compact && active
                      ? _compactCard(_visibleCases[index])
                      : _card(_visibleCases[index]),
            ),
          ),
        if (!_draftsMode && !_loading && !_caseLoadError && _moreRows)
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.fromLTRB(16,0,16,100),
            child: OutlinedButton(onPressed: _loadingMore ? null : _loadMore,
              child:Text(_loadingMore ? 'लोड हो रहा है…' : 'और मुकदमे देखें ($count लोड)')),
          )),
      ],
          ),
        ),
      ],
    );
  }

  Widget _compactCard(CaseModel item) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ExpansionTile(
      key: ValueKey('register-compact-${item.id}'),
      title: Text(
        '${item.mukadmaNo} · ${AppFieldRegistry.optionLabel('stage', item.caseStage)}',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      subtitle: Text(
        '${item.parties}\nअ.सं. ${item.crimeNo} · ${item.courtName}\n${CaseRegisterTools.validDate(item.nextDate) ? AppConstants.formatDisplayDate(item.nextDate) : 'तिथि अज्ञात'}',
      ),
      children: [_card(item)],
    ),
  );

  Widget _chip(String label, String val) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      key: ValueKey('register-date-$val'),
      showCheckmark: true,
      label: Text(label),
      selected: _filter.preset == val,
      onSelected: (_) {
        setState(
          () => _filter = _filter.copyWith(preset: val, clearDates: true),
        );
        _loadData();
      },
    ),
  );

  Future<String?> _askReason({
    required String title,
    required String label,
    String confirmLabel = 'जारी रखें',
    String? explanation,
  }) async {
    final controller = TextEditingController();
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (explanation != null) ...[Text(explanation), const SizedBox(height: 12)],
              TextField(
              key: const ValueKey('register-change-reason'),
              controller: controller,
              autofocus: true,
              maxLength: 1000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: label,
                errorText: error,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (error != null) update(() => error = null);
              },
            ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द करें'),
            ),
            FilledButton(
              key: const ValueKey('register-confirm-change'),
              onPressed: () {
                final value = controller.text.trim();
                if (value.isEmpty || value.length > 1000) {
                  update(() => error = 'कारण लिखें। अधिकतम 1000 अक्षर रखें।');
                  return;
                }
                Navigator.pop(ctx, value);
              },
              child: Text(confirmLabel),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _archiveCase(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(
      title: 'निस्तारित मुकदमा संग्रह में रखें',
      label: 'संग्रह में रखने का कारण *',
    );
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.archiveCase(c.id!, reason: reason);
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('मुकदमा संग्रह में नहीं रखा जा सका। फिर कोशिश करें।'),
          ),
        );
    }
  }

  Future<void> _unarchiveCase(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(
      title: 'संग्रह से वापस लाएँ',
      label: 'वापस लाने का कारण *',
    );
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.unarchiveCase(c.id!, reason: reason);
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('मुकदमा संग्रह से वापस नहीं आया। फिर कोशिश करें।'),
          ),
        );
    }
  }

  Future<void> _moveCaseToRecycleBin(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(
      title: 'मुकदमा हटाए हुए में रखें',
      label: 'हटाने का कारण *',
    );
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.deleteCase(c.id!, reason: reason);
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'मुकदमा हटाए हुए में नहीं रखा जा सका। फिर कोशिश करें।',
            ),
          ),
        );
    }
  }

  Future<void> _restoreCase(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(
      title: 'हटाया हुआ मुकदमा वापस लाएँ',
      label: 'वापस लाने का कारण *',
    );
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.restoreCase(c.id!, reason: reason);
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('मुकदमा वापस नहीं आया। फिर कोशिश करें।'),
          ),
        );
    }
  }

  Future<void> _purgeCase(CaseModel c) async {
    if (c.id == null) return;
    final phraseCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('मुकदमा स्थायी रूप से हटाएँ?'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'यह बदलाव वापस नहीं होगा। मुकदमा, कार्यवाही, साक्षी, अभियुक्त और जुड़े दस्तावेज स्थायी रूप से हटेंगे। बदलावों का इतिहास सुरक्षित रहेगा।',
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phraseCtrl,
                  decoration: const InputDecoration(
                    labelText: 'पुष्टि के लिए PERMANENTLY DELETE लिखें',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setDlg(() {}),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: reasonCtrl,
                  maxLength: 1000,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'स्थायी हटाने का कारण *',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setDlg(() {}),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द करें'),
            ),
            FilledButton(
              onPressed:
                  phraseCtrl.text.trim() == 'PERMANENTLY DELETE' &&
                      reasonCtrl.text.trim().isNotEmpty
                  ? () => Navigator.pop(ctx, {
                      'phrase': phraseCtrl.text.trim(),
                      'reason': reasonCtrl.text.trim(),
                    })
                  : null,
              child: const Text('स्थायी रूप से हटाएँ'),
            ),
          ],
        ),
      ),
    );
    phraseCtrl.dispose();
    reasonCtrl.dispose();
    if (result == null || !mounted) {
      return;
    }
    try {
      await DatabaseHelper.instance.purgeCase(
        c.id!,
        confirmationPhrase: result['phrase']!,
        reason: result['reason']!,
      );
      widget.onDataChanged();
      await _loadData();
      await _loadDraftCount();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'मुकदमा और संबंधित फ़ाइलें स्थायी रूप से हटा दी गईं।',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('स्थायी रूप से नहीं हटाया गया: $e')),
        );
      }
    }
  }

  Widget _card(CaseModel c) {
    final inSuchna = c.suchnaTag.isNotEmpty;
    final missing = CaseRegisterTools.missingFields(c);
    final isLiveList = !_draftsMode && !_archivedMode && !_recycleBinMode;
    final canArchive =
        AppConstants.disposalOptions.contains(c.disposalStatus) &&
        c.disposalStatus != 'लंबित';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(label: Text(c.courtName)),
                Chip(
                  label: Text(c.custodyStatus),
                  visualDensity: VisualDensity.compact,
                ),
                if (_archivedMode) const Chip(label: Text('संग्रह')),
                if (_recycleBinMode) const Chip(label: Text('हटाए हुए')),
                Text(
                  CaseRegisterTools.validDate(c.nextDate)
                      ? 'पेशी ${AppConstants.formatDisplayDate(c.nextDate)}'
                      : 'तिथि अज्ञात',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
            if (inSuchna)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Chip(
                  avatar: Icon(
                    Icons.check_circle,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSecondaryContainer,
                  ),
                  label: Text(
                    'सूचना: ${c.suchnaTag}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .secondaryContainer,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            if (c.parties.isNotEmpty)
              Text(
                c.parties,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            const SizedBox(height: 4),
            Text('मुकदमा संख्या ${c.mukadmaNo}'),
            Text('अपराध संख्या ${c.crimeNo} (${c.year})'),
            if (c.sections.trim().isNotEmpty) Text('धारा ${c.sections}'),
            Text(
              'कार्यवाही: ${AppFieldRegistry.optionLabel('stage', c.caseStage)} | स्थिति: ${c.disposalStatus}',
            ),
            if (missing.isNotEmpty)
              Text(
                'अधूरी जानकारी: ${missing.join(', ')}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Chip(
                  label: Text('प्राथमिकता: ${c.priorityLabel}'),
                  visualDensity: VisualDensity.compact,
                ),
                if (c.disposalStatus == 'लंबित')
                  Chip(
                    label: Text('लंबित अवधि: ${c.pendingAgeLabel()}'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (c.priorityReason.isNotEmpty)
              Text(
                'प्राथमिकता का कारण: ${c.priorityReason}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            const Divider(),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonal(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CaseDetailScreen(
                        caseItem: c,
                        onUpdated: () {
                          widget.onDataChanged();
                          _loadData();
                        },
                      ),
                    ),
                  ),
                  child: const Text('मुकदमा खोलें'),
                ),
                if (isLiveList) ...[
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .secondaryContainer,
                      foregroundColor: Theme.of(context)
                          .colorScheme
                          .onSecondaryContainer,
                    ),
                    onPressed: () => _openSuchnaPicker(c),
                    icon: Icon(
                      inSuchna ? Icons.check : Icons.assignment_add,
                      size: 16,
                    ),
                    label: Text(inSuchna ? 'सूचना बदलें ✓' : 'सूचना जोड़ें'),
                  ),
                  if (inSuchna)
                    IconButton(
                      tooltip: 'सूचना से हटाएँ',
                      icon: Icon(
                        Icons.remove_circle_outline,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      onPressed: () => _clearSuchnaTag(c),
                    ),
                  OutlinedButton(
                    onPressed: () async {
                      final saved = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CaseFormScreen(existingCase: c),
                        ),
                      );
                      if (saved == true) {
                        widget.onDataChanged();
                        _loadData();
                      }
                    },
                    child: const Text('बदलें'),
                  ),
                  if (canArchive)
                    OutlinedButton.icon(
                      onPressed: () => _archiveCase(c),
                      icon: const Icon(Icons.archive_outlined),
                      label: const Text('संग्रह में रखें'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => _moveCaseToRecycleBin(c),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('हटाए हुए में रखें'),
                  ),
                ],
                if (_archivedMode) ...[
                  OutlinedButton.icon(
                    onPressed: () => _unarchiveCase(c),
                    icon: const Icon(Icons.unarchive_outlined),
                    label: const Text('संग्रह से वापस लाएँ'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _moveCaseToRecycleBin(c),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('हटाए हुए में रखें'),
                  ),
                ],
                if (_recycleBinMode) ...[
                  FilledButton.icon(
                    onPressed: () => _restoreCase(c),
                    icon: const Icon(Icons.restore),
                    label: const Text('वापस लाएँ'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _purgeCase(c),
                    icon: const Icon(Icons.delete_forever),
                    label: const Text('स्थायी हटाएँ'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RegisterFiltersDialog extends StatefulWidget {
  const _RegisterFiltersDialog({required this.initialFilter});

  final RegisterFilter initialFilter;

  @override
  State<_RegisterFiltersDialog> createState() => _RegisterFiltersDialogState();
}

class _RegisterFiltersDialogState extends State<_RegisterFiltersDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController thana, court, officer, year, from, to;
  String? stage;

  @override
  void initState() {
    super.initState();
    final filter = widget.initialFilter;
    thana = TextEditingController(text: filter.thana ?? '');
    court = TextEditingController(text: filter.courtName ?? '');
    officer = TextEditingController(text: filter.prosecutionOfficer ?? '');
    year = TextEditingController(text: filter.year?.toString() ?? '');
    from = TextEditingController(text: filter.dateFrom ?? '');
    to = TextEditingController(text: filter.dateTo ?? '');
    stage = filter.caseStage?.isNotEmpty == true ? filter.caseStage : null;
  }

  @override
  void dispose() {
    // Dispose with the route's widget, after all closing frames complete.
    for (final controller in [thana, court, officer, year, from, to]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('मुकदमे छाँटें'),
    content: SingleChildScrollView(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: thana,
              decoration: const InputDecoration(labelText: 'थाना (पूरा नाम)'),
            ),
            TextFormField(
              controller: court,
              decoration: const InputDecoration(
                labelText: 'न्यायालय (पूरा नाम)',
              ),
            ),
            TextFormField(
              controller: officer,
              decoration: const InputDecoration(labelText: 'अभियोजन अधिकारी (पूरा नाम)'),
            ),
            AppChoiceGroup<String>(
              id: 'register-stage',
              label: AppFieldRegistry.label('stage'),
              value: stage,
              allowClear: true,
              options: AppConstants.stages
                  .map(
                    (value) => AppChoiceOption(
                      value: value,
                      label: AppFieldRegistry.optionLabel('stage', value),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => stage = value),
            ),
            TextFormField(
              controller: year,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'वर्ष'),
              validator: (v) =>
                  v == null ||
                      v.trim().isEmpty ||
                      CaseRegisterTools.validYear(int.tryParse(v.trim()))
                  ? null
                  : 'वैध वर्ष लिखें',
            ),
            for (final entry in {
              'तिथि से (YYYY-MM-DD)': from,
              'तिथि तक (YYYY-MM-DD)': to,
            }.entries)
              TextFormField(
                controller: entry.value,
                decoration: InputDecoration(labelText: entry.key),
                validator: (v) {
                  if (v != null &&
                      v.trim().isNotEmpty &&
                      !CaseRegisterTools.validDate(v.trim()))
                    return 'वैध तारीख लिखें';
                  if (from.text.trim().isNotEmpty &&
                      to.text.trim().isNotEmpty &&
                      from.text.trim().compareTo(to.text.trim()) > 0)
                    return 'तिथि क्रम गलत है';
                  return null;
                },
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('रद्द'),
      ),
      FilledButton(
        key: const ValueKey('register-apply-filters'),
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(
            context,
            RegisterFilter(
              search: widget.initialFilter.search,
              thana: thana.text.trim(),
              courtName: court.text.trim(),
              caseStage: stage,
              year: int.tryParse(year.text.trim()),
              dateFrom: from.text.trim(),
              dateTo: to.text.trim(),
              ascending: widget.initialFilter.ascending,
              fileCategory: widget.initialFilter.fileCategory,
              custodyStatus: widget.initialFilter.custodyStatus,
              disposalStatus: widget.initialFilter.disposalStatus,
              summonStatus: widget.initialFilter.summonStatus,
              prosecutionOfficer: officer.text.trim(),
            ),
          );
        },
        child: const Text('लागू करें'),
      ),
    ],
  );
}
