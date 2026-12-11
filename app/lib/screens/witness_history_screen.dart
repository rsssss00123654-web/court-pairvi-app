import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/witness_event.dart';
import '../services/pairvi_ai.dart';
import '../services/witness_reminder_service.dart';
import '../utils/constants.dart';
import 'case_detail_screen.dart';
import 'pairvi_ai_form.dart';

class WitnessHistoryScreen extends StatefulWidget {
  final WitnessItem witness;
  final List<HearingHistoryItem> hearings;
  final List<AttachmentItem> attachments;
  final bool readOnly;

  const WitnessHistoryScreen({
    super.key,
    required this.witness,
    required this.hearings,
    required this.attachments,
    required this.readOnly,
  });

  @override
  State<WitnessHistoryScreen> createState() => _WitnessHistoryScreenState();
}

class _WitnessHistoryScreenState extends State<WitnessHistoryScreen> {
  List<WitnessEvent>? _events;
  bool _failed = false;
  bool _busy = false;
  CaseModel? _parentCase;
  bool _caseLoading = true;
  bool _caseFailed = false;

  bool get _canEdit =>
      !widget.readOnly &&
      !widget.witness.isArchived &&
      !_caseLoading &&
      !_caseFailed &&
      _parentCase != null &&
      _parentCase!.archivedAtUtc == null &&
      _parentCase!.deletedAtUtc == null;

  @override
  void initState() {
    super.initState();
    _load();
    _loadParentCase();
  }

  Future<void> _load() async {
    try {
      final events = await DatabaseHelper.instance.getWitnessEvents(
        widget.witness.id!,
      );
      if (mounted)
        setState(() {
          _events = events;
          _failed = false;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _failed = true;
        });
    }
  }

  Future<void> _loadParentCase() async {
    if (mounted)
      setState(() {
        _caseLoading = true;
        _caseFailed = false;
      });
    try {
      final item = await DatabaseHelper.instance.getCaseById(
        widget.witness.caseId,
      );
      if (mounted)
        setState(() {
          _parentCase = item;
          _caseLoading = false;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _parentCase = null;
          _caseLoading = false;
          _caseFailed = true;
        });
    }
  }

  Future<void> _openParentCase() async {
    final item = _parentCase;
    if (item == null || _caseLoading || _busy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CaseDetailScreen(caseItem: item, onUpdated: () {}),
      ),
    );
    if (mounted) {
      await _loadParentCase();
      await _load();
    }
  }

  Widget _caseSummary() {
    final item = _parentCase;
    String display(String value) => value.trim().isEmpty ? 'दर्ज नहीं' : value;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'संबंधित मुकदमा',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            if (_caseLoading)
              const LinearProgressIndicator()
            else if (item == null) ...[
              Text(
                _caseFailed
                    ? 'मुकदमे की जानकारी लोड नहीं हुई।'
                    : 'संबंधित मुकदमा उपलब्ध नहीं है।',
              ),
              TextButton(
                onPressed: _loadParentCase,
                child: const Text('फिर प्रयास करें'),
              ),
            ] else ...[
              Text('मुकदमा संख्या: ' + display(item.mukadmaNo)),
              Text('अपराध संख्या: ' + display(item.crimeNo)),
              if (item.year > 0) Text('अपराध वर्ष: ' + item.year.toString()),
              Text('पक्षकार: ' + display(item.parties)),
              Text('धारा: ' + display(item.sections)),
              Text('थाना: ' + display(item.thana)),
              Text('न्यायालय: ' + display(item.courtName)),
              Text('मुकदमे की अग्रिम तारीख: ' + display(item.nextDate)),
              if (item.archivedAtUtc != null) const Text('मुकदमा आर्काइव है।'),
              if (item.deletedAtUtc != null) const Text('मुकदमा हटाया गया है।'),
              if (!widget.readOnly)
                FilledButton.icon(
                  onPressed: _busy ? null : _openParentCase,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('पूरा मुकदमा खोलें'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _add(String kind) async {
    if (_busy || !_canEdit || _failed) return;
    setState(() => _busy = true);
    final reason = TextEditingController();
    final previous = WitnessEvent.latest(_events ?? [], 'summons')?.status;
    final choices = kind == 'summons'
        ? WitnessEvent.options[kind]!
              .where((s) => WitnessEvent.canTransitionSummons(previous, s))
              .toList()
        : WitnessEvent.options[kind]!;
    if (choices.isEmpty) {
      reason.dispose();
      if (mounted) setState(() => _busy = false);
      return;
    }
    String status = choices.first;
    int? hearingId;
    int? documentId;
    DateTime date = DateTime.now();
    var aiBusy = false;
    final requiresHearing = WitnessEvent.requiresHearing(kind);
    try {
      final event = await showDialog<WitnessEvent>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final requiresReason = const [
              'absent',
              'exempted',
              'failed',
              'returned',
              'cancelled',
            ].contains(status);
            final hasHearings = widget.hearings.any((h) => h.id != null);
            final canSave =
                !aiBusy &&
                _canEdit &&
                (!requiresHearing || hearingId != null) &&
                (!requiresReason || reason.text.trim().isNotEmpty);
            return AlertDialog(
              title: Text('${WitnessEvent.kindLabels[kind]} दर्ज करें'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('witness-event-ai-fill'),
                      onPressed: aiBusy || !_canEdit
                          ? null
                          : () async {
                              setDlg(() => aiBusy = true);
                              try {
                                final parent = _parentCase!;
                                final selection = await requestPairviFormDraft(
                                  ctx,
                                  form: PairviAiForm.witnessEvent,
                                  eventKind: kind,
                                  currentValues: {
                                    'event_status': status,
                                    'event_reason': reason.text,
                                    if (!requiresHearing)
                                      'event_date': AppConstants.toYmd(date),
                                  },
                                  caseIdentity: {
                                    'case_no': parent.mukadmaNo,
                                    'crime_no': parent.crimeNo,
                                    if (parent.year > 0)
                                      'year': parent.year.toString(),
                                    'cnr': parent.cnrNo,
                                    'thana': parent.thana,
                                  },
                                  witnessName: widget.witness.details.combined(
                                    widget.witness.name,
                                  ),
                                  allowedFields: {
                                    'event_status',
                                    'event_reason',
                                    if (!requiresHearing) 'event_date',
                                  },
                                  allowedEventStatuses: choices.toSet(),
                                );
                                if (!mounted ||
                                    !ctx.mounted ||
                                    !_canEdit ||
                                    selection == null)
                                  return;
                                final values = selection.selected;
                                final nextStatus = values.value('event_status');
                                final nextReason = values.value('event_reason');
                                final nextDate = values.value('event_date');
                                setDlg(() {
                                  if (choices.contains(nextStatus))
                                    status = nextStatus;
                                  if (nextReason.isNotEmpty &&
                                      nextReason.length <= 2000) {
                                    reason.text = nextReason;
                                  }
                                  if (!requiresHearing &&
                                      WitnessEvent.validDate(nextDate)) {
                                    final parsed = DateTime.parse(nextDate);
                                    if (parsed.year >= 1900 &&
                                        parsed.year <= 2100)
                                      date = parsed;
                                  }
                                });
                              } catch (_) {
                                if (mounted && ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'AI प्रस्ताव नहीं खुला। फिर प्रयास करें।',
                                      ),
                                    ),
                                  );
                                }
                              } finally {
                                if (mounted && ctx.mounted)
                                  setDlg(() => aiBusy = false);
                              }
                            },
                      icon: const Icon(Icons.auto_awesome),
                      label: const Text('AI से विवरण भरें'),
                    ),
                    if (requiresHearing)
                      const Text(
                        'दर्ज सुनवाई स्वयं चुनें। तारीख उसी सुनवाई से आएगी।',
                      ),
                    if (kind == 'summons')
                      const Text('संबंधित दस्तावेज़ स्वयं चुनें।'),
                    if (aiBusy) const LinearProgressIndicator(),
                    DropdownButtonFormField<String>(
                      key: ValueKey(kind),
                      value: status,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'स्थिति'),
                      items: choices
                          .map(
                            (v) => DropdownMenuItem(
                              value: v,
                              child: Text(WitnessEvent.statusLabels[v]!),
                            ),
                          )
                          .toList(),
                      onChanged: aiBusy
                          ? null
                          : (v) => setDlg(() => status = v!),
                    ),
                    if (requiresHearing && hasHearings)
                      DropdownButtonFormField<int>(
                        value: hearingId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'दर्ज सुनवाई चुनें *',
                        ),
                        items: widget.hearings
                            .where((h) => h.id != null)
                            .map(
                              (h) => DropdownMenuItem(
                                value: h.id,
                                child: Text('${h.hearingDate} (#${h.id})'),
                              ),
                            )
                            .toList(),
                        onChanged: aiBusy
                            ? null
                            : (v) => setDlg(() => hearingId = v),
                      )
                    else if (requiresHearing)
                      const Padding(
                        padding: EdgeInsets.only(top: 8, bottom: 8),
                        child: Text(
                          'इस विवरण को सुरक्षित करने से पहले मुकदमे के “सुनवाई / कार्यवाही इतिहास” में कम-से-कम एक सुनवाई दर्ज करें। फिर यहाँ वह सुनवाई चुनें।',
                          style: TextStyle(color: Colors.red),
                        ),
                      )
                    else
                      TextButton(
                        onPressed: aiBusy
                            ? null
                            : () async {
                                final picked = await showDatePicker(
                                  context: ctx,
                                  initialDate: date,
                                  firstDate: DateTime(1900),
                                  lastDate: DateTime(2100, 12, 31),
                                );
                                if (picked != null && ctx.mounted)
                                  setDlg(() => date = picked);
                              },
                        child: Text('तारीख: ${AppConstants.toYmd(date)}'),
                      ),
                    if (kind == 'summons')
                      DropdownButtonFormField<int>(
                        value: documentId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'संबंधित दस्तावेज़ (वैकल्पिक)',
                        ),
                        items: widget.attachments
                            .where((a) => a.id != null)
                            .map(
                              (a) => DropdownMenuItem(
                                value: a.id,
                                child: Text(
                                  a.fileName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: aiBusy
                            ? null
                            : (v) => setDlg(() => documentId = v),
                      ),
                    TextField(
                      enabled: !aiBusy,
                      controller: reason,
                      maxLength: 2000,
                      onChanged: (_) => setDlg(() {}),
                      decoration: InputDecoration(
                        labelText: requiresReason
                            ? 'कारण / टिप्पणी *'
                            : 'कारण / टिप्पणी',
                        helperText: requiresReason
                            ? 'इस स्थिति के लिए कारण लिखना अनिवार्य है।'
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: aiBusy ? null : () => Navigator.pop(ctx),
                  child: const Text('रद्द करें'),
                ),
                FilledButton(
                  onPressed: canSave
                      ? () {
                          if (aiBusy || !_canEdit) return;
                          final eventDate = requiresHearing
                              ? widget.hearings
                                    .firstWhere((h) => h.id == hearingId)
                                    .hearingDate
                              : AppConstants.toYmd(date);
                          final event = WitnessEvent(
                            kind: kind,
                            status: status,
                            date: eventDate,
                            hearingId: hearingId,
                            documentId: documentId,
                            reason: reason.text.trim(),
                          );
                          try {
                            event.validate();
                            Navigator.pop(ctx, event);
                          } on FormatException {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'आवश्यक कारण या तारीख दर्ज करें।',
                                ),
                              ),
                            );
                          }
                        }
                      : null,
                  child: const Text('सुरक्षित करें'),
                ),
              ],
            );
          },
        ),
      );
      if (event != null && mounted && _canEdit) {
        await DatabaseHelper.instance.appendWitnessEvent(
          widget.witness.id!,
          event,
        );
        await _load();
        try {
          await WitnessReminderService.reconcile();
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'साक्षी विवरण सुरक्षित हुआ, लेकिन रिमाइंडर ताज़ा नहीं हो सके।',
                ),
              ),
            );
          }
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('साक्षी विवरण सुरक्षित नहीं हुआ।')),
        );
      }
    } finally {
      reason.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final events = _events;
    return Scaffold(
      appBar: AppBar(title: Text(widget.witness.name)),
      body: _failed
          ? const Center(child: Text('साक्षी इतिहास उपलब्ध नहीं है।'))
          : events == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _caseSummary(),
                Text(
                  'श्रेणी: ${WitnessEvent.statusLabels[WitnessEvent.latest(events, 'category')?.status] ?? 'अज्ञात'}',
                ),
                Text(
                  'पुरानी परीक्षा स्थिति: ${widget.witness.examStatus} (सुनवाईवार प्रमाण नहीं)',
                ),
                Text(
                  'लंबित स्थिति: ${const {'pending': 'लंबित', 'unknown': 'अज्ञात', 'complete': 'पूर्ण', 'excluded': 'गणना से बाहर'}[WitnessEvent.pendingState(events, archived: widget.witness.isArchived)]}',
                ),
                Text(
                  'उपस्थिति रिकॉर्ड: ${events.where((e) => e.kind == 'attendance' && e.status == 'present').length} | अनुपस्थिति: ${events.where((e) => e.kind == 'attendance' && e.status == 'absent').length}',
                ),
                if (_canEdit) ...[
                  const Text(
                    'नया विवरण — सीधे चुनें',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: WitnessEvent.kindLabels.entries
                        .map(
                          (entry) => ActionChip(
                            label: Text(
                              entry.key == 'summons'
                                  ? (WitnessEvent.latest(events, 'summons') ==
                                            null
                                        ? 'समन जारी करें'
                                        : 'समन / तामील स्थिति')
                                  : entry.value,
                            ),
                            onPressed: _busy ? null : () => _add(entry.key),
                          ),
                        )
                        .toList(),
                  ),
                ],
                if (events.isEmpty)
                  const Text('सुनवाईवार विवरण अभी दर्ज नहीं है।'),
                ...events.reversed.map(
                  (event) => Card(
                    child: ListTile(
                      title: Text(
                        '${WitnessEvent.kindLabels[event.kind]} — ${WitnessEvent.statusLabels[event.status]}',
                      ),
                      subtitle: Text(
                        '${event.date}${event.hearingId == null ? '' : ' | सुनवाई #${event.hearingId}'}${event.documentId == null ? '' : ' | दस्तावेज़ #${event.documentId}'}${event.reason.isEmpty ? '' : '\n${event.reason}'}',
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
