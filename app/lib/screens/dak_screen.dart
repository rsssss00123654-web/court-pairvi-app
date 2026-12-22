import 'dart:async';
import 'dart:convert';
import '../utils/secure_settings.dart';

import 'package:flutter/material.dart';

import '../database/dak_repository.dart';
import '../models/dak_record.dart';
import '../services/dak_export_service.dart';
import '../utils/constants.dart';
import 'dak_detail_screen.dart';
import 'dak_form_screen.dart';
import 'dak_intake_screen.dart';
import 'dak_export_screen.dart';
import 'dak_widgets.dart';
import 'gd_screen.dart';
import '../ui/register_table.dart';
import '../utils/dak_quick_edit.dart';

class DakScreen extends StatefulWidget {
  const DakScreen({
    super.key,
    required this.onDataChanged,
    this.embedded = false,
    this.caseId,
  });
  final VoidCallback onDataChanged;
  final bool embedded;
  final int? caseId;
  @override
  State<DakScreen> createState() => _DakScreenState();
}

class _DakScreenState extends State<DakScreen> {
  static const _pageSize = 40;
  final _search = TextEditingController();
  final _repository = DakRepository.instance;
  Timer? _debounce;
  DakSummary? _summary;
  List<DakRecord> _records = [];
  DakCategory? _category;
  bool _musannaOnly = false;
  String? _warrantGroup;
  DakStatus? _status;
  String? _from, _to, _due;
  bool _busy = true, _failed = false, _more = false, _exporting = false;
  int _request = 0;
  bool _openOnly = false;
  bool _openingGd = false;
  bool? _gdEntered;
  bool _newestFirst = true;
  String _reconciliationDay = AppConstants.todayYmd();
  ({int total, int entered, int reviewPending})? _reconciliation;
  static const _filterKey = 'dak_register_saved_filter_v2';

  Future<void> _loadReconciliation(int request, String day) async {
    try {
      final value = await _repository.reconciliation(day);
      if (mounted && request == _request && _reconciliationDay == day) {
        setState(() => _reconciliation = value);
      }
    } catch (_) {
      if (mounted && request == _request && _reconciliationDay == day) {
        setState(() => _reconciliation = null);
      }
    }
  }

  Future<void> _chooseReconciliationDay() async {
    final day = await pickDakDate(context, _reconciliationDay);
    if (!mounted || day == null) return;
    setState(() { _reconciliationDay = day; _reconciliation = null; });
    await _loadReconciliation(_request, day);
  }

  void _showReconciliation(bool? entered) {
    _search.clear();
    _category = null; _musannaOnly = false; _warrantGroup = null; _status = null; _openOnly = false;
    _from = _to = _reconciliationDay; _due = null;
    _gdEntered = entered;
    _load();
  }

  Future<void> _savedFilter(String action) async {
    try {
      if (action == 'save') {
        final today = AppConstants.todayYmd();
        final relativeToday = _from == today && _to == today;
        await SecureSettings.write(_filterKey, jsonEncode({
          'category': _category?.name, 'musanna': _musannaOnly, 'warrantGroup': _warrantGroup, 'status': _status?.name,
          'open': _openOnly, 'today': relativeToday,
          'from': relativeToday ? null : _from,
          'to': relativeToday ? null : _to,
          'dueToday': _due == today, 'due': _due == today ? null : _due,
          'gdEntered': _gdEntered,
          'newestFirst': _newestFirst,
        }));
        if (mounted) dakMessage(context, 'पसंदीदा फ़िल्टर सुरक्षित हुआ।');
      } else if (action == 'delete') {
        await SecureSettings.delete(_filterKey);
        if (mounted) dakMessage(context, 'सुरक्षित फ़िल्टर हट गया।');
      } else {
        final raw = await SecureSettings.read(_filterKey);
        if (!mounted) return;
        if (raw == null) {
          dakMessage(context, 'पहले फ़िल्टर सुरक्षित करें।'); return;
        }
        final data = jsonDecode(raw);
        if (data is! Map) throw const FormatException('Invalid filter');
        final category = DakCategory.values.where((v) => v.name == data['category']).firstOrNull;
        final status = DakStatus.values.where((v) => v.name == data['status']).firstOrNull;
        String? date(String key) {
          final value = data[key];
          return value is String && DakRecord.validDate(value) ? value : null;
        }
        final today = AppConstants.todayYmd();
        _search.clear();
        setState(() {
          _category = category; _musannaOnly = category == null && data['musanna'] == true;
          _warrantGroup = category == null && !_musannaOnly && const {'NBW','BW'}.contains(data['warrantGroup']) ? data['warrantGroup'] as String : null; _status = status; _openOnly = data['open'] == true;
          _from = data['today'] == true ? today : date('from');
          _to = data['today'] == true ? today : date('to');
          _due = data['dueToday'] == true ? today : date('due');
          _gdEntered = data['gdEntered'] is bool ? data['gdEntered'] as bool : null;
          _newestFirst = data['newestFirst'] != false;
        });
        await _load();
      }
    } catch (_) {
      if (mounted) dakMessage(context, 'सुरक्षित फ़िल्टर का काम पूरा नहीं हुआ।');
    }
  }
  static const _viewKey = 'dak_register_view_v2';
  static const _viewColumns = <String, String>{
    'serial_number': 'डाक क्रमांक',
    'category': 'पुरानी श्रेणी / पत्र प्रकार',
    'main_category': 'मुख्य श्रेणी',
    'letter_type': 'पत्र का प्रकार',
    'person_details': 'नाम एवं पता',
    ...DakExportService.identityColumnLabels,
    'status': 'स्थिति',
    'received_date': 'प्राप्ति तिथि',
    'due_date': 'पेशी / नियत तिथि',
    ...DakRecord.fieldLabels,
    'information_text': 'सूचना',
    'notes': 'टिप्पणी',
  };
  static const _defaultColumns = [
    'serial_number', 'main_category', 'letter_type', 'court_name', 'case_no',
    'crime_no', 'sections', 'person_details', 'due_date', 'document_details', 'notes', 'status',
  ];
  RegisterTableSettings _view = const RegisterTableSettings(columns: _defaultColumns);
  int _viewRevision = 0;

  Future<void> _loadView() async {
    final revision = _viewRevision;
    final value = await RegisterTableSettings.load(_viewKey, _viewColumns, _defaultColumns);
    if (mounted && revision == _viewRevision) setState(() => _view = value);
  }

  void _setView(RegisterTableSettings value) {
    ++_viewRevision;
    setState(() => _view = value);
    unawaited(value.save(_viewKey).catchError((Object _) {
      if (mounted) dakMessage(context, 'व्यू का चुनाव याद नहीं रखा जा सका।');
    }));
  }


  Future<void> _quickEdit(DakRecord item) async {
    if (_exporting || _busy) return;
    var field = 'notes';
    final controller = TextEditingController(text: item.notes);
    final route = DialogRoute<({bool full, String key, String value})>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, change) => AlertDialog(
        title: const Text('जल्दी सुधारें'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            value: field,
            decoration: const InputDecoration(labelText: 'कौन-सी जानकारी'),
            items: [for (final entry in DakQuickEdit.labels.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value))],
            onChanged: (next) {
              if (next == null || next == field) return;
              // Do not lose an edited value merely by switching the menu.
              if (controller.text != DakQuickEdit.value(item, field)) {
                dakMessage(context, 'पहले यह सुधार सुरक्षित करें या रद्द करें।');
                return;
              }
              change(() { field = next; controller.text = DakQuickEdit.value(item, field); });
            },
          ),
          if (field == 'information_text')
            const Text('इससे भविष्य की GD सूचना बदलेगी। पहले की रिपोर्ट का सुरक्षित पाठ नहीं बदलेगा।'),
          TextField(controller: controller, minLines: 3, maxLines: 6,
            maxLength: DakQuickEdit.maxLength(field),
            decoration: InputDecoration(labelText: DakQuickEdit.labels[field])),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
          TextButton(onPressed: () => Navigator.pop(ctx, (full: true, key: field, value: '')),
            child: const Text('पूरा फॉर्म')),
          FilledButton(onPressed: () => Navigator.pop(ctx,
            (full: false, key: field, value: controller.text)), child: const Text('सुरक्षित करें')),
        ],
      )),
    );
    final result = await Navigator.of(context).push(route);
    await route.completed;
    controller.dispose();
    if (!mounted || result == null) return;
    if (result.full) {
      await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => DakFormScreen(record: item, onDataChanged: widget.onDataChanged),
      ));
      if (mounted) await _load();
      return;
    }
    final previous = DakQuickEdit.value(item, result.key);
    if (result.value == previous) return;
    try {
      final next = await _repository.updateQuickField(expected: item, key: result.key, value: result.value);
      if (!mounted) return;
      widget.onDataChanged();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text('${DakQuickEdit.labels[result.key]} सुरक्षित हुई।'),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(label: 'वापस करें', onPressed: () =>
          _undoQuickField(next, result.key, previous)),
      ));
      await _load();
    } catch (_) {
      if (mounted) dakMessage(context, 'सुधार सुरक्षित नहीं हुआ। डाक दोबारा खोलकर जाँचें।');
    }
  }

  Future<void> _undoQuickField(DakRecord saved, String key, String previous) async {
    try {
      await _repository.updateQuickField(expected: saved, key: key, value: previous, undo: true);
      if (!mounted) return;
      widget.onDataChanged();
      if (mounted) {
        dakMessage(context, 'पुराना मान वापस आ गया।');
        await _load();
      }
    } catch (_) {
      if (mounted) dakMessage(context, 'नया बदलाव या त्रुटि मिली। पुराना मान नहीं लिखा गया।');
    }
  }

  @override
  void initState() {
    super.initState();
    _loadView();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  // Dashboard counts cover the entire register, independent of old filters.
  void _showSummary({
    bool receivedToday = false,
    bool dueToday = false,
    bool openOnly = false,
    DakStatus? status,
  }) {
    final today = AppConstants.todayYmd();
    _search.clear();
    _category = null;
    _musannaOnly = false;
    _warrantGroup = null;
    _status = status;
    _openOnly = openOnly;
    _gdEntered = null;
    _from = _to = receivedToday ? today : null;
    _due = dueToday ? today : null;
    _load();
  }

  Future<void> _load({bool append = false}) async {
    _debounce?.cancel();
    final request = ++_request;
    if (widget.caseId == null) {
      unawaited(_loadReconciliation(request, _reconciliationDay));
    }
    setState(() {
      if (!append) {
        _records = [];
        _more = false;
      }
      _busy = true;
      _failed = false;
    });
    try {
      final values = await Future.wait<Object>([
        _repository.summary(),
        _repository.list(
          query: _search.text,
          category: _category,
          musannaOnly: _musannaOnly,
           warrantGroup: _warrantGroup,
          status: _status,
          openOnly: _openOnly,
          gdEntered: _gdEntered,
          newestFirst: _newestFirst,
          receivedFrom: _from,
          receivedTo: _to,
          dueDate: _due,
          caseId: widget.caseId,
          limit: _pageSize,
          offset: append ? _records.length : 0,
        ),
      ]);
      if (!mounted || request != _request) return;
      final page = values[1] as List<DakRecord>;
      setState(() {
        _summary = values[0] as DakSummary;
        _records = append ? [..._records, ...page] : page;
        _more = page.length == _pageSize;
        _busy = false;
      });
    } catch (_) {
      if (mounted && request == _request)
        setState(() {
          _busy = false;
          _failed = true;
        });
    }
  }

  Future<void> _add() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DakFormScreen(
          initialCaseId: widget.caseId,
          onDataChanged: widget.onDataChanged,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _open(DakRecord record) async {
    if (_exporting) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DakDetailScreen(
          dakId: record.id!,
          onDataChanged: widget.onDataChanged,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _openGd() async {
    if (_openingGd || _exporting) return;
    setState(() => _openingGd = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => GdScreen(
            onDataChanged: widget.onDataChanged,
            caseId: widget.caseId,
            initialFrom: _from,
            initialTo: _to,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      if (mounted) setState(() => _openingGd = false);
    }
  }

  Future<void> _dateFilter(bool from) async {
    final value = await pickDakDate(context, (from ? _from : _to) ?? '');
    if (!mounted || value == null) return;
    final start = from ? value : _from;
    final end = from ? _to : value;
    if (start != null && end != null && start.compareTo(end) > 0) {
      dakMessage(context, 'आरंभ तिथि अंतिम तिथि से बाद की नहीं हो सकती।');
      return;
    }
    setState(() {
      if (from)
        _from = value;
      else
        _to = value;
    });
    await _load();
  }

  Future<void> _export(DakExportFormat format) async {
    if (_exporting || _busy) return;
    final query = _search.text;
    final category = _category;
    final musannaOnly = _musannaOnly;
    final warrantGroup = _warrantGroup;
    final status = _status;
    final openOnly = _openOnly;
    final gdEntered = _gdEntered;
    final newestFirst = _newestFirst;
    final from = _from;
    final to = _to;
    final due = _due;
    final caseId = widget.caseId;
    setState(() => _exporting = true);
    try {
      final all = <DakRecord>[];
      while (true) {
        if (!mounted) return;
        final page = await _repository.list(
          query: query,
          category: category,
          musannaOnly: musannaOnly,
           warrantGroup: warrantGroup,
          status: status,
          openOnly: openOnly,
          gdEntered: gdEntered,
          newestFirst: newestFirst,
          receivedFrom: from,
          receivedTo: to,
          dueDate: due,
          caseId: caseId,
          limit: 200,
          offset: all.length,
        );
        all.addAll(page);
        if (all.length > 5000)
          throw const FormatException(
            'रिपोर्ट के लिए तिथि या श्रेणी का फिल्टर लगाकर 5,000 तक डाक चुनें।',
          );
        if (page.length < 200) break;
      }
      if (all.isEmpty) {
        if (mounted) dakMessage(context, 'इन फिल्टर में कोई डाक नहीं है।');
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => DakExportScreen(records: all, initialFormat: format),
        ),
      );
    } on FormatException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'रिपोर्ट नहीं बनी। फिल्टर कम करें और फिर प्रयास करें।',
        );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final applied = <String>[
      if (_musannaOnly) 'मुसन्ना',
      if (_warrantGroup != null) _warrantGroup!,
      if (_category != null) _category!.label,
      if (_openOnly) 'लंबित / प्राप्त',
      if (_gdEntered != null) _gdEntered! ? 'GD में दर्ज' : 'GD में दर्ज होना बाकी',
      if (_status != null) _status!.label,
      if (_from != null) 'से ${AppConstants.formatDisplayDate(_from!)}',
      if (_to != null) 'तक ${AppConstants.formatDisplayDate(_to!)}',
      if (_due != null) 'नियत ${AppConstants.formatDisplayDate(_due!)}',
    ];
    final body = RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('screen-dak'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.caseId != null) Text('केस #${widget.caseId} से जुड़ी डाक'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('dak-add'),
                onPressed: _exporting ? null : _add,
                icon: const Icon(Icons.add),
                label: const Text('नई डाक जोड़ें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('dak-pending-drafts'),
                onPressed: _exporting
                    ? null
                    : () async {
                        await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => DakIntakeScreen(
                              onDataChanged: widget.onDataChanged,
                            ),
                          ),
                        );
                        if (mounted) await _load();
                      },
                icon: const Icon(Icons.drafts_outlined),
                label: const Text('डाक ड्राफ्ट'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('dak-gd-reports'),
                onPressed: _openingGd || _exporting ? null : _openGd,
                icon: const Icon(Icons.article_outlined),
                label: const Text('GD रिपोर्ट'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('dak-search'),
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              labelText: 'डाक खोजें',
              hintText: 'नाम, क्रमांक, अपराध या अपील संख्या',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'खोज साफ़ करें',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _search.clear();
                        _load();
                      },
                    ),
            ),
            onChanged: (_) {
              _debounce?.cancel();
              ++_request;
              setState(() {
                _busy = true;
                _failed = false;
                _records = [];
                _more = false;
              });
              _debounce = Timer(
                const Duration(milliseconds: 300),
                () => _load(),
              );
            },
          ),
          const SizedBox(height: 12),
          if (summary != null && widget.caseId == null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _metric(
                  'आज प्राप्त',
                  summary.receivedToday,
                  () => _showSummary(receivedToday: true),
                ),
                _metric(
                  'लंबित / प्राप्त',
                  summary.pending,
                  () => _showSummary(openOnly: true),
                ),
                _metric(
                  'आज पेशी',
                  summary.dueToday,
                  () => _showSummary(dueToday: true, openOnly: true),
                ),
                _metric(
                  'निस्तारित',
                  summary.disposed,
                  () => _showSummary(status: DakStatus.disposed),
                ),
                _metric('कुल डाक', summary.total, () => _showSummary()),
              ],
            ),
          if (widget.caseId == null && _reconciliation != null)
            Card(child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('दैनिक डाक मिलान • ${AppConstants.formatDisplayDate(_reconciliationDay)}',
                  style: Theme.of(context).textTheme.titleMedium),
                TextButton(onPressed: _chooseReconciliationDay, child: const Text('प्राप्ति तिथि चुनें')),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _metric('प्राप्त', _reconciliation!.total, () => _showReconciliation(null)),
                  _metric('GD में दर्ज', _reconciliation!.entered, () => _showReconciliation(true)),
                  _metric('GD बाकी', _reconciliation!.total - _reconciliation!.entered, () => _showReconciliation(false)),
                ]),
                Text('अलग समीक्षा-लंबित ड्राफ्ट: ${_reconciliation!.reviewPending}'),
                const Text('GD में दर्ज होना कार्यवाही निस्तारित होने से अलग है।'),
              ]),
            )),
          Card(
            child: ExpansionTile(
              key: const PageStorageKey('dak-filters-export'),
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              childrenPadding: const EdgeInsets.all(12),
              title: const Text('फ़िल्टर और रिपोर्ट'),
              subtitle: Text(
                applied.isEmpty
                    ? 'श्रेणी, स्थिति, तारीख • PDF / CSV / Excel'
                    : applied.join(' • '),
              ),
              children: [
                FilterChip(
                  label: const Text('मुसन्ना — सभी पत्र प्रकार'),
                  selected: _musannaOnly,
                  onSelected: (selected) {
                    setState(() {
                      _musannaOnly = selected;
                      if (selected) { _category = null; _warrantGroup = null; }
                    });
                    _load();
                  },
                ),
                Wrap(spacing: 8, children: [
                  for (final group in const ['NBW', 'BW'])
                    FilterChip(label: Text(group), selected: _warrantGroup == group,
                      onSelected: (selected) {
                        setState(() {
                          _warrantGroup = selected ? group : null;
                          if (selected) { _category = null; _musannaOnly = false; }
                        });
                        _load();
                      }),
                ]),
                DropdownButtonFormField<DakCategory?>(
                  key: ValueKey(_category),
                  value: _category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'पत्र प्रकार'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('सभी श्रेणियाँ'),
                    ),
                    for (final category in DakCategory.values)
                      DropdownMenuItem(
                        value: category,
                        child: Text(
                          category.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    setState(() { _category = value; _musannaOnly = false; _warrantGroup = null; });
                    _load();
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey((_status, _openOnly)),
                  value: _openOnly ? 'open' : _status?.name ?? 'all',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'स्थिति'),
                  items: [
                    const DropdownMenuItem(
                      value: 'all',
                      child: Text('सभी स्थितियाँ'),
                    ),
                    const DropdownMenuItem(
                      value: 'open',
                      child: Text('केवल लंबित / प्राप्त'),
                    ),
                    for (final status in DakStatus.values)
                      DropdownMenuItem(
                        value: status.name,
                        child: Text(status.label),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    _openOnly = value == 'open';
                    _status = _openOnly || value == 'all'
                        ? null
                        : DakStatus.values.byName(value);
                    _load();
                  },
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => _dateFilter(true),
                      child: Text(
                        _from == null
                            ? 'प्राप्ति तिथि से'
                            : 'से: ${AppConstants.formatDisplayDate(_from!)}',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => _dateFilter(false),
                      child: Text(
                        _to == null
                            ? 'प्राप्ति तिथि तक'
                            : 'तक: ${AppConstants.formatDisplayDate(_to!)}',
                      ),
                    ),
                    if (_due == null)
                      OutlinedButton(
                        onPressed: () async {
                          final date = await pickDakDate(context, '');
                          if (!mounted || date == null) return;
                          _due = date;
                          _load();
                        },
                        child: const Text('पेशी / नियत तिथि'),
                      ),
                    if (_due != null)
                      Chip(
                        label: Text(
                          'पेशी: ${AppConstants.formatDisplayDate(_due!)}',
                        ),
                        onDeleted: () {
                          setState(() => _due = null);
                          _load();
                        },
                      ),
                    TextButton(
                      onPressed: () => _showSummary(),
                      child: const Text('फिल्टर हटाएँ'),
                    ),
                  ],
                ),
                Wrap(spacing: 8, children: [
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
                  TextButton.icon(
                    icon: Icon(_newestFirst ? Icons.arrow_downward : Icons.arrow_upward),
                    label: Text(_newestFirst ? 'नई डाक पहले' : 'पुरानी डाक पहले'),
                    onPressed: () { setState(() => _newestFirst = !_newestFirst); _load(); },
                  ),
                ]),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _exporting || _busy
                          ? null
                          : () => _export(DakExportFormat.pdf),
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text('PDF रिपोर्ट'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _exporting || _busy
                          ? null
                          : () => _export(DakExportFormat.xlsx),
                      icon: const Icon(Icons.table_view),
                      label: const Text('CSV / Excel'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          RegisterViewControls(settings: _view, labels: _viewColumns,
            defaults: _defaultColumns, onChanged: _setView),
          if (_exporting) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          if (_busy) const LinearProgressIndicator(),
          if (_failed)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    const Text(
                      'डाक पढ़ी नहीं जा सकी। आपका डेटा बदला नहीं गया।',
                    ),
                    TextButton(
                      onPressed: () => _load(),
                      child: const Text('दोबारा प्रयास करें'),
                    ),
                  ],
                ),
              ),
            ),
          if (!_busy && !_failed && _records.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Text(
                'इस सूची में डाक नहीं है। नई डाक जोड़ें या फिल्टर बदलें।',
              ),
            ),
          if (!_failed && _view.table)
            RegisterTable<DakRecord>(
              rows: _records, settings: _view, labels: _viewColumns,
              value: (record, key) => key == 'due_date' || key == 'received_date' || key == 'next_date'
                ? AppConstants.formatDisplayDate(DakExportService.value(record, key))
                : DakExportService.value(record, key),
              onOpen: _open, onEdit: _quickEdit,
              statusColor: (record, context) => record.status.isOpen
                ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          if (!_failed && !_view.table)
            for (final item in _records)
              DakRecordTile(record: item, onTap: () => _open(item),
                onEdit: () => _quickEdit(item)),
          if (_more && !_failed)
            TextButton(
              onPressed: _busy ? null : () => _load(append: true),
              child: const Text('और डाक दिखाएँ'),
            ),
        ],
      ),
    );
    return widget.embedded
        ? body
        : Scaffold(
            appBar: AppBar(title: const Text('डाक')),
            body: body,
          );
  }

  Widget _metric(String label, int count, VoidCallback? tap) => ActionChip(
    label: Text('$label ($count)'),
    onPressed: tap,
    materialTapTargetSize: MaterialTapTargetSize.padded,
  );
}
