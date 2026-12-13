import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../models/gd_report.dart';
import '../utils/constants.dart';
import '../utils/gd_text_builder.dart';
import 'dak_widgets.dart';
import 'dak_detail_screen.dart';
import 'gd_source_picker.dart';
import 'gd_ui.dart';

class GdEditorScreen extends StatefulWidget {
  const GdEditorScreen({
    super.key,
    required this.onDataChanged,
    this.reportId,
    this.initialDraft,
    this.initialFrom,
    this.initialTo,
    this.sourceCaseId,
    this.correctionOf,
    this.actions,
  });
  final VoidCallback onDataChanged;
  final int? reportId;
  final GdReport? initialDraft;
  final String? initialFrom, initialTo;
  final int? sourceCaseId, correctionOf;
  final GdUiActions? actions;

  @override
  State<GdEditorScreen> createState() => _GdEditorScreenState();
}

class _GdEditorScreenState extends State<GdEditorScreen> {
  final _body = TextEditingController();
  late GdReport _report;
  bool _busy = false, _dirty = false, _allowPop = false, _leaving = false;
  bool _applying = false, _needsReload = false, _missing = false;
  String _error = '';

  GdUiActions get _actions => widget.actions ?? GdUiActions.live;
  bool get _draft => _report.status == GdReportStatus.draft;
  bool get _editable => _draft && !_busy && !_needsReload && !_missing;

  @override
  void initState() {
    super.initState();
    final today = AppConstants.todayYmd();
    _report =
        widget.initialDraft ??
        GdReport(
          reportDate: today,
          rangeFrom: widget.initialFrom ?? widget.initialTo ?? today,
          rangeTo: widget.initialTo ?? widget.initialFrom ?? today,
        );
    _body.text = _report.bodyText;
    _dirty =
        _report.id == null &&
        (_report.items.isNotEmpty || _report.bodyText.isNotEmpty);
    _body.addListener(() {
      if (!_applying && mounted && !_dirty) setState(() => _dirty = true);
    });
    if (widget.reportId != null) {
      _needsReload = true;
      _reload();
    }
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _notify() {
    try {
      widget.onDataChanged();
    } catch (_) {
      // A host route refresh cannot change an already committed report.
    }
  }

  void _apply(GdReport report) {
    _applying = true;
    _body.text = report.bodyText;
    _applying = false;
    setState(() {
      _report = report;
      _dirty = false;
      _needsReload = false;
      _missing = false;
      _error = '';
    });
  }

  Future<void> _readSaved(int id) async {
    final report = await _actions.get(id);
    if (!mounted) return;
    if (report == null) {
      setState(() {
        _missing = true;
        _needsReload = true;
        _error = 'यह रिपोर्ट अब उपलब्ध नहीं है।';
      });
      return;
    }
    _apply(report);
  }

  Future<void> _reload() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (_dirty &&
          !await confirmDakAction(
            context,
            title: 'सुरक्षित रिपोर्ट दोबारा खोलें?',
            message: 'अभी के असुरक्षित बदलाव हट जाएँगे। ज़रूरत हो तो पहले पाठ कॉपी कर लें।',
            action: 'दोबारा खोलें',
          ))
        return;
      if (!mounted) return;
      final id = _report.id ?? widget.reportId;
      if (id != null) await _readSaved(id);
    } catch (_) {
      if (mounted)
        setState(() => _error = 'रिपोर्ट नहीं पढ़ी जा सकी। फिर प्रयास करें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _pop() {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  Future<void> _leave() async {
    if (_busy || _leaving) return;
    _leaving = true;
    try {
      if (_dirty &&
          !await confirmDakAction(
            context,
            title: 'बिना ड्राफ्ट सुरक्षित किए लौटें?',
            message: 'अभी का संपादित पाठ और चयन हट जाएगा। पहले से सुरक्षित रिपोर्ट बनी रहेगी।',
            action: 'बदलाव छोड़ें',
          ))
        return;
      if (mounted) _pop();
    } finally {
      _leaving = false;
    }
  }

  GdReport _snapshot() => _report.copyWith(bodyText: _body.text);

  Future<void> _persist() async {
    final snapshot = _snapshot();
    snapshot.validate();
    final id = await _actions.saveDraft(snapshot);
    if (!mounted) return;
    // The commit has happened. Lock further writes until its new concurrency
    // token is read, including when that read fails after a successful save.
    setState(() {
      _report = snapshot.copyWith(id: id);
      _dirty = false;
      _needsReload = true;
      _error = 'ड्राफ्ट सुरक्षित है। उसकी स्थिति दोबारा पढ़ी जा रही है।';
    });
    _notify();
    await _readSaved(id);
  }

  void _failure(Object error, String fallback) {
    final message = error is GdReportException
        ? error.message
        : error is FormatException
        ? error.message
        : fallback;
    if (mounted) {
      setState(() => _error = message);
      dakMessage(context, message);
    }
  }

  Future<void> _save() async {
    if (!_editable) return;
    setState(() => _busy = true);
    try {
      await _persist();
      if (mounted && !_needsReload)
        dakMessage(context, 'GD ड्राफ्ट सुरक्षित है।');
    } catch (error) {
      _failure(
        error,
        _needsReload
            ? 'ड्राफ्ट सुरक्षित है। स्थिति दोबारा पढ़ने के लिए “दोबारा खोलें” चुनें।'
            : 'ड्राफ्ट सुरक्षित नहीं हुआ। आपका पाठ यहीं है।',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _date() async {
    if (!_editable) return;
    setState(() => _busy = true);
    try {
      final date = await pickDakDate(context, _report.reportDate);
      if (mounted && date != null)
        setState(() {
          _report = _report.copyWith(reportDate: date);
          _dirty = true;
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _replaceSources(
    List<GdReportItem> items,
    String from,
    String to,
  ) async {
    final text = GdTextBuilder.combine(
      items.map((item) => item.informationText),
    );
    if (_body.text.isNotEmpty &&
        _body.text != text &&
        !await confirmDakAction(
          context,
          title: 'चुनी सूचनाओं से पाठ फिर तैयार करें?',
          message: 'रिपोर्ट में अभी लिखा पाठ चुनी सूचनाओं के पाठ से बदल जाएगा। अपने किए संपादन पहले जाँच लें।',
          action: 'पाठ फिर तैयार करें',
        ))
      return;
    if (!mounted) return;
    _body.text = text;
    setState(() {
      _report = _report.copyWith(items: items, rangeFrom: from, rangeTo: to);
      _dirty = true;
    });
  }

  Future<void> _pickSources() async {
    if (!_editable) return;
    setState(() => _busy = true);
    try {
      final choice = await Navigator.of(context).push<GdSourceChoice>(
        MaterialPageRoute(
          builder: (_) => GdSourcePicker(
            actions: _actions,
            initialItems: _report.items,
            from: _report.rangeFrom,
            to: _report.rangeTo,
            caseId: widget.sourceCaseId,
          ),
        ),
      );
      if (!mounted || choice == null) return;
      await _replaceSources(choice.items, choice.from, choice.to);
    } catch (error) {
      _failure(error, 'सूचनाएँ नहीं ली जा सकीं। पहले का पाठ सुरक्षित है।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rebuild({int? source, int? destination}) async {
    if (!_editable) return;
    setState(() => _busy = true);
    try {
      final items = _report.items.toList();
      if (source != null && destination != null) {
        final item = items.removeAt(source);
        items.insert(destination, item);
      }
      await _replaceSources(
        [for (var i = 0; i < items.length; i++) items[i].copyWith(position: i)],
        _report.rangeFrom,
        _report.rangeTo,
      );
    } catch (error) {
      _failure(error, 'रिपोर्ट का पाठ फिर तैयार नहीं हुआ।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _output(String action) async {
    if (_busy || _missing) return;
    final text = _body.text;
    if (text.trim().isEmpty) {
      dakMessage(context, 'पहले रिपोर्ट का पाठ तैयार करें।');
      return;
    }
    setState(() => _busy = true);
    try {
      if (action == 'copy') {
        await _actions.copyText(text);
        if (mounted) dakMessage(context, 'रिपोर्ट का पाठ कॉपी हुआ।');
      } else if (action == 'share') {
        await _actions.sharePdf(text);
      } else if (action == 'print') {
        await _actions.printPdf(text);
      } else {
        final bytes = await _actions.pdf(text);
        if (!mounted) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('GD का PDF पूर्वावलोकन')),
              body: PdfPreview(
                build: (_) async => bytes,
                allowPrinting: false,
                allowSharing: false,
                canChangePageFormat: false,
                canChangeOrientation: false,
                canDebug: false,
              ),
            ),
          ),
        );
      }
    } catch (error) {
      _failure(error, 'रिपोर्ट का यह कार्य पूरा नहीं हुआ। फिर प्रयास करें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markEntered() async {
    if (!_editable) return;
    if (_body.text.trim().isEmpty || _report.items.isEmpty) {
      dakMessage(context, 'पहले डाक चुनकर रिपोर्ट का पूरा पाठ जाँचें।');
      return;
    }
    setState(() => _busy = true);
    try {
      if (_dirty || _report.id == null) await _persist();
      if (!mounted || _needsReload || _missing) return;
      var conflicts = await _actions.conflictsForReport(_report.id!);
      final changedSources = await _actions.changedSourceSerials(_report.id!);
      if (!mounted) return;
      final confirmation = await showDialog<_GdEntryConfirmation>(
        context: context,
        builder: (_) => _GdEntryDialog(
          report: _report,
          conflicts: conflicts,
          changedSources: changedSources,
        ),
      );
      if (!mounted || confirmation == null) return;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await _actions.markEntered(
            _report.id!,
            expectedUpdatedAt: _report.updatedAt,
            gdNumber: confirmation.number,
            enteredAtUtc: confirmation.time,
            acknowledgedConflictingReportIds: conflicts,
          );
          if (!mounted) return;
          _needsReload = true;
          _notify();
          await _readSaved(_report.id!);
          if (mounted && !_needsReload)
            dakMessage(context, 'रिपोर्ट GD में दर्ज चिह्नित है।');
          return;
        } on GdReportException catch (error) {
          if (error.code != 'duplicate_sources' || attempt == 2) rethrow;
          conflicts = error.conflictingReportIds;
          if (!mounted ||
              !await confirmDakAction(
                context,
                title: 'इसी डाक की दूसरी रिपोर्ट दर्ज है',
                message:
                    'स्थिति बदल गई है। ${conflicts.map((id) => 'रिपोर्ट #$id').join(', ')} में यही डाक दर्ज चिह्नित है। वास्तविक GD में अलग प्रविष्टि की पुष्टि होने पर ही आगे बढ़ें।',
                action: 'दोहराव जाँच लिया, आगे बढ़ें',
              ))
            return;
          if (!mounted) return;
        }
      }
    } catch (error) {
      _failure(
        error,
        'GD की स्थिति नहीं बदली जा सकी। सुरक्षित स्थिति दोबारा जाँचें।',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    if (!_editable || _report.id == null) return;
    setState(() => _busy = true);
    try {
      if (!await confirmDakAction(
            context,
            title: 'GD ड्राफ्ट हटाएँ?',
            message: 'यह सुरक्षित ड्राफ्ट और अभी के बदलाव हटेंगे। मूल डाक बनी रहेगी।',
            action: 'ड्राफ्ट हटाएँ',
          ) ||
          !mounted)
        return;
      await _actions.deleteDraft(
        _report.id!,
        expectedUpdatedAt: _report.updatedAt,
      );
      _notify();
      if (mounted) {
        _dirty = false;
        _pop();
      }
    } catch (error) {
      _failure(error, 'ड्राफ्ट नहीं हट सका। स्थिति दोबारा जाँचें।');
    } finally {
      if (mounted && !_allowPop) setState(() => _busy = false);
    }
  }

  Future<void> _voidEntered() async {
    if (_busy || _needsReload || _report.status != GdReportStatus.entered)
      return;
    setState(() => _busy = true);
    try {
      final reason = await showDialog<String>(
        context: context,
        builder: (_) => const _GdVoidDialog(),
      );
      if (!mounted || reason == null) return;
      await _actions.voidEntered(
        _report.id!,
        expectedUpdatedAt: _report.updatedAt,
        reason: reason,
      );
      if (!mounted) return;
      _needsReload = true;
      _notify();
      await _readSaved(_report.id!);
    } catch (error) {
      _failure(error, 'रिपोर्ट का दर्ज चिह्न नहीं बदला। स्थिति दोबारा जाँचें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _correction() async {
    if (_busy || _needsReload || _draft) return;
    setState(() => _busy = true);
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => GdEditorScreen(
            initialDraft: _report.copyAsDraft(
              reportDate: AppConstants.todayYmd(),
            ),
            correctionOf: _report.id,
            onDataChanged: widget.onDataChanged,
            actions: _actions,
          ),
        ),
      );
      if (mounted) await _readSaved(_report.id!);
    } catch (error) {
      _failure(error, 'सुधार का ड्राफ्ट नहीं खुला।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: _allowPop,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _leave();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _report.id == null ? 'नई GD रिपोर्ट' : 'GD रिपोर्ट #${_report.id}',
        ),
      ),
      body: ListView(
        key: const ValueKey('gd-editor'),
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          Text(
            _report.status.label,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (_dirty) const Text('असुरक्षित बदलाव'),
          if (_error.isNotEmpty) ...[
            Text(
              _error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            if (_report.id != null || widget.reportId != null)
              TextButton(
                onPressed: _busy ? null : _reload,
                child: const Text('दोबारा खोलें'),
              ),
          ],
          if (widget.correctionOf != null && _draft)
            Text(
              'रिपोर्ट #${widget.correctionOf} से सुधार का नया ड्राफ्ट। पुरानी रिपोर्ट और उसका दर्ज चिह्न अपने आप नहीं बदलेंगे।',
            ),
          if (_draft)
            const Text(
              'ड्राफ्ट सुरक्षित करने, कॉपी या PDF निकालने से रिपोर्ट GD में दर्ज चिह्नित नहीं होती।',
            ),
          const Text(
            'चयन के समय की सूचना इस रिपोर्ट में सुरक्षित है। बाद में मूल डाक बदलने से रिपोर्ट का पाठ अपने आप नहीं बदलेगा।',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _editable ? _date : null,
            icon: const Icon(Icons.calendar_today),
            label: Text(
              'रिपोर्ट तिथि: ${AppConstants.formatDisplayDate(_report.reportDate)}',
            ),
          ),
          Text(
            'डाक की प्राप्ति तिथियाँ: ${AppConstants.formatDisplayDate(_report.rangeFrom)} से ${AppConstants.formatDisplayDate(_report.rangeTo)}',
          ),
          if (_report.gdNumber.isNotEmpty)
            Text('GD संख्या: ${_report.gdNumber}'),
          if (_report.enteredAtUtc != null)
            Text('GD में दर्ज समय: ${gdEnteredTime(_report.enteredAtUtc!)}'),
          if (_report.status == GdReportStatus.voided)
            Text('दर्ज चिह्न निरस्त करने का कारण: ${_report.voidReason}'),
          const SizedBox(height: 12),
          if (_draft)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('gd-pick-sources'),
                  onPressed: _editable ? _pickSources : null,
                  icon: const Icon(Icons.checklist),
                  label: const Text('आज / तिथि अनुसार डाक चुनें'),
                ),
                OutlinedButton(
                  key: const ValueKey('gd-rebuild'),
                  onPressed: _editable && _report.items.isNotEmpty
                      ? _rebuild
                      : null,
                  child: const Text('चुनी सूचनाओं से फिर तैयार करें'),
                ),
              ],
            ),
          ExpansionTile(
            title: Text('चुनी सूचनाएँ (${_report.items.length})'),
            children: [
              for (var i = 0; i < _report.items.length; i++)
                ListTile(
                  title: Text('${i + 1}. ${_report.items[i].sourceSerial}'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_report.items[i].dakId == null)
                        const Text(
                          'मूल डाक हट चुकी है; सुरक्षित सूचना यहाँ है।',
                        ),
                      SelectableText(_report.items[i].informationText),
                      if (_report.items[i].dakId != null)
                        TextButton.icon(
                          key: ValueKey('gd-open-source-${_report.items[i].sourceDakId}'),
                          onPressed: _busy
                              ? null
                              : () {
                                  final id = _report.items[i].dakId;
                                  if (id == null) return;
                                  Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                      builder: (_) => DakDetailScreen(
                                        dakId: id,
                                        onDataChanged: widget.onDataChanged,
                                      ),
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('मूल डाक खोलें'),
                        ),
                      if (_draft)
                        Wrap(
                          children: [
                            IconButton(
                              tooltip: 'ऊपर करें',
                              onPressed: _editable && i > 0
                                  ? () =>
                                        _rebuild(source: i, destination: i - 1)
                                  : null,
                              icon: const Icon(Icons.arrow_upward),
                            ),
                            IconButton(
                              tooltip: 'नीचे करें',
                              onPressed:
                                  _editable && i + 1 < _report.items.length
                                  ? () =>
                                        _rebuild(source: i, destination: i + 1)
                                  : null,
                              icon: const Icon(Icons.arrow_downward),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
          const Divider(),
          if (_draft)
            TextField(
              key: const ValueKey('gd-body'),
              controller: _body,
              enabled: _editable,
              minLines: 10,
              maxLines: 24,
              maxLength: GdReport.maxBodyLength,
              decoration: const InputDecoration(
                labelText: 'GD रिपोर्ट का पाठ',
                alignLabelWithHint: true,
              ),
            ),
          Text(
            'सादे पृष्ठ का पूर्वावलोकन',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('gd-plain-preview'),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _body,
              builder: (_, value, __) => SelectableText(
                value.text.isEmpty ? 'रिपोर्ट का पाठ यहाँ दिखेगा।' : value.text,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('gd-copy'),
                onPressed: _busy || _missing ? null : () => _output('copy'),
                icon: const Icon(Icons.copy),
                label: const Text('पाठ कॉपी करें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('gd-pdf'),
                onPressed: _busy || _missing ? null : () => _output('pdf'),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('PDF देखें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('gd-share'),
                onPressed: _busy || _missing ? null : () => _output('share'),
                icon: const Icon(Icons.share),
                label: const Text('PDF साझा करें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('gd-print'),
                onPressed: _busy || _missing ? null : () => _output('print'),
                icon: const Icon(Icons.print),
                label: const Text('प्रिंट करें'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_draft)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('gd-save'),
                  onPressed: _editable ? _save : null,
                  icon: const Icon(Icons.save),
                  label: const Text('ड्राफ्ट सुरक्षित करें'),
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('gd-mark-entered'),
                  onPressed: _editable ? _markEntered : null,
                  icon: const Icon(Icons.fact_check),
                  label: const Text('GD में दर्ज चिह्नित करें'),
                ),
                if (_report.id != null)
                  TextButton(
                    onPressed: _editable ? _delete : null,
                    child: const Text('ड्राफ्ट हटाएँ'),
                  ),
              ],
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('gd-correction'),
                  onPressed: _busy || _needsReload ? null : _correction,
                  icon: const Icon(Icons.edit_note),
                  label: const Text('सुधार का नया ड्राफ्ट'),
                ),
                if (_report.status == GdReportStatus.entered)
                  TextButton(
                    key: const ValueKey('gd-void'),
                    onPressed: _busy || _needsReload ? null : _voidEntered,
                    child: const Text('ऐप में दर्ज चिह्न निरस्त करें'),
                  ),
              ],
            ),
          if (!_draft)
            const Text(
              'दर्ज रिपोर्ट का पाठ और चुनी सूचनाएँ इतिहास में सुरक्षित हैं। बदलाव के लिए नया ड्राफ्ट बनाएँ।',
            ),
        ],
      ),
    ),
  );
}

class _GdEntryConfirmation {
  const _GdEntryConfirmation(this.number, this.time);
  final String number;
  final DateTime? time;
}

class _GdEntryDialog extends StatefulWidget {
  const _GdEntryDialog({
    required this.report,
    required this.conflicts,
    required this.changedSources,
  });
  final GdReport report;
  final List<int> conflicts;
  final List<String> changedSources;
  @override
  State<_GdEntryDialog> createState() => _GdEntryDialogState();
}

class _GdEntryDialogState extends State<_GdEntryDialog> {
  final _number = TextEditingController();
  DateTime? _time;
  bool _confirmed = false, _pickingTime = false, _submitted = false;
  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    if (_pickingTime) return;
    setState(() => _pickingTime = true);
    try {
      final current = (_time ?? DateTime.now()).toUtc().add(
        const Duration(hours: 5, minutes: 30),
      );
      final date = await showDatePicker(
        context: context,
        initialDate: DateTime(current.year, current.month, current.day),
        firstDate: DateTime(1900),
        lastDate: DateTime(2100, 12, 31),
      );
      if (!mounted || date == null) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
      );
      if (!mounted || time == null) return;
      setState(
        () => _time = DateTime.utc(
          date.year,
          date.month,
          date.day,
          time.hour,
          time.minute,
        ).subtract(const Duration(hours: 5, minutes: 30)),
      );
    } finally {
      if (mounted) setState(() => _pickingTime = false);
    }
  }

  void _finish([_GdEntryConfirmation? result]) {
    if (_submitted) return;
    _submitted = true;
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('वास्तविक GD में दर्ज होने की पुष्टि'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'पूरा पाठ जाँचें। यह कार्रवाई ऐप में दर्ज होने का चिह्न लगाएगी।',
            ),
            if (widget.conflicts.isNotEmpty)
              Text(
                'दोहराव: ${widget.conflicts.map((id) => 'रिपोर्ट #$id').join(', ')} में इनमें से डाक पहले दर्ज है। अलग वास्तविक प्रविष्टि होने पर ही पुष्टि करें।',
              ),
            if (widget.changedSources.isNotEmpty)
              Text(
                'चयन के बाद बदली या हटाई गई डाक: ${widget.changedSources.join(', ')}। नीचे चयन के समय का सुरक्षित पाठ है। इसी पाठ को रखने की पुष्टि से पहले दोबारा जाँचें।',
              ),
            const Divider(),
            SelectableText(widget.report.bodyText),
            const Divider(),
            TextField(
              key: const ValueKey('gd-entry-number'),
              controller: _number,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'GD संख्या (वैकल्पिक)',
              ),
            ),
            OutlinedButton(
              onPressed: _pickingTime ? null : _pickTime,
              child: Text(
                _time == null
                    ? 'GD में दर्ज समय चुनें (वैकल्पिक, IST)'
                    : gdEnteredTime(_time!),
              ),
            ),
            if (_time != null)
              TextButton(
                onPressed: _pickingTime
                    ? null
                    : () => setState(() => _time = null),
                child: const Text('समय हटाएँ'),
              ),
            CheckboxListTile(
              key: const ValueKey('gd-entry-confirm-check'),
              contentPadding: EdgeInsets.zero,
              value: _confirmed,
              onChanged: (value) => setState(() => _confirmed = value == true),
              title: const Text(
                'मैंने यह पाठ वास्तविक GD रजिस्टर में दर्ज किया है और दोहराव की जाँच कर ली है।',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => _finish(), child: const Text('रद्द')),
      FilledButton(
        key: const ValueKey('gd-entry-confirm'),
        onPressed: !_confirmed || _pickingTime || _submitted
            ? null
            : () => _finish(_GdEntryConfirmation(_number.text.trim(), _time)),
        child: const Text('दर्ज चिह्न सुरक्षित करें'),
      ),
    ],
  );
}

class _GdVoidDialog extends StatefulWidget {
  const _GdVoidDialog();
  @override
  State<_GdVoidDialog> createState() => _GdVoidDialogState();
}

class _GdVoidDialogState extends State<_GdVoidDialog> {
  final _reason = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _submitted = false;

  void _finish([String? reason]) {
    if (_submitted) return;
    _submitted = true;
    Navigator.pop(context, reason);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('ऐप में दर्ज चिह्न निरस्त करें?'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'रिपोर्ट और उसका इतिहास बने रहेंगे। वास्तविक GD रजिस्टर में कोई बदलाव नहीं होगा। कारण लिखें।',
              ),
              TextFormField(
                key: const ValueKey('gd-void-reason'),
                controller: _reason,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                decoration: const InputDecoration(labelText: 'कारण'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'कारण लिखना आवश्यक है।'
                    : null,
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => _finish(), child: const Text('रद्द')),
      FilledButton(
        key: const ValueKey('gd-void-confirm'),
        onPressed: () {
          if (!_submitted && _form.currentState!.validate())
            _finish(_reason.text.trim());
        },
        child: const Text('दर्ज चिह्न निरस्त करें'),
      ),
    ],
  );
}
