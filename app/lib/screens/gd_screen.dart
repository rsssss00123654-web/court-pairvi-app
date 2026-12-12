import 'dart:async';

import 'package:flutter/material.dart';

import '../models/gd_report.dart';
import '../utils/constants.dart';
import 'dak_widgets.dart';
import 'gd_editor_screen.dart';
import 'gd_ui.dart';

class GdScreen extends StatefulWidget {
  const GdScreen({
    super.key,
    required this.onDataChanged,
    this.caseId,
    this.initialFrom,
    this.initialTo,
    this.actions,
  });
  final VoidCallback onDataChanged;
  final int? caseId;
  final String? initialFrom, initialTo;
  final GdUiActions? actions;

  @override
  State<GdScreen> createState() => _GdScreenState();
}

class _GdScreenState extends State<GdScreen> {
  static const _pageSize = 40;
  final _search = TextEditingController();
  Timer? _debounce;
  GdReportStatus? _status;
  String? _from, _to;
  List<GdReport> _reports = [];
  bool _busy = true, _failed = false, _more = false, _opening = false;
  int _request = 0;
  GdUiActions get _actions => widget.actions ?? GdUiActions.live;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    final request = ++_request;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final rows = await _actions.list(
        status: _status,
        reportFrom: _from,
        reportTo: _to,
        query: _search.text,
        limit: _pageSize,
        offset: append ? _reports.length : 0,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _reports = append ? [..._reports, ...rows] : rows;
        _more = rows.length == _pageSize;
        _busy = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  Future<void> _open([GdReport? report]) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => GdEditorScreen(
            reportId: report?.id,
            initialFrom: widget.initialFrom,
            initialTo: widget.initialTo,
            sourceCaseId: widget.caseId,
            onDataChanged: widget.onDataChanged,
            actions: _actions,
          ),
        ),
      );
      if (mounted) await _load();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _date(bool from) async {
    final value = await pickDakDate(
      context,
      (from ? _from : _to) ?? AppConstants.todayYmd(),
    );
    if (!mounted || value == null) return;
    final start = from ? value : _from;
    final end = from ? _to : value;
    if (start != null && end != null && start.compareTo(end) > 0) {
      dakMessage(context, 'आरंभ तिथि अंतिम तिथि से बाद की नहीं हो सकती।');
      return;
    }
    setState(() {
      _from = start;
      _to = end;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('GD रिपोर्ट')),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('screen-gd'),
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'डाक की सूचना से सादा रिपोर्ट पृष्ठ तैयार करें। सुरक्षित ड्राफ्ट और दर्ज रिपोर्ट का इतिहास यहाँ है।',
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const ValueKey('gd-new'),
              onPressed: _opening ? null : () => _open(),
              icon: const Icon(Icons.add),
              label: const Text('नई GD रिपोर्ट'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('gd-history-search'),
            controller: _search,
            decoration: const InputDecoration(
              labelText: 'GD संख्या, सूचना या रिपोर्ट पाठ खोजें',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 300), _load);
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<GdReportStatus?>(
            key: const ValueKey('gd-history-status'),
            value: _status,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'रिपोर्ट की स्थिति'),
            items: [
              const DropdownMenuItem(value: null, child: Text('सभी रिपोर्ट')),
              for (final status in GdReportStatus.values)
                DropdownMenuItem(
                  value: status,
                  child: Text(
                    status.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) {
              setState(() => _status = value);
              _load();
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => _date(true),
                child: Text(
                  _from == null
                      ? 'रिपोर्ट तिथि से'
                      : 'से: ${AppConstants.formatDisplayDate(_from!)}',
                ),
              ),
              OutlinedButton(
                onPressed: () => _date(false),
                child: Text(
                  _to == null
                      ? 'रिपोर्ट तिथि तक'
                      : 'तक: ${AppConstants.formatDisplayDate(_to!)}',
                ),
              ),
              TextButton(
                onPressed: () {
                  _debounce?.cancel();
                  _search.clear();
                  setState(() {
                    _from = _to = null;
                    _status = null;
                  });
                  _load();
                },
                child: const Text('फिल्टर हटाएँ'),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_failed) ...[
            const Text('रिपोर्ट का इतिहास नहीं पढ़ा जा सका।'),
            TextButton(
              onPressed: () => _load(),
              child: const Text('फिर प्रयास करें'),
            ),
          ],
          if (!_busy && !_failed && _reports.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('इन फिल्टर में कोई रिपोर्ट नहीं है।'),
            ),
          for (final report in _reports)
            Card(
              child: ListTile(
                key: ValueKey('gd-report-${report.id}'),
                onTap: _opening ? null : () => _open(report),
                title: Text(
                  'रिपोर्ट #${report.id} • ${AppConstants.formatDisplayDate(report.reportDate)}',
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${report.status.label} • ${report.items.length} सूचनाएँ${report.gdNumber.isEmpty ? '' : ' • GD ${report.gdNumber}'}',
                    ),
                    if (report.bodyText.isNotEmpty)
                      Text(
                        report.bodyText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
          if (_more)
            TextButton(
              onPressed: _busy ? null : () => _load(append: true),
              child: const Text('और रिपोर्ट दिखाएँ'),
            ),
        ],
      ),
    ),
  );
}
