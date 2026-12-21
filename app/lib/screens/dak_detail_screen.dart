import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/dak_repository.dart';
import '../database/database_helper.dart';
import '../models/dak_record.dart';
import '../models/gd_report.dart';
import '../services/dak_reminder_service.dart';
import '../services/dak_witness_contact.dart';
import '../utils/constants.dart';
import '../utils/dak_person_identity.dart';
import '../utils/gd_text_builder.dart';
import '../utils/gd_sentence_templates.dart';
import 'case_detail_screen.dart';
import 'dak_form_screen.dart';
import 'dak_widgets.dart';
import 'gd_editor_screen.dart';

class DakDetailScreen extends StatefulWidget {
  const DakDetailScreen({
    super.key,
    required this.dakId,
    required this.onDataChanged,
  });
  final int dakId;
  final VoidCallback onDataChanged;
  @override
  State<DakDetailScreen> createState() => _DakDetailScreenState();
}

class _DakDetailScreenState extends State<DakDetailScreen> {
  final _repository = DakRepository.instance;
  DakRecord? _record;
  List<DakAttachment> _attachments = [];
  List<Map<String, Object?>> _audit = [];
  bool _busy = true, _failed = false, _auditFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _failed = false;
      _auditFailed = false;
    });
    try {
      final record = await _repository.get(widget.dakId);
      final attachments = await _repository.attachments(widget.dakId);
      List<Map<String, Object?>> audit = [];
      var auditFailed = false;
      try {
        audit = await _repository.audit(widget.dakId);
      } catch (_) {
        auditFailed = true;
      }
      if (!mounted) return;
      setState(() {
        _record = record;
        _attachments = attachments;
        _audit = audit;
        _auditFailed = auditFailed;
        _busy = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          _busy = false;
          _failed = true;
        });
    }
  }

  Iterable<({String label, String value})> _displayFields(
    DakRecord record,
  ) sync* {
    final subject = record.value('subject');
    final labels = record.category.personIdentityLabels(subject);
    for (final key in record.activeFieldKeys) {
      final raw = record.value(key);
      final owner = record.category.personLegacyOwner(key, subject);
      if (owner != null &&
          (raw.isEmpty ||
              DakPersonIdentity.containsPart(
                record.personIdentity(owner),
                raw,
              ))) {
        continue;
      }
      yield (
        label: labels[key] ?? DakRecord.fieldLabels[key] ?? key,
        value: labels.containsKey(key) ? record.personIdentity(key) : raw,
      );
    }
  }

  Future<void> _openWitnessDraft() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final fresh = await _repository.get(widget.dakId);
      if (!mounted) return;
      final contact = fresh == null
          ? null
          : DakWitnessContact.fromRecord(fresh);
      if (contact == null) {
        dakMessage(
          context,
          'एक साक्षी का सही मोबाइल, न्यायालय और पेशी तारीख पहले जाँचें।',
        );
        return;
      }
      final useWhatsApp = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('साक्षी संदेश की समीक्षा'),
          content: SingleChildScrollView(
            child: Text(
              '${contact.name} • ${contact.phone}\n\n${contact.message}',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('SMS खोलें'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('WhatsApp खोलें'),
            ),
          ],
        ),
      );
      if (!mounted || useWhatsApp == null) return;
      final latest = await _repository.get(widget.dakId);
      if (!mounted) return;
      final confirmed = latest == null
          ? null
          : DakWitnessContact.fromRecord(latest);
      if (confirmed == null ||
          confirmed.phone != contact.phone ||
          confirmed.message != contact.message) {
        dakMessage(context, 'डाक की जानकारी बदल गई है। संदेश फिर से जाँचें।');
        return;
      }
      final uri = confirmed.draftUri(whatsapp: useWhatsApp);
      if (uri == null ||
          !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        if (mounted) dakMessage(context, 'संदेश ऐप नहीं खुला।');
      }
    } catch (_) {
      if (mounted)
        dakMessage(context, 'साक्षी संदेश नहीं खुला। जानकारी फिर से जाँचें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    if (_busy) return;
    setState(() => _busy = true);
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DakFormScreen(
          record: _record!,
          onDataChanged: widget.onDataChanged,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _delete() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await confirmDakAction(
      context,
      title: 'डाक हटाएँ?',
      message:
          '${_record!.serialNumber} और उससे जुड़े दस्तावेज़ हटेंगे। जुड़ा मुकदमा नहीं हटेगा। इस डाक को बाद में केवल पुराने बैकअप से वापस लाया जा सकेगा।',
      action: 'डाक हटाएँ',
    );
    if (!ok || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    setState(() => _busy = true);
    try {
      await _repository.deleteRecord(widget.dakId);
      widget.onDataChanged();
      try {
        await DakReminderService.reconcile();
      } catch (_) {
        if (mounted)
          dakMessage(
            context,
            'डाक हट गई; रिमाइंडर हटाने के लिए ऐप दोबारा खोलें।',
          );
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      // The record deletion can commit before the vault cleanup journal fails.
      // Reconcile against the database even on this path so a deleted record
      // cannot leave a stale notification behind.
      try {
        await DakReminderService.reconcile();
      } catch (_) {}
      if (mounted) {
        setState(() => _busy = false);
        dakMessage(context, 'डाक पूरी तरह नहीं हट सकी। स्थिति दोबारा जाँचें।');
        await _load();
      }
    }
  }

  Future<void> _removeAttachment(DakAttachment file) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await confirmDakAction(
      context,
      title: 'दस्तावेज़ हटाएँ?',
      message: '${file.fileName} इस डाक से हटेगा।',
      action: 'दस्तावेज़ हटाएँ',
    );
    if (!ok || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    setState(() => _busy = true);
    try {
      await _repository.deleteAttachment(file.id);
      widget.onDataChanged();
    } catch (_) {
      if (mounted)
        dakMessage(context, 'दस्तावेज़ नहीं हट सका। स्थिति दोबारा जाँचें।');
    }
    if (mounted) await _load();
  }

  Future<void> _renameAttachment(DakAttachment file) async {
    if (_busy) return;
    setState(() => _busy = true);
    final name = await renameDakAttachment(context, file.fileName);
    if (name == null || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    setState(() => _busy = true);
    try {
      await _repository.renameAttachment(file.id, name);
      widget.onDataChanged();
    } catch (_) {
      if (mounted) dakMessage(context, 'दस्तावेज़ का नाम सुरक्षित नहीं हुआ।');
    }
    if (mounted) await _load();
  }

  Future<void> _openCase(int id) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final item = await DatabaseHelper.instance.getCaseById(id);
      if (!mounted) return;
      if (item == null) {
        dakMessage(context, 'जुड़ा मुकदमा अब उपलब्ध नहीं है।');
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              CaseDetailScreen(caseItem: item, onUpdated: widget.onDataChanged),
        ),
      );
    } catch (_) {
      if (mounted) dakMessage(context, 'मुकदमा नहीं खुला।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createGd() async {
    if (_busy || _record == null) return;
    setState(() => _busy = true);
    try {
      final record = _record!;
      final text = record.informationText.trim().isEmpty
          ? await GdSentenceTemplates.prepare(record)
          : GdTextBuilder.information(record);
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => GdEditorScreen(
            onDataChanged: widget.onDataChanged,
            initialDraft: GdReport(
              reportDate: AppConstants.todayYmd(),
              rangeFrom: record.receivedDate,
              rangeTo: record.receivedDate,
              bodyText: text,
              items: [GdReportItem.fromDak(record, informationText: text)],
            ),
          ),
        ),
      );
    } on FormatException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _auditLabel(String type) =>
      const {
        'dak.created': 'डाक बनाई गई',
        'dak.updated': 'डाक बदली गई',
        'dak.attachment_added': 'दस्तावेज़ जोड़ा गया',
        'dak.attachment_deleted': 'दस्तावेज़ हटाया गया',
        'dak.attachment_renamed': 'दस्तावेज़ का नाम बदला गया',
        'dak.case_linked': 'मुकदमा लिंक बदला गया',
        'dak.deleted': 'डाक हटाई गई',
      }[type] ??
      'डाक में बदलाव दर्ज हुआ';

  @override
  Widget build(BuildContext context) {
    final record = _record;
    return Scaffold(
      appBar: AppBar(title: Text(record?.serialNumber ?? 'डाक विवरण')),
      body: _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('डाक पढ़ी नहीं जा सकी।'),
                  TextButton(
                    onPressed: _load,
                    child: const Text('दोबारा प्रयास करें'),
                  ),
                ],
              ),
            )
          : _busy && record == null
          ? const Center(child: CircularProgressIndicator())
          : record == null
          ? const Center(child: Text('यह डाक अब उपलब्ध नहीं है।'))
          : ListView(
              key: const ValueKey('dak-detail'),
              padding: const EdgeInsets.all(16),
              children: [
                if (_busy) const LinearProgressIndicator(),
                Text(
                  record.letterTypeLabel,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text('श्रेणी: ${record.mainCategoryLabel}'),
                const SizedBox(height: 8),
                Text('स्थिति: ${record.status.label}'),
                Text(
                  'प्राप्ति तिथि: ${AppConstants.formatDisplayDate(record.receivedDate)}',
                ),
                if (record.effectiveDueDate.isNotEmpty)
                  Text(
                    'पेशी / नियत तिथि: ${AppConstants.formatDisplayDate(record.effectiveDueDate)}',
                  ),
                if (record.reminderAtUtc != null)
                  Text('रिमाइंडर: ${record.reminderAtUtc!.toLocal()}'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _edit,
                      icon: const Icon(Icons.edit),
                      label: const Text('डाक बदलें'),
                    ),
                    if (DakWitnessContact.fromRecord(record) != null)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _openWitnessDraft,
                        icon: const Icon(Icons.message_outlined),
                        label: const Text('साक्षी संदेश'),
                      ),
                    if (record.caseId != null)
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _openCase(record.caseId!),
                        icon: const Icon(Icons.folder_open),
                        label: const Text('जुड़ा मुकदमा खोलें'),
                      ),
                    TextButton.icon(
                      onPressed: _busy ? null : _delete,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('डाक हटाएँ'),
                    ),
                  ],
                ),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('सूचना (GD विवरण)'),
                  subtitle: SelectableText(
                    record.informationText.isEmpty
                        ? 'सूचना अभी नहीं लिखी गई है।'
                        : record.informationText,
                  ),
                ),
                if (record.sourceText.isNotEmpty)
                  ExpansionTile(
                    title: const Text('मूल डाक का पाठ'),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(record.sourceText),
                      ),
                    ],
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const ValueKey('dak-create-gd'),
                    onPressed: _busy ? null : _createGd,
                    icon: const Icon(Icons.article_outlined),
                    label: const Text('इस सूचना से GD ड्राफ्ट'),
                  ),
                ),
                for (final item in _displayFields(record))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.label),
                    subtitle: SelectableText(
                      item.value.isEmpty ? 'दर्ज नहीं' : item.value,
                    ),
                  ),
                if (record.notes.isNotEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('टिप्पणी'),
                    subtitle: SelectableText(record.notes),
                  ),
                const Divider(),
                Text(
                  'दस्तावेज़ (${_attachments.length})',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (_attachments.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('दस्तावेज़ जोड़ने के लिए डाक बदलें खोलें।'),
                  ),
                for (final file in _attachments)
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          title: Text(file.fileName),
                          leading: Icon(
                            file.fileType == 'pdf'
                                ? Icons.picture_as_pdf
                                : Icons.image,
                          ),
                          onTap: _busy
                              ? null
                              : () => showDakAttachment(
                                  context,
                                  filePath: file.filePath,
                                  fileName: file.fileName,
                                  fileType: file.fileType,
                                ),
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _renameAttachment(file),
                              child: const Text('नाम बदलें'),
                            ),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _removeAttachment(file),
                              child: const Text('दस्तावेज़ हटाएँ'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                ExpansionTile(
                  title: const Text('बदलाव का इतिहास'),
                  children: [
                    if (_auditFailed) const Text('इतिहास पढ़ा नहीं जा सका।'),
                    if (!_auditFailed && _audit.isEmpty)
                      const Text('इतिहास उपलब्ध नहीं है।'),
                    for (final event in _audit)
                      ListTile(
                        title: Text(_auditLabel('${event['event_type']}')),
                        subtitle: Text(
                          '${event['occurred_at_utc'] ?? event['timestamp_utc'] ?? event['created_at_utc'] ?? ''}',
                        ),
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}
