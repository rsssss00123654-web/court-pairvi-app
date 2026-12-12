import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/witness_event.dart';
import '../services/pairvi_ai.dart';
import '../services/witness_reminder_service.dart';
import '../ui/app_choices.dart';
import '../ui/app_actions.dart';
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
    var reason = '';
    final reasonFieldKey = GlobalKey<FormFieldState<String>>();
    final previous = WitnessEvent.latest(_events ?? [], 'summons')?.status;
    final choices = kind == 'summons'
        ? WitnessEvent.options[kind]!
              .where((s) => WitnessEvent.canTransitionSummons(previous, s))
              .toList()
        : WitnessEvent.options[kind]!;
    if (choices.isEmpty) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    String? status;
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
                status != null &&
                (!requiresHearing || hearingId != null) &&
                (!requiresReason || reason.trim().isNotEmpty);
            return AlertDialog(
              title: Text('${WitnessEvent.kindLabels[kind]} दर्ज करें'),
              content: SizedBox(
                width: 560,
                child: SingleChildScrollView(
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
                                  final selection =
                                      await requestPairviFormDraft(
                                        ctx,
                                        form: PairviAiForm.witnessEvent,
                                        eventKind: kind,
                                        currentValues: {
                                          'event_status': status ?? '',
                                          'event_reason': reason,
                                          if (!requiresHearing)
                                            'event_date': AppConstants.toYmd(
                                              date,
                                            ),
                                        },
                                        caseIdentity: {
                                          'case_no': parent.mukadmaNo,
                                          'crime_no': parent.crimeNo,
                                          if (parent.year > 0)
                                            'year': parent.year.toString(),
                                          'cnr': parent.cnrNo,
                                          'thana': parent.thana,
                                        },
                                        witnessName: widget.witness.details
                                            .combined(widget.witness.name),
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
                                  final nextStatus = values.value(
                                    'event_status',
                                  );
                                  final nextReason = values.value(
                                    'event_reason',
                                  );
                                  final nextDate = values.value('event_date');
                                  setDlg(() {
                                    if (choices.contains(nextStatus))
                                      status = nextStatus;
                                    if (nextReason.isNotEmpty &&
                                        nextReason.length <= 2000) {
                                      reason = nextReason;
                                      reasonFieldKey.currentState?.didChange(
                                        nextReason,
                                      );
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
                      WitnessEventStatusChoices(
                        kind: kind,
                        choices: choices,
                        value: status,
                        onChanged: aiBusy
                            ? null
                            : (v) => setDlg(() => status = v),
                      ),
                      if (requiresHearing && hasHearings)
                        AppChoiceField<int>(
                          id: 'witness.event.hearing.$kind',
                          label: 'दर्ज सुनवाई चुनें *',
                          value: hearingId,
                          helperText: 'स्थिति इसी सुनवाई के साथ सुरक्षित होगी।',
                          options: widget.hearings
                              .where((h) => h.id != null)
                              .map(
                                (h) => AppChoiceOption<int>(
                                  value: h.id!,
                                  label:
                                      '${AppConstants.formatDisplayDate(h.hearingDate)} · ${h.stage}',
                                  description: h.orderNote.trim().isEmpty
                                      ? 'अगली तारीख: ${AppConstants.formatDisplayDate(h.nextDate)}'
                                      : h.orderNote,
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
                        OutlinedButton.icon(
                          key: ValueKey('witness.event.date.$kind'),
                          icon: const Icon(Icons.calendar_today),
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
                          label: Text(
                            'विवरण की तारीख: ${AppConstants.formatDisplayDate(AppConstants.toYmd(date))}',
                          ),
                        ),
                      if (kind == 'summons')
                        AppChoiceField<int>(
                          id: 'witness.event.document',
                          label: 'संबंधित दस्तावेज़ (वैकल्पिक)',
                          value: documentId,
                          allowClear: true,
                          helperText:
                              widget.attachments.any((a) => a.id != null)
                              ? 'इसी मुकदमे से जुड़ा दस्तावेज़ चुनें; खाली भी छोड़ सकते हैं।'
                              : 'इस मुकदमे में कोई दस्तावेज़ नहीं जुड़ा है। बिना लिंक भी विवरण सुरक्षित कर सकते हैं।',
                          options: widget.attachments
                              .where((a) => a.id != null)
                              .map(
                                (a) => AppChoiceOption<int>(
                                  value: a.id!,
                                  label: a.fileName,
                                ),
                              )
                              .toList(),
                          onChanged: aiBusy
                              ? null
                              : (v) => setDlg(() => documentId = v),
                        ),
                      // Keep the input's controller owned by its form field
                      // until the dialog has finished its reverse transition.
                      KeyedSubtree(
                        key: ValueKey('witness.event.reason.$kind'),
                        child: TextFormField(
                          key: reasonFieldKey,
                          enabled: !aiBusy,
                          initialValue: reason,
                          maxLength: 2000,
                          onChanged: (value) => setDlg(() => reason = value),
                          decoration: InputDecoration(
                            labelText: requiresReason
                                ? 'कारण / टिप्पणी *'
                                : 'कारण / टिप्पणी',
                            helperText: requiresReason
                                ? 'इस स्थिति के लिए कारण लिखना अनिवार्य है।'
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: aiBusy ? null : () => Navigator.pop(ctx),
                  child: const Text('रद्द करें'),
                ),
                FilledButton(
                  key: ValueKey('witness.event.save.$kind'),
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
                            status: status!,
                            date: eventDate,
                            hearingId: hearingId,
                            documentId: documentId,
                            reason: reason.trim(),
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
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final events = _events;
    return Scaffold(
      appBar: AppBar(title: const Text('साक्षी की उपस्थिति और गवाही')),
      body: _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('साक्षी इतिहास उपलब्ध नहीं है।'),
                  OutlinedButton(
                    onPressed: _busy ? null : _load,
                    child: const Text('इतिहास फिर लोड करें'),
                  ),
                ],
              ),
            )
          : events == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                WitnessIdentityCard(witness: widget.witness, events: events),
                _caseSummary(),
                if (!_canEdit && !_caseLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'यह साक्षी या मुकदमा अभी केवल पढ़ा जा सकता है। नया विवरण दर्ज नहीं होगा।',
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  'क्या दर्ज करना है?',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'विकल्प खोलें, सही स्थिति चुनें और जाँचकर सुरक्षित करें।',
                ),
                const SizedBox(height: 8),
                WitnessHistoryActions(
                  events: events,
                  enabled: _canEdit && !_busy,
                  onAdd: _add,
                ),
                const SizedBox(height: 20),
                Text(
                  'पिछला दर्ज विवरण',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'सबसे नया दर्ज विवरण पहले है। पुराने विवरण सुरक्षित रहते हैं।',
                ),
                const SizedBox(height: 8),
                if (events.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('सुनवाईवार विवरण अभी दर्ज नहीं है।'),
                    ),
                  ),
                for (var i = events.length - 1; i >= 0; i--)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 24,
                          child: Column(
                            children: [
                              Icon(Icons.circle, size: 12,
                                color: Theme.of(context).colorScheme.primary),
                              if (i > 0)
                                Expanded(
                                  child: VerticalDivider(
                                    width: 12,
                                    color: Theme.of(context).colorScheme.outlineVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: WitnessHistoryEntryCard(
                            key: ValueKey('witness.history.$i'),
                            event: events[i],
                            hearings: widget.hearings,
                            attachments: widget.attachments,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Presentation only: a group opens an existing event form and never writes a
/// status or infers that attendance or an examination has been completed.
class WitnessHistoryActions extends StatelessWidget {
  const WitnessHistoryActions({
    super.key,
    required this.events,
    required this.enabled,
    required this.onAdd,
  });

  final List<WitnessEvent> events;
  final bool enabled;
  final ValueChanged<String> onAdd;

  String _latest(String kind) {
    final event = WitnessEvent.latest(events, kind);
    return event == null
        ? 'दर्ज नहीं'
        : WitnessEvent.statusLabels[event.status]!;
  }

  Widget _entry(BuildContext context, String kind, {String? actionId}) {
    final id = actionId ?? 'witness.event.$kind';
    final label = actionId == null
        ? '${WitnessEvent.kindLabels[kind]} दर्ज करें'
        : AppActionRegistry.label(actionId);
    return Semantics(
      identifier: id,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: OutlinedButton(
          key: ValueKey(id),
          onPressed: enabled ? () => onAdd(kind) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text('अभी दर्ज: ${_latest(kind)}'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _direct(
    BuildContext context, {
    required String title,
    required IconData icon,
    required String help,
    required String kind,
    required String actionId,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(help),
          _entry(context, kind, actionId: actionId),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _direct(
        context,
        title: 'उपस्थिति',
        icon: Icons.person_outline,
        help: 'किस सुनवाई में उपस्थित, अनुपस्थित या छूट थी, दर्ज करें।',
        kind: 'attendance',
        actionId: 'witness.attendance',
      ),
      Card(
        child: Semantics(
          identifier: 'witness.testimony',
          child: ExpansionTile(
            key: const ValueKey('witness.testimony'),
            leading: const Icon(Icons.record_voice_over_outlined),
            title: const Text('गवाही'),
            subtitle: const Text(
              'मुख्य परीक्षा, जिरह और पुनः परीक्षा की अलग स्थिति',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'जिस परीक्षा का विवरण है, वही चुनें। एक परीक्षा पूर्ण होने से बाकी पूर्ण नहीं होतीं।',
              ),
              for (final kind in const ['chief', 'cross', 'reexam'])
                _entry(context, kind),
            ],
          ),
        ),
      ),
      _direct(
        context,
        title: 'समन',
        icon: Icons.mark_email_read_outlined,
        help: 'समन जारी करना और उसके बाद की तामील स्थिति दर्ज करें।',
        kind: 'summons',
        actionId: 'witness.summons',
      ),
      Card(
        child: Semantics(
          identifier: 'witness.edit',
          child: ExpansionTile(
            key: const ValueKey('witness.edit'),
            leading: const Icon(Icons.badge_outlined),
            title: const Text('साक्षी विवरण'),
            subtitle: Text(
              'श्रेणी: ${_latest('category')} · स्थिति: ${_latest('disposition')}',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'श्रेणी या साक्षी की स्थिति का नया विवरण दर्ज करें। पुराने विवरण नहीं मिटेंगे।',
              ),
              _entry(context, 'disposition'),
              _entry(context, 'category'),
            ],
          ),
        ),
      ),
    ],
  );
}

class WitnessEventStatusChoices extends StatelessWidget {
  const WitnessEventStatusChoices({
    super.key,
    required this.kind,
    required this.choices,
    required this.value,
    required this.onChanged,
  });
  final String kind;
  final List<String> choices;
  final String? value;
  final ValueChanged<String?>? onChanged;

  static String? description(String kind, String value) => switch (value) {
    'present' => 'इस सुनवाई में साक्षी उपस्थित था।',
    'absent' => 'इस सुनवाई में साक्षी नहीं आया। कारण लिखना आवश्यक है।',
    'exempted' =>
      kind == 'attendance'
          ? 'इस सुनवाई में उपस्थिति से छूट थी। कारण लिखें।'
          : 'साक्षी को छूट दी गई है। कारण लिखें।',
    'not_recorded' => 'इस सुनवाई की उपस्थिति की जानकारी दर्ज नहीं है।',
    'not_started' => 'यह परीक्षा अभी शुरू नहीं हुई।',
    'partial' => 'इस परीक्षा का कुछ भाग हुआ है; बाकी है।',
    'complete' => 'केवल चुनी गई परीक्षा पूरी हुई है।',
    'not_applicable' => 'यह परीक्षा लागू नहीं होती।',
    'issued' => 'समन जारी किया गया है।',
    'service_pending' => 'तामील की स्थिति अभी लंबित है।',
    'served' => 'समन की तामील हो गई है।',
    'failed' => 'तामील नहीं हो सकी। कारण लिखें।',
    'returned' => 'समन वापस आया है। कारण लिखें।',
    'active' => 'साक्षी की स्थिति सक्रिय दर्ज करें।',
    'cancelled' => 'साक्षी की स्थिति निरस्त दर्ज करें। कारण लिखें।',
    'unknown' => 'श्रेणी की पुष्टि की गई जानकारी उपलब्ध नहीं है।',
    _ => null,
  };

  @override
  Widget build(BuildContext context) => AppChoiceGroup<String>(
    id: 'witness.event.status.$kind',
    label: '${WitnessEvent.kindLabels[kind]} की स्थिति *',
    value: value,
    options: [
      for (final choice in choices)
        AppChoiceOption<String>(
          value: choice,
          label: WitnessEvent.statusLabels[choice]!,
          description: description(kind, choice),
        ),
    ],
    onChanged: onChanged,
    helperText: 'एक विकल्प पर टिक लगाएँ। दूसरा चुनने पर पहला चयन हट जाएगा।',
  );
}

class WitnessIdentityCard extends StatelessWidget {
  const WitnessIdentityCard({
    super.key,
    required this.witness,
    required this.events,
  });
  final WitnessItem witness;
  final List<WitnessEvent> events;

  @override
  Widget build(BuildContext context) {
    final attendance = <int, WitnessEvent>{
      for (final event in events)
        if (event.kind == 'attendance' && event.hearingId != null)
          event.hearingId!: event,
    };
    final state = const {
      'pending': 'लंबित',
      'unknown': 'अज्ञात',
      'complete': 'पूर्ण',
      'excluded': 'गणना से बाहर',
    }[WitnessEvent.pendingState(events, archived: witness.isArchived)];
    return Card(
      key: const ValueKey('witness.identity'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'साक्षी की पहचान',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SelectableText(
              witness.details.combined(witness.name),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (witness.role.isNotEmpty) Text('भूमिका: ${witness.role}'),
            Text(
              witness.phone.isEmpty
                  ? 'मोबाइल दर्ज नहीं है।'
                  : 'मोबाइल: ${witness.phone}',
            ),
            if (witness.isArchived) const Text('साक्षी आर्काइव है।'),
            const Divider(height: 24),
            Text('दर्ज गवाही की समग्र स्थिति: $state'),
            Text(
              'अंतिम उपस्थिति: उपस्थित ${attendance.values.where((e) => e.status == 'present').length} सुनवाई · अनुपस्थित ${attendance.values.where((e) => e.status == 'absent').length} सुनवाई',
            ),
            const SizedBox(height: 8),
            Text('पुराने रिकॉर्ड की परीक्षा स्थिति: ${witness.examStatus}'),
            const Text(
              'पुराने रिकॉर्ड का यह मान सुनवाईवार गवाही का प्रमाण नहीं है।',
            ),
          ],
        ),
      ),
    );
  }
}

class WitnessHistoryEntryCard extends StatelessWidget {
  const WitnessHistoryEntryCard({
    super.key,
    required this.event,
    required this.hearings,
    required this.attachments,
  });
  final WitnessEvent event;
  final List<HearingHistoryItem> hearings;
  final List<AttachmentItem> attachments;

  @override
  Widget build(BuildContext context) {
    final hearing = event.hearingId == null
        ? null
        : hearings.where((item) => item.id == event.hearingId).firstOrNull;
    final document = event.documentId == null
        ? null
        : attachments.where((item) => item.id == event.documentId).firstOrNull;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${WitnessEvent.kindLabels[event.kind]} · ${WitnessEvent.statusLabels[event.status]}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text('तारीख: ${AppConstants.formatDisplayDate(event.date)}'),
            if (event.hearingId != null)
              Text(
                hearing == null
                    ? 'संबंधित सुनवाई #${event.hearingId} का विवरण उपलब्ध नहीं है।'
                    : 'संबंधित सुनवाई: ${AppConstants.formatDisplayDate(hearing.hearingDate)} · ${hearing.stage}',
              ),
            if (hearing != null && hearing.orderNote.isNotEmpty)
              Text('कार्यवाही: ${hearing.orderNote}'),
            if (event.documentId != null)
              Text(
                document == null
                    ? 'संबंधित दस्तावेज़ #${event.documentId} का विवरण उपलब्ध नहीं है।'
                    : 'दस्तावेज़: ${document.fileName}',
              ),
            if (event.reason.isNotEmpty) ...[
              const SizedBox(height: 6),
              SelectableText('कारण / टिप्पणी: ${event.reason}'),
            ],
          ],
        ),
      ),
    );
  }
}
