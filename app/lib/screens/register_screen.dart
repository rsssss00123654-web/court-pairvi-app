import 'dart:async';
import 'package:flutter/material.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/case_register_tools.dart';
import '../models/case_draft.dart';
import '../utils/constants.dart';
import 'case_detail_screen.dart';
import 'case_form_screen.dart';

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
  final int? year;
  final bool ascending;

  const RegisterFilter({
    this.search = '', this.preset = 'all', this.dateFrom, this.dateTo,
    this.courtName, this.thana, this.caseStage, this.fileCategory,
    this.custodyStatus, this.disposalStatus, this.summonStatus,
    this.year, this.ascending = true,
  });

  RegisterFilter copyWith({
    String? search, String? preset, String? dateFrom, String? dateTo,
    String? courtName, String? thana, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool? ascending,
    bool clearDates = false,
  }) =>
      RegisterFilter(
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
        year: year ?? this.year,
        ascending: ascending ?? this.ascending,
      );
}

class RegisterScreen extends StatefulWidget {
  final RegisterFilter initialFilter;
  final bool initialMissingOnly;
  final VoidCallback onDataChanged;
  const RegisterScreen({super.key, required this.initialFilter, required this.onDataChanged,
    this.initialMissingOnly = false});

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
  Timer? _searchDebounce;
  int _loadRequest = 0;

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _missingOnly = widget.initialMissingOnly;
    _searchCtrl.text = _filter.search;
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
    _searchDebounce = Timer(const Duration(milliseconds: 300), _loadData);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (_draftsMode) {
      await _loadDrafts();
      return;
    }
    if (!mounted) return;
    final request = ++_loadRequest;
    setState(() { _loading = true; _caseLoadError = false; });
    try {
    final db = DatabaseHelper.instance;
    final List<CaseModel> results;
    if (_archivedMode) {
      results = await db.getArchivedCases(query: _filter.search, ascending: _filter.ascending);
    } else if (_recycleBinMode) {
      results = await db.getDeletedCases(query: _filter.search, ascending: _filter.ascending);
    } else {
      String? from = _filter.dateFrom, to = _filter.dateTo;
      var overdueOnly = false;
      if (_filter.preset == 'today') { from = AppConstants.todayYmd(); to = from; }
      else if (_filter.preset == 'week') { from = AppConstants.addDaysYmd(1); to = AppConstants.addDaysYmd(7); }
      else if (_filter.preset == 'days15') { from = AppConstants.todayYmd(); to = AppConstants.addDaysYmd(15); }
      else if (_filter.preset == 'overdue') { overdueOnly = true; }
      results = await db.getFilteredCases(
        query: _filter.search, dateFrom: from, dateTo: to, overdueOnly: overdueOnly,
        courtName: _filter.courtName, thana: _filter.thana, caseStage: _filter.caseStage,
        fileCategory: _filter.fileCategory, custodyStatus: _filter.custodyStatus,
        disposalStatus: _filter.disposalStatus, summonStatus: _filter.summonStatus,
        year: _filter.year, ascending: _filter.ascending,
      );
    }
    if (!mounted || request != _loadRequest) return;
    setState(() { _cases = results; _loading = false; });
    } catch (_) {
      if (mounted && request == _loadRequest) {
        setState(() { _cases = []; _loading = false; _caseLoadError = true; });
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
      _draftsMode = true; _archivedMode = false; _recycleBinMode = false;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  void _showCases() {
    if (!_draftsMode && !_archivedMode && !_recycleBinMode) return;
    setState(() {
      _draftsMode = false; _archivedMode = false; _recycleBinMode = false;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  void _showArchived() {
    if (_archivedMode) return;
    setState(() {
      _draftsMode = false; _archivedMode = true; _recycleBinMode = false;
      _filter = _filter.copyWith(preset: 'all', clearDates: true);
    });
    _loadData();
  }

  void _showRecycleBin() {
    if (_recycleBinMode) return;
    setState(() {
      _draftsMode = false; _archivedMode = false; _recycleBinMode = true;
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
        content: Text('"${draft.title}" ड्राफ्ट स्थायी रूप से हट जाएगा। कोई सक्रिय मुकदमा नहीं हटेगा।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द करें')),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ड्राफ्ट हटा दिया गया।')),
      );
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
                  const Icon(Icons.edit_note, color: AppConstants.primaryColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      draft.title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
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
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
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
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('किस प्रकार की सूचना में जोड़ें?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text('मु.अ.सं. ${c.crimeNo} • ${c.parties}', style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AppConstants.suchnaTypes.map((type) {
                  final active = c.suchnaTag == type;
                  return ChoiceChip(
                    label: Text(type),
                    selected: active,
                    onSelected: (_) => Navigator.pop(ctx, type),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: customCtrl,
                      decoration: const InputDecoration(
                        labelText: 'या नई सूचना श्रेणी लिखें',
                        hintText: 'जैसे: हाईकोर्ट संदर्भ / विशेष अभियान',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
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
                  icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                  label: Text('"${c.suchnaTag}" सूचना से हटाएँ', style: const TextStyle(color: Colors.red)),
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
      final updated = await DatabaseHelper.instance.updateSuchnaTag(c.id!, newTag);
      if (!mounted) return;
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला');
      widget.onDataChanged();
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(newTag.isEmpty
          ? 'मुकदमा सूचना फ़ाइल से हटा दिया गया'
          : 'मुकदमा "$newTag" सूचना फ़ाइल में जुड़ गया')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('सूचना अपडेट नहीं हुई: $e')),
        );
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('सूचना नहीं हटाई जा सकी: $e')),
        );
      }
    }
  }

  List<CaseModel> get _visibleCases => _missingOnly && !_archivedMode && !_recycleBinMode
      ? _cases.where((c) => CaseRegisterTools.missingFields(c).isNotEmpty).toList()
      : _cases;

  Future<void> _advancedFilters() async {
    final thana = TextEditingController(text: _filter.thana ?? '');
    final court = TextEditingController(text: _filter.courtName ?? '');
    final stage = TextEditingController(text: _filter.caseStage ?? '');
    final year = TextEditingController(text: _filter.year?.toString() ?? '');
    final from = TextEditingController(text: _filter.dateFrom ?? '');
    final to = TextEditingController(text: _filter.dateTo ?? '');
    final key = GlobalKey<FormState>();
    try {
      final result = await showDialog<RegisterFilter>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('विस्तृत खोज / फ़िल्टर'),
        content: SingleChildScrollView(child: Form(key: key, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(controller: thana, decoration: const InputDecoration(labelText: 'थाना (पूरा नाम)')),
          TextFormField(controller: court, decoration: const InputDecoration(labelText: 'न्यायालय (पूरा नाम)')),
          TextFormField(controller: stage, decoration: const InputDecoration(labelText: 'केस स्टेज (पूरा नाम)')),
          TextFormField(controller: year, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'वर्ष'),
              validator: (v) => v == null || v.trim().isEmpty || CaseRegisterTools.validYear(int.tryParse(v.trim())) ? null : 'वैध वर्ष लिखें'),
          for (final entry in {'तिथि से (YYYY-MM-DD)': from, 'तिथि तक (YYYY-MM-DD)': to}.entries)
            TextFormField(controller: entry.value, decoration: InputDecoration(labelText: entry.key),
                validator: (v) {
                  if (v != null && v.trim().isNotEmpty && !CaseRegisterTools.validDate(v.trim())) return 'वैध तारीख लिखें';
                  if (from.text.trim().isNotEmpty && to.text.trim().isNotEmpty &&
                      from.text.trim().compareTo(to.text.trim()) > 0) return 'तिथि क्रम गलत है';
                  return null;
                }),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
          FilledButton(onPressed: () {
            if (!key.currentState!.validate()) return;
            Navigator.pop(ctx, RegisterFilter(search: _filter.search, thana: thana.text.trim(),
                courtName: court.text.trim(), caseStage: stage.text.trim(), year: int.tryParse(year.text.trim()),
                dateFrom: from.text.trim(), dateTo: to.text.trim(), ascending: _filter.ascending,
                fileCategory: _filter.fileCategory, custodyStatus: _filter.custodyStatus,
                disposalStatus: _filter.disposalStatus, summonStatus: _filter.summonStatus));
          }, child: const Text('लागू करें')),
        ],
      ));
      if (result != null && mounted) {
        setState(() => _filter = result);
        await _loadData();
      }
    } finally {
      for (final c in [thana, court, stage, year, from, to]) {
        c.dispose();
      }
    }
  }

  Future<void> _bulkEdit() async {
    if (_bulkBusy || _loading || _caseLoadError || _draftsMode || _archivedMode || _recycleBinMode) return;
    final candidates = _visibleCases.where((c) => c.id != null).toList(growable: false);
    if (candidates.isEmpty) return;
    if (candidates.length > CaseRegisterTools.maxBulk) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('पहले फ़िल्टर लगाकर अधिकतम 200 मुकदमे चुनें।')));
      return;
    }
    setState(() => _bulkBusy = true);
    try {
      final selected = <int>{};
      var field = 'file_category';
      var value = AppConstants.fileCategories.first;
      final confirmed = await showDialog<bool>(context: context, builder: (ctx) =>
          StatefulBuilder(builder: (ctx, setDlg) {
        final values = field == 'file_category' ? AppConstants.fileCategories : ['', ...AppConstants.suchnaTypes];
        final affected = candidates.where((c) => selected.contains(c.id) && CaseRegisterTools.fieldValue(c, field) != value).length;
        return AlertDialog(
          title: const Text('समूह संपादन — चयन व पूर्वावलोकन'),
          content: SizedBox(width: 500, child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(value: field, decoration: const InputDecoration(labelText: 'बदलने वाला फ़ील्ड'),
                items: const [
                  DropdownMenuItem(value: 'file_category', child: Text('फाइल श्रेणी')),
                  DropdownMenuItem(value: 'suchna_tag', child: Text('सूचना टैग')),
                ], onChanged: (v) => setDlg(() { field = v!; value = field == 'file_category' ? AppConstants.fileCategories.first : ''; })),
            DropdownButtonFormField<String>(key: ValueKey(field), value: value, isExpanded: true,
                items: values.map((v) => DropdownMenuItem(value: v, child: Text(v.isEmpty ? 'सूचना हटाएँ' : v))).toList(),
                onChanged: (v) => setDlg(() => value = v!)),
            TextButton(onPressed: () => setDlg(() {
              if (selected.length == candidates.length) { selected.clear(); }
              else { selected.addAll(candidates.map((c) => c.id!)); }
            }), child: Text(selected.length == candidates.length ? 'सभी हटाएँ' : 'दिख रहे सभी चुनें')),
            Text('चयनित: ${selected.length} | बदलेंगे: $affected'),
            Flexible(child: ListView.builder(shrinkWrap: true, itemCount: candidates.length, itemBuilder: (_, i) {
              final c = candidates[i];
              final old = CaseRegisterTools.fieldValue(c, field);
              return CheckboxListTile(value: selected.contains(c.id),
                  title: Text('${c.mukadmaNo} | ${c.crimeNo} | ${c.parties}'),
                  subtitle: Text('${old.isEmpty ? "दर्ज नहीं" : old} → ${value.isEmpty ? "दर्ज नहीं" : value}'),
                  onChanged: (v) => setDlg(() {
                    if (v == true) { selected.add(c.id!); }
                    else { selected.remove(c.id); }
                  }));
            })),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द')),
            FilledButton(onPressed: affected == 0 ? null : () => Navigator.pop(ctx, true), child: const Text('पुष्टि व लागू करें')),
          ],
        );
      }));
      if (confirmed != true || !mounted) return;
      final changed = await DatabaseHelper.instance.bulkEditCaseMetadata(field: field, value: value,
          expectedValues: {for (final c in candidates) if (selected.contains(c.id)) c.id!: CaseRegisterTools.fieldValue(c, field)});
      if (!mounted) return;
      widget.onDataChanged();
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$changed मुकदमों में बदलाव सुरक्षित हुआ।')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('समूह बदलाव विफल। सूची ताज़ा करके पुनः प्रयास करें।')));
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: _draftsMode ? 'ड्राफ्ट का नाम, मुकदमा संख्या या पक्षकार खोजें...' : 'क्राइम नं., धारा, अभियुक्त या साक्षी खोजें...',
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) { _filter = _filter.copyWith(search: v); _scheduleSearchLoad(); },
                    ),
                  ),
                  if (!_draftsMode)
                    IconButton(
                      icon: Icon(_filter.ascending ? Icons.arrow_upward : Icons.arrow_downward),
                      onPressed: () { setState(() => _filter = _filter.copyWith(ascending: !_filter.ascending)); _loadData(); },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('मुकदमे'),
                      selected: !_draftsMode && !_archivedMode && !_recycleBinMode,
                      onSelected: (_) => _showCases(),
                    ),
                    ChoiceChip(
                      label: Text('ड्राफ्ट ($_draftCount)'),
                      selected: _draftsMode,
                      onSelected: (_) => _showDrafts(),
                    ),
                    ChoiceChip(
                      label: Text('आर्काइव ($_archivedCount)'),
                      selected: _archivedMode,
                      onSelected: (_) => _showArchived(),
                    ),
                    ChoiceChip(
                      label: Text('रीसायकल बिन ($_recycleBinCount)'),
                      selected: _recycleBinMode,
                      onSelected: (_) => _showRecycleBin(),
                    ),
                    if (!_draftsMode && !_archivedMode && !_recycleBinMode) ...[
                      _chip('सभी', 'all'), _chip('आज', 'today'), _chip('7 दिन', 'week'),
                      _chip('15 दिन', 'days15'), _chip('पिछली तारीख़', 'overdue'),
                      ActionChip(label: const Text('फ़िल्टर'), onPressed: _advancedFilters),
                      FilterChip(label: const Text('अधूरी जानकारी'), selected: _missingOnly,
                          onSelected: (v) => setState(() => _missingOnly = v)),
                      ActionChip(label: const Text('Bulk Edit'), onPressed: _loading || _caseLoadError || _bulkBusy ? null : _bulkEdit),
                      ActionChip(label: const Text('रीसेट'), onPressed: () { _searchCtrl.clear(); setState(() { _filter = const RegisterFilter(); _missingOnly = false; }); _loadData(); }),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _draftsMode
                  ? _draftLoadError
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('ड्राफ्ट लोड नहीं हो सके।'),
                              TextButton(onPressed: _loadData, child: const Text('दोबारा प्रयास करें')),
                            ],
                          ),
                        )
                      : _drafts.isEmpty
                          ? const Center(child: Text('अभी कोई ड्राफ्ट सुरक्षित नहीं है।'))
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: _drafts.length,
                              itemBuilder: (_, i) => _draftCard(_drafts[i]),
                            )
                  : _caseLoadError
                      ? Center(child: TextButton(onPressed: _loadData, child: const Text('सूची लोड नहीं हुई — पुनः प्रयास करें')))
                      : _visibleCases.isEmpty
                      ? const Center(child: Text('कोई मुकदमा नहीं मिला।'))
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _visibleCases.length,
                          itemBuilder: (_, i) => _card(_visibleCases[i]),
                        ),
        ),
      ],
    );
  }

  Widget _chip(String label, String val) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(label), selected: _filter.preset == val,
          onSelected: (_) { setState(() => _filter = _filter.copyWith(preset: val, clearDates: true)); _loadData(); },
        ),
      );

  Future<String?> _askReason({required String title, required String label}) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: controller, autofocus: true, maxLength: 1000, maxLines: 3,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द करें')),
          FilledButton(onPressed: () {
            final value = controller.text.trim();
            if (value.isNotEmpty && value.length <= 1000) Navigator.pop(ctx, value);
          }, child: const Text('जारी रखें')),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _archiveCase(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(title: 'निस्तारित मुकदमा आर्काइव करें', label: 'आर्काइव का कारण *');
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.archiveCase(c.id!, reason: reason);
      widget.onDataChanged(); await _loadData(); await _loadDraftCount();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('मुकदमा आर्काइव नहीं हुआ: $e')));
    }
  }

  Future<void> _unarchiveCase(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(title: 'आर्काइव से वापस लाएँ', label: 'वापस लाने का कारण *');
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.unarchiveCase(c.id!, reason: reason);
      widget.onDataChanged(); await _loadData(); await _loadDraftCount();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('आर्काइव से वापस नहीं आया: $e')));
    }
  }

  Future<void> _moveCaseToRecycleBin(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(title: 'मुकदमा रीसायकल बिन में भेजें', label: 'हटाने का कारण *');
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.deleteCase(c.id!, reason: reason);
      widget.onDataChanged(); await _loadData(); await _loadDraftCount();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('मुकदमा रीसायकल बिन में नहीं गया: $e')));
    }
  }

  Future<void> _restoreCase(CaseModel c) async {
    if (c.id == null) return;
    final reason = await _askReason(title: 'रीसायकल बिन से Restore करें', label: 'Restore का कारण *');
    if (reason == null || !mounted) return;
    try {
      await DatabaseHelper.instance.restoreCase(c.id!, reason: reason);
      widget.onDataChanged(); await _loadData(); await _loadDraftCount();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Restore नहीं हुआ: $e')));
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
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('यह क्रिया वापस नहीं होगी। केस, सुनवाई, गवाह, आरोपी और अटैचमेंट स्थायी रूप से हटेंगे। Audit रिकॉर्ड बना रहेगा।'),
              const SizedBox(height: 10),
              TextField(controller: phraseCtrl,
                decoration: const InputDecoration(labelText: 'पुष्टि के लिए PERMANENTLY DELETE लिखें', border: OutlineInputBorder()),
                onChanged: (_) => setDlg(() {})),
              const SizedBox(height: 10),
              TextField(controller: reasonCtrl, maxLength: 1000, maxLines: 2,
                decoration: const InputDecoration(labelText: 'स्थायी हटाने का कारण *', border: OutlineInputBorder()),
                onChanged: (_) => setDlg(() {})),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द करें')),
            FilledButton(
              onPressed: phraseCtrl.text.trim() == 'PERMANENTLY DELETE' && reasonCtrl.text.trim().isNotEmpty
                  ? () => Navigator.pop(ctx, {'phrase': phraseCtrl.text.trim(), 'reason': reasonCtrl.text.trim()})
                  : null,
              child: const Text('स्थायी रूप से हटाएँ'),
            ),
          ],
        ),
      ),
    );
    phraseCtrl.dispose(); reasonCtrl.dispose();
    if (result == null || !mounted) {
      return;
    }
    try {
      await DatabaseHelper.instance.purgeCase(c.id!,
        confirmationPhrase: result['phrase']!, reason: result['reason']!);
      widget.onDataChanged(); await _loadData(); await _loadDraftCount();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('मुकदमा और संबंधित फ़ाइलें स्थायी रूप से हटा दी गईं।')),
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
    final canArchive = AppConstants.disposalOptions.contains(c.disposalStatus) && c.disposalStatus != 'लंबित';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Chip(label: Text(c.courtName), visualDensity: VisualDensity.compact),
            const SizedBox(width: 6),
            Chip(label: Text(c.custodyStatus), visualDensity: VisualDensity.compact),
            if (_archivedMode) const Chip(label: Text('आर्काइव')),
            if (_recycleBinMode) const Chip(label: Text('रीसायकल बिन')),
            const Spacer(),
            Text(CaseRegisterTools.validDate(c.nextDate) ? AppConstants.formatDisplayDate(c.nextDate) : 'तिथि अज्ञात',
              style: const TextStyle(fontWeight: FontWeight.bold, color: AppConstants.accentColor)),
          ]),
          if (inSuchna) Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Chip(
              avatar: const Icon(Icons.check_circle, size: 16, color: Colors.green),
              label: Text('सूचना: ${c.suchnaTag}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
              backgroundColor: Colors.green.shade50, visualDensity: VisualDensity.compact),
          ),
          if (c.parties.isNotEmpty) Text(c.parties, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          Text('मु.सं. ${c.mukadmaNo} | अ.सं. ${c.crimeNo} (${c.year}) | ${c.sections}'),
          Text('स्टेज: ${c.caseStage} | स्थिति: ${c.disposalStatus}'),
          if (missing.isNotEmpty) Text('अधूरी जानकारी: ${missing.join(', ')}', style: const TextStyle(color: Colors.deepOrange)),
          Wrap(spacing: 6, runSpacing: 4, children: [
            Chip(label: Text('प्राथमिकता: ${c.priorityLabel}'), visualDensity: VisualDensity.compact),
            if (c.disposalStatus == 'लंबित') Chip(label: Text('लंबित अवधि: ${c.pendingAgeLabel()}'), visualDensity: VisualDensity.compact),
          ]),
          if (c.priorityReason.isNotEmpty) Text('प्राथमिकता का कारण: ${c.priorityReason}', maxLines: 2, overflow: TextOverflow.ellipsis),
          const Divider(),
          Wrap(spacing: 8, runSpacing: 6, children: [
            FilledButton.tonal(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CaseDetailScreen(
                caseItem: c, onUpdated: () { widget.onDataChanged(); _loadData(); },
              ))),
              child: const Text('पत्रावली / गवाह')),
            if (isLiveList) ...[
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: inSuchna ? Colors.green.shade100 : Colors.amber.shade100,
                  foregroundColor: inSuchna ? Colors.green.shade900 : Colors.brown.shade900),
                onPressed: () => _openSuchnaPicker(c),
                icon: Icon(inSuchna ? Icons.check : Icons.assignment_add, size: 16),
                label: Text(inSuchna ? 'सूचना बदलें ✓' : 'सूचना जोड़ें')),
              if (inSuchna) IconButton(
                tooltip: 'सूचना से हटाएँ',
                icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                onPressed: () => _clearSuchnaTag(c)),
              OutlinedButton(
                onPressed: () async {
                  final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CaseFormScreen(existingCase: c)));
                  if (saved == true) { widget.onDataChanged(); _loadData(); }
                },
                child: const Text('एडिट')),
              if (canArchive) OutlinedButton.icon(
                onPressed: () => _archiveCase(c),
                icon: const Icon(Icons.archive_outlined), label: const Text('आर्काइव')),
              OutlinedButton.icon(
                onPressed: () => _moveCaseToRecycleBin(c),
                icon: const Icon(Icons.delete_outline), label: const Text('रीसायकल बिन')),
            ],
            if (_archivedMode) ...[
              OutlinedButton.icon(
                onPressed: () => _unarchiveCase(c),
                icon: const Icon(Icons.unarchive_outlined), label: const Text('आर्काइव से वापस')),
              OutlinedButton.icon(
                onPressed: () => _moveCaseToRecycleBin(c),
                icon: const Icon(Icons.delete_outline), label: const Text('रीसायकल बिन')),
            ],
            if (_recycleBinMode) ...[
              FilledButton.icon(
                onPressed: () => _restoreCase(c),
                icon: const Icon(Icons.restore), label: const Text('Restore')),
              OutlinedButton.icon(
                onPressed: () => _purgeCase(c),
                icon: const Icon(Icons.delete_forever), label: const Text('स्थायी हटाएँ')),
            ],
          ]),
        ]),
      ),
    );
  }
}
