import 'dart:async';

import 'package:flutter/material.dart';

import '../models/gd_report.dart';
import '../utils/constants.dart';
import '../utils/gd_text_builder.dart';
import '../utils/gd_sentence_templates.dart';
import 'dak_widgets.dart';
import 'gd_ui.dart';

class GdSourceChoice {
  const GdSourceChoice({
    required this.items,
    required this.from,
    required this.to,
  });
  final List<GdReportItem> items;
  final String from;
  final String to;
}

class GdSourcePicker extends StatefulWidget {
  const GdSourcePicker({
    super.key,
    required this.actions,
    required this.initialItems,
    required this.from,
    required this.to,
    this.caseId,
  });
  final GdUiActions actions;
  final List<GdReportItem> initialItems;
  final String from;
  final String to;
  final int? caseId;

  @override
  State<GdSourcePicker> createState() => _GdSourcePickerState();
}

class _GdSourcePickerState extends State<GdSourcePicker> {
  static const _pageSize = 40;
  final _search = TextEditingController();
  final _picked = <int, GdReportItem>{};
  final _generatedText = <int, String>{};
  List<GdSourceCandidate> _rows = [];
  late String _from, _to;
  GdSourceFilter _filter = GdSourceFilter.pending;
  Timer? _debounce;
  bool _busy = true, _more = false, _failed = false;
  bool _returned = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _from = widget.from;
    _to = widget.to;
    for (final item in widget.initialItems) {
      _picked[item.sourceDakId] = item;
    }
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    _debounce?.cancel();
    final request = ++_request;
    if (!append) {
      _rows = [];
      _generatedText.clear();
      _more = false;
    }
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final rows = await widget.actions.sources(
        receivedFrom: _from,
        receivedTo: _to,
        filter: _filter,
        query: _search.text,
        caseId: widget.caseId,
        limit: _pageSize,
        offset: append ? _rows.length : 0,
      );
      final generated = await GdSentenceTemplates.prepareSources(rows.map((row) => row.record));
      if (!mounted || request != _request) return;
      setState(() {
        _generatedText.addAll(generated);
        _rows = append ? [..._rows, ...rows] : rows;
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

  Future<void> _date(bool from) async {
    final value = await pickDakDate(context, from ? _from : _to);
    if (!mounted || value == null) return;
    final start = from ? value : _from;
    final end = from ? _to : value;
    if (start.compareTo(end) > 0) {
      dakMessage(context, 'आरंभ तिथि अंतिम तिथि से बाद की नहीं हो सकती।');
      return;
    }
    setState(() {
      _from = start;
      _to = end;
    });
    await _load();
  }

  void _toggle(GdSourceCandidate row, bool selected) {
    final id = row.record.id!;
    if (!selected) {
      setState(() => _picked.remove(id));
      return;
    }
    if (_picked.containsKey(id)) return;
    if (_picked.length >= GdReport.maxItems) {
      dakMessage(
        context,
        'एक रिपोर्ट में अधिकतम ${GdReport.maxItems} सूचनाएँ चुनें।',
      );
      return;
    }
    final information = _generatedText[id] ?? GdTextBuilder.information(row.record);
    if (information.trim().isEmpty) {
      dakMessage(context, 'इस डाक में पहले सूचना या विवरण लिखें।');
      return;
    }
    setState(() {
      _picked[id] = GdReportItem.fromDak(
        row.record,
        informationText: information,
        position: _picked.length,
      );
    });
  }

  void _done() {
    if (_busy || _returned) return;
    _returned = true;
    final items = _picked.values.toList();
    var from = _from;
    var to = _to;
    for (final item in items) {
      if (item.receivedDate.compareTo(from) < 0) from = item.receivedDate;
      if (item.receivedDate.compareTo(to) > 0) to = item.receivedDate;
    }
    Navigator.of(context).pop(
      GdSourceChoice(
        items: [
          for (var i = 0; i < items.length; i++) items[i].copyWith(position: i),
        ],
        from: from,
        to: to,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('GD के लिए डाक चुनें')),
    body: ListView(
      key: const ValueKey('gd-source-list'),
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'चुनी सूचनाओं का यही पाठ रिपोर्ट में जाएगा। पूरी जानकारी पढ़कर चयन करें।',
        ),
        if (widget.caseId != null) Text('केस #${widget.caseId} से जुड़ी डाक'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => _date(true),
              child: Text('से: ${AppConstants.formatDisplayDate(_from)}'),
            ),
            OutlinedButton(
              onPressed: () => _date(false),
              child: Text('तक: ${AppConstants.formatDisplayDate(_to)}'),
            ),
            TextButton(
              key: const ValueKey('gd-sources-today'),
              onPressed: () {
                setState(() => _from = _to = AppConstants.todayYmd());
                _load();
              },
              child: const Text('आज की डाक'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<GdSourceFilter>(
          key: const ValueKey('gd-source-filter'),
          value: _filter,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'GD की स्थिति'),
          items: const [
            DropdownMenuItem(
              value: GdSourceFilter.pending,
              child: Text(
                'GD में अभी दर्ज नहीं',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            DropdownMenuItem(
              value: GdSourceFilter.entered,
              child: Text(
                'GD में पहले दर्ज',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            DropdownMenuItem(value: GdSourceFilter.all, child: Text('सभी डाक')),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() => _filter = value);
            _load();
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          decoration: const InputDecoration(
            labelText: 'क्रमांक, नाम या सूचना खोजें',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (_) {
            _debounce?.cancel();
            ++_request;
            setState(() {
              _busy = true;
              _failed = false;
              _rows = [];
              _more = false;
            });
            _debounce = Timer(const Duration(milliseconds: 300), _load);
          },
        ),
        ExpansionTile(
          title: Text('चुनी सूचनाएँ (${_picked.length})'),
          children: [
            for (final item in _picked.values.toList())
              ListTile(
                title: Text(item.sourceSerial),
                subtitle: Text(
                  item.informationText,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: 'चयन हटाएँ',
                  onPressed: () =>
                      setState(() => _picked.remove(item.sourceDakId)),
                  icon: const Icon(Icons.close),
                ),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_failed)
          Column(
            children: [
              const Text('डाक नहीं पढ़ी जा सकी। आपका चयन सुरक्षित है।'),
              TextButton(
                onPressed: () => _load(),
                child: const Text('फिर प्रयास करें'),
              ),
            ],
          ),
        if (!_busy && !_failed && _rows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('इन तिथियों और स्थिति में कोई डाक नहीं है।'),
          ),
        for (final row in _rows)
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CheckboxListTile(
                  key: ValueKey('gd-source-${row.record.id}'),
                  value: _picked.containsKey(row.record.id),
                  onChanged: _busy ? null : (value) => _toggle(row, value == true),
                  title: Text(
                    '${row.record.serialNumber} • ${row.record.title}',
                  ),
                  subtitle: Text(
                    '${row.record.mainCategoryLabel} • ${row.record.letterTypeLabel}\nप्राप्त: ${AppConstants.formatDisplayDate(row.record.receivedDate)}',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (row.isEntered)
                        Text(
                          'पहले दर्ज: ${row.enteredReportIds.map((id) => 'रिपोर्ट #$id').join(', ')}',
                        ),
                      if (row.record.informationText.trim().isEmpty)
                        const Text('यह पाठ डाक के भरे फ़ील्ड से तैयार हुआ है।'),
                      if (_picked[row.record.id] != null &&
                          _picked[row.record.id]!.sourceUpdatedAt !=
                              row.record.updatedAt)
                        const Text(
                          'डाक बदल चुकी है। नया पाठ लेने के लिए चयन हटाकर दोबारा चुनें।',
                        ),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('पूरी सूचना पढ़ें'),
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: SelectableText(
                              _picked[row.record.id]?.informationText ??
                                  _generatedText[row.record.id] ??
                                  GdTextBuilder.information(row.record),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (_more)
          TextButton(
            onPressed: _busy ? null : () => _load(append: true),
            child: const Text('और डाक दिखाएँ'),
          ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton.icon(
          key: const ValueKey('gd-sources-confirm'),
          onPressed: _busy ? null : _done,
          icon: const Icon(Icons.check),
          label: Text('${_picked.length} सूचनाओं का चयन रखें'),
        ),
      ),
    ),
  );
}
