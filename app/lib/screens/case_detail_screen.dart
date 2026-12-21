import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';
import '../models/case_model.dart';
import 'case_hearing_editor_dialog.dart';
import 'case_witness_editor_dialog.dart';
import 'witness_history_screen.dart';
import 'witness_summons_draft_screen.dart';
import 'dak_screen.dart';
import '../models/case_audit_timeline_item.dart';
import '../models/case_checklist_item.dart';
import '../services/attachment_vault_service.dart';
import '../services/witness_reminder_service.dart';
import '../utils/constants.dart';
import '../services/witness_contact.dart';
import '../ui/app_actions.dart';
import '../ui/app_choices.dart';

enum CaseDetailQuickAction { addWitness, addHearingEntry }

class CaseDetailScreen extends StatefulWidget {
  final CaseModel caseItem;
  final VoidCallback onUpdated;
  final CaseDetailQuickAction? initialQuickAction;

  const CaseDetailScreen({
    super.key,
    required this.caseItem,
    required this.onUpdated,
    this.initialQuickAction,
  });

  @override
  State<CaseDetailScreen> createState() => _CaseDetailScreenState();
}

class _CaseDetailScreenState extends State<CaseDetailScreen> {
  late CaseModel _caseItem = widget.caseItem;
  int _loadGeneration = 0;
  List<HearingHistoryItem> _history = [];
  List<CaseAuditTimelineItem> _caseAuditEvents = [];
  bool _auditTimelineUnavailable = false;
  List<WitnessItem> _witnesses = [];
  List<AttachmentItem> _attachments = [];
  List<CaseChecklistItem> _checklistItems = [];
  List<CaseModel> _relatedCases = [];
  bool _checklistUnavailable = false;
  bool _loading = true;

  bool get _isReadOnly =>
      _caseItem.archivedAtUtc != null ||
      _caseItem.deletedAtUtc != null;

  @override
  void initState() {
    super.initState();
    _loadAll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isReadOnly || _initialQuickActionLaunched) return;
      _initialQuickActionLaunched = true;
      switch (widget.initialQuickAction) {
        case CaseDetailQuickAction.addWitness:
          _addWitness();
          break;
        case CaseDetailQuickAction.addHearingEntry:
          _addHearingEntry();
          break;
        case null:
          break;
      }
    });
  }

  bool _initialQuickActionLaunched = false;

  Future<void> _loadAll() async {
    final id = _caseItem.id;
    if (id == null) return;
    final generation = ++_loadGeneration;
    setState(() => _loading = true);
    try {
    final db = DatabaseHelper.instance;
    final current = await db.getCaseById(id);
    if (!mounted || generation != _loadGeneration) return;
    if (current == null) { Navigator.maybePop(context); return; }
    final res = await Future.wait([
      db.getHearingHistory(id),
      db.getWitnesses(id, includeArchived: true),
      db.getAttachments(id),
      db.getRelatedCases(id),
    ]);
    List<CaseAuditTimelineItem> auditEvents = [];
    var auditUnavailable = false;
    try {
      final rows = await db.getCaseAuditEvents(id);
      auditEvents = rows
          .map(CaseAuditTimelineItem.fromAuditEvent)
          .toList(growable: false);
    } catch (_) {
      auditUnavailable = true;
    }
    List<CaseChecklistItem> checklistItems = [];
    var checklistUnavailable = false;
    try {
      checklistItems = await db.getCaseChecklistItems(id);
    } catch (_) {
      checklistUnavailable = true;
    }
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _caseItem = current;
      _history = res[0] as List<HearingHistoryItem>;
      _witnesses = res[1] as List<WitnessItem>;
      _attachments = res[2] as List<AttachmentItem>;
      _relatedCases = res[3] as List<CaseModel>;
      _checklistItems = checklistItems;
      _checklistUnavailable = checklistUnavailable;
      _caseAuditEvents = auditEvents;
      _auditTimelineUnavailable = auditUnavailable;
      _loading = false;
    });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(()=>_loading=false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('मुकदमे का वर्तमान विवरण नहीं मिला। पुनः खोलें।')));
      }
    }
  }

  bool _entryOpen = false;

  Future<void> _addHearingEntry() async {
    if (_entryOpen || _isReadOnly || _caseItem.id == null) return;
    _entryOpen = true;
    try {
      final entry = await showDialog<HearingHistoryItem>(
        context: context,
        builder: (_) => CaseHearingEditorDialog(caseItem: _caseItem),
      );
      if (!mounted || entry == null || _isReadOnly) return;
      await DatabaseHelper.instance.addHearingEntryAndUpdateCase(
        entry,
        nextDate: entry.nextDate,
        caseStage: entry.stage,
      );
      widget.onUpdated();
      if (mounted) await _loadAll();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'कार्यवाही सुरक्षित नहीं हुई। मुकदमे की स्थिति जाँचकर फिर प्रयास करें।',
            ),
          ),
        );
    } finally {
      _entryOpen = false;
    }
  }

  Future<void> _transferCase() async {
    final caseId = _caseItem.id;
    if (_isReadOnly || caseId == null) return;
    var customCourt = '';
    var transferReason = '';
    final manualCourt = AppConstants.courts.last;
    var selectedCourt = AppConstants.courts.firstWhere(
      (court) => court != _caseItem.courtName && court != manualCourt,
      orElse: () => manualCourt,
    );
    var transferDate = DateTime.now();
    var validationError = '';

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('न्यायालय स्थानांतरण दर्ज करें'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('वर्तमान न्यायालय: ${_caseItem.courtName}'),
                const SizedBox(height: 10),
                AppChoiceField<String>(
                  id: 'case.transfer.court',
                  label: 'नया न्यायालय',
                  value: selectedCourt,
                  options: AppConstants.courts
                      .map(
                        (court) =>
                            AppChoiceOption<String>(value: court, label: court),
                      )
                      .toList(),
                  onChanged: (value) => setDlg(() {
                    selectedCourt = value ?? selectedCourt;
                    validationError = '';
                  }),
                ),
                if (selectedCourt == manualCourt) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const ValueKey('case.transfer.custom_court'),
                    initialValue: customCourt,
                    onChanged: (value) => customCourt = value,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'नए न्यायालय का नाम',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_today, size: 16),
                  label: Text(
                    'स्थानांतरण तारीख़: ${AppConstants.formatDisplayDate(AppConstants.toYmd(transferDate))}',
                  ),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: transferDate,
                      firstDate: DateTime(1990),
                      lastDate: DateTime(2040),
                    );
                    if (picked != null) setDlg(() => transferDate = picked);
                  },
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const ValueKey('case.transfer.reason'),
                  initialValue: transferReason,
                  maxLength: 1000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'स्थानांतरण का कारण *',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => setDlg(() {
                    transferReason = value;
                    validationError = '';
                  }),
                ),
                if (validationError.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      validationError,
                      style: const TextStyle(color: Colors.red),
                    ),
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
              onPressed: () {
                final targetCourt = selectedCourt == manualCourt
                    ? customCourt.trim()
                    : selectedCourt;
                if (targetCourt.isEmpty || targetCourt.length > 120) {
                  setDlg(
                    () => validationError = 'नए न्यायालय का सही नाम लिखें।',
                  );
                  return;
                }
                if (targetCourt == _caseItem.courtName.trim()) {
                  setDlg(
                    () => validationError =
                        'नया न्यायालय वर्तमान न्यायालय से अलग होना चाहिए।',
                  );
                  return;
                }
                if (transferReason.trim().isEmpty) {
                  setDlg(
                    () => validationError = 'स्थानांतरण का कारण आवश्यक है।',
                  );
                  return;
                }
                Navigator.pop(ctx, {
                  'court': targetCourt,
                  'date': AppConstants.toYmd(transferDate),
                  'reason': transferReason.trim(),
                });
              },
              child: const Text('स्थानांतरण सुरक्षित करें'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted || _isReadOnly) return;

    try {
      await DatabaseHelper.instance.transferCase(
        caseId: caseId,
        newCourt: result['court']!,
        transferDate: result['date']!,
        reason: result['reason']!,
      );
      widget.onUpdated();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('न्यायालय स्थानांतरण सुरक्षित नहीं हुआ: $e')),
        );
      }
    }
  }

  Future<void> _reopenCase() async {
    final caseId = _caseItem.id;
    if (_isReadOnly ||
        caseId == null ||
        !AppConstants.disposalOptions.contains(
          _caseItem.disposalStatus,
        ) ||
        _caseItem.disposalStatus == 'लंबित') {
      return;
    }
    var reopenReason = '';
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('निस्तारित मुकदमा फिर खोलें'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('पूर्व निस्तारण: ${_caseItem.disposalStatus}'),
              if (_caseItem.disposalNote.trim().isNotEmpty)
                Text('पूर्व विवरण: ${_caseItem.disposalNote}'),
              const SizedBox(height: 8),
              const Text(
                'पुराना निस्तारण विवरण इतिहास में सुरक्षित रहेगा। फिर खोलने का कारण अनिवार्य है।',
                style: TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 10),
              TextFormField(
                initialValue: reopenReason,
                onChanged: (value) => reopenReason = value,
                maxLength: 1000,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'फिर खोलने का कारण *',
                  border: OutlineInputBorder(),
                ),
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
            onPressed: () {
              final clean = reopenReason.trim();
              if (clean.isNotEmpty && clean.length <= 1000) {
                Navigator.pop(ctx, clean);
              }
            },
            child: const Text('मुकदमा फिर खोलें'),
          ),
        ],
      ),
    );
    if (reason == null || !mounted || _isReadOnly) return;

    try {
      await DatabaseHelper.instance.reopenCase(caseId: caseId, reason: reason);
      widget.onUpdated();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('मुकदमा फिर नहीं खुला: $e')));
      }
    }
  }

  Future<void> _addWitness() async {
    if (_entryOpen || _isReadOnly || _caseItem.id == null) return;
    _entryOpen = true;
    try {
      final witness = await showDialog<WitnessItem>(
        context: context,
        builder: (_) => CaseWitnessEditorDialog(caseItem: _caseItem),
      );
      if (!mounted || witness == null || _isReadOnly) return;
      await DatabaseHelper.instance.addWitness(witness);
      widget.onUpdated();
      if (mounted) await _loadAll();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'साक्षी सुरक्षित नहीं हुआ। मुकदमे की स्थिति जाँचकर फिर प्रयास करें।',
            ),
          ),
        );
    } finally {
      _entryOpen = false;
    }
  }

  Future<void> _attachFile(bool fromCamera) async {
    if (_caseItem.id == null) return;

    try {
      late String srcPath;
      String fileName = '';
      String type = 'image';

      if (fromCamera) {
        final img = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 80,
        );
        if (!mounted || img == null) return;
        srcPath = img.path;
        fileName = p.basename(img.path);
      } else {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
        );
        if (!mounted || res == null || res.files.isEmpty) return;
        final selectedPath = res.files.single.path;
        if (selectedPath == null) return;
        srcPath = selectedPath;
        fileName = p.basename(res.files.single.name);
        type = fileName.toLowerCase().endsWith('.pdf') ? 'pdf' : 'image';
      }

      if (!await File(srcPath).exists()) {
        throw Exception('चुनी गई फ़ाइल उपलब्ध नहीं है');
      }
      if (!mounted) return;

      final staged = await DatabaseHelper.instance.stageVaultAttachment(
        sourcePath: srcPath,
        fileName: fileName,
        fileType: type,
        caseId: _caseItem.id!,
      );
      await DatabaseHelper.instance.addAttachment(staged);

      if (!mounted) return;
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('फ़ोटो / फ़ाइल सुरक्षित हो गई')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('फ़ाइल सुरक्षित करने में समस्या: $e')),
        );
      }
    }
  }

  Future<void> _openAttachment(AttachmentItem attachment) async {
    try {
      var openPath = attachment.filePath;
      if (attachment.storageKind == 'vault') {
        final preview = await AttachmentVaultService.instance.createPreview(
          vaultPath: attachment.filePath,
          originalFileName: attachment.fileName,
        );
        // Do not delete immediately: an external viewer can still be reading.
        // Startup cleanup removes stale previews on the next app launch.
        openPath = preview.file.path;
      } else if (!await File(openPath).exists()) {
        throw Exception('यह फ़ाइल फ़ोन में उपलब्ध नहीं है');
      }
      final result = await OpenFilex.open(openPath);
      if (!mounted) return;
      if (result.type != ResultType.done) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('फ़ाइल नहीं खुली: ${result.message}')),
        );
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('फ़ाइल खोलने में समस्या: $e')));
    }
  }

  Future<void> _openWhatsApp(WitnessItem w) async {
    try {
      final current = await DatabaseHelper.instance.getCaseById(_caseItem.id!);
      if (!mounted) return;
      if (current == null || current.archivedAtUtc != null ||
          !WitnessContact.validHearing(current.nextDate, current.disposalStatus)) {
        throw StateError('वर्तमान पेशी तारीख उपलब्ध नहीं है।');
      }
      final latest = await DatabaseHelper.instance.getWitnesses(current.id!);
      final person = latest.where((item) => item.id == w.id).firstOrNull;
      if (!mounted) return;
      if (person == null) throw StateError('साक्षी अब उपलब्ध नहीं है।');
      final uri = WitnessContact.whatsapp(person.phone, WitnessContact.message(
        name: person.name, court: current.courtName, crime: current.crimeNo,
        sections: current.sections, date: current.nextDate));
      if (uri == null) throw FormatException('वैध मोबाइल नंबर दर्ज करें।');
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('WhatsApp उपलब्ध नहीं है।');
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('साक्षी का मोबाइल नंबर और वर्तमान पेशी जाँचें।')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _caseItem.parties.isEmpty
                ? 'मुकदमा ${_caseItem.mukadmaNo}'
                : _caseItem.parties,
          ),
          backgroundColor: Theme.of(context).colorScheme.surface,
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          actions: [
            if (!_isReadOnly)
              PopupMenuButton<String>(
                key: const ValueKey('case.more'),
                tooltip: 'मुकदमे के अन्य विकल्प',
                enabled: !_loading && !_entryOpen,
                onSelected: (action) async {
                  if (_isReadOnly) return;
                  if (action == 'transfer') await _transferCase();
                  if (action == 'reopen') await _reopenCase();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'transfer',
                    child: Text('न्यायालय स्थानांतरण दर्ज करें'),
                  ),
                  if (AppConstants.disposalOptions.contains(
                        _caseItem.disposalStatus,
                      ) &&
                      _caseItem.disposalStatus != 'लंबित')
                    const PopupMenuItem(
                      value: 'reopen',
                      child: Text('निस्तारित मुकदमा फिर खोलें'),
                    ),
                ],
              ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: Theme.of(context).colorScheme.primary,
            unselectedLabelColor: Theme.of(context).colorScheme.onSurfaceVariant,
            indicatorColor: Theme.of(context).colorScheme.primary,
            tabs: [
              const Tab(
                key: ValueKey('case.tab.proceedings'),
                text: 'कार्यवाही',
              ),
              const Tab(
                key: ValueKey('case.tab.preparation'),
                text: 'पैरवी तैयारी',
              ),
              const Tab(
                key: ValueKey('case.tab.witnesses'),
                text: 'साक्षी व समन',
              ),
              const Tab(key: ValueKey('case.tab.documents'), text: 'दस्तावेज'),
              Tab(
                key: const ValueKey('case.tab.history'),
                text: AppActionRegistry.label('case.history'),
              ),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _buildTimelineTab(),
                  _buildChecklistTab(),
                  _buildWitnessTab(),
                  _buildAttachmentsTab(),
                  _buildAuditHistoryTab(),
                ],
              ),
      ),
    );
  }

  Widget _caseIdentity() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'मुकदमे की जानकारी',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text('मुकदमा संख्या: ${_caseItem.mukadmaNo}'),
          Text('अपराध संख्या: ${_caseItem.crimeNo}'),
          if (_caseItem.year > 0) Text('वर्ष: ${_caseItem.year}'),
          if (_caseItem.parties.isNotEmpty)
            SelectableText('पक्षकार: ${_caseItem.parties}'),
          Text('थाना: ${_caseItem.thana}'),
          Text('न्यायालय: ${_caseItem.courtName}'),
          if (_caseItem.sections.isNotEmpty)
            Text('धारा: ${_caseItem.sections}'),
          Text(
            'अगली पेशी: ${AppConstants.formatDisplayDate(_caseItem.nextDate)}',
          ),
          if (_isReadOnly)
            const Text(
              'यह रिकॉर्ड आर्काइव या रीसायकल बिन में है। इसे केवल पढ़ा जा सकता है।',
            ),
        ],
      ),
    ),
  );

  Widget _buildTimelineTab() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      _caseIdentity(),
      const SizedBox(height: 12),
      if (!_isReadOnly)
        FilledButton.icon(
          key: const ValueKey('hearing.add'),
          onPressed: _addHearingEntry,
          icon: const Icon(Icons.add),
          label: Text(AppActionRegistry.label('hearing.add')),
        ),
      const SizedBox(height: 16),
      Text(
        'सुनवाई / कार्यवाही इतिहास',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      if (_history.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('कोई सुनवाई / कार्यवाही इतिहास दर्ज नहीं है।'),
          ),
        ),
      for (final hearing in _history)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${AppConstants.formatDisplayDate(hearing.hearingDate)} · ${hearing.stage}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (hearing.orderNote.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SelectableText(hearing.orderNote),
                ],
                const SizedBox(height: 8),
                Text(
                  'अगली तारीख: ${AppConstants.formatDisplayDate(hearing.nextDate)}',
                ),
              ],
            ),
          ),
        ),
    ],
  );

  Widget _buildAuditHistoryTab() => ListView(
    key: const ValueKey('case.history'),
    padding: const EdgeInsets.all(16),
    children: [
      Text(
        AppActionRegistry.label('case.history'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const Text(
        'रिकॉर्ड में कब और क्या बदलाव हुआ। यह इतिहास केवल पढ़ने के लिए है।',
      ),
      const SizedBox(height: 12),
      if (_auditTimelineUnavailable)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('रिकॉर्ड बदलाव का इतिहास अभी उपलब्ध नहीं है।'),
          ),
        )
      else if (_caseAuditEvents.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('अभी कोई रिकॉर्ड बदलाव दर्ज नहीं है।'),
          ),
        )
      else
        for (final event in _caseAuditEvents)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(event.timestampLabel),
                  if (event.hasOcrSources && event.detail.isNotEmpty)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('OCR स्रोत देखें'),
                      children: [SelectableText(event.detail)],
                    )
                  else if (event.detail.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SelectableText(event.detail),
                  ],
                ],
              ),
            ),
          ),
    ],
  );

  Future<void> _createDefaultCaseChecklist() async {
    final caseId = _caseItem.id;
    if (caseId == null || _checklistUnavailable) return;
    try {
      await DatabaseHelper.instance.addDefaultCaseChecklistItems(caseId);
      await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('तैयारी सूची शुरू नहीं हुई: $e')),
        );
      }
    }
  }

  Future<void> _addCaseChecklistItem() async {
    final caseId = _caseItem.id;
    if (caseId == null || _checklistUnavailable) return;
    var enteredTitle = '';
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('तैयारी का कार्य जोड़ें'),
        content: TextFormField(
          initialValue: enteredTitle,
          onChanged: (value) => enteredTitle = value,
          autofocus: true,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'कार्य का नाम',
            hintText: 'जैसे: आदेश की प्रति सत्यापित करें',
          ),
          onFieldSubmitted: (value) {
            final clean = value.trim();
            if (clean.isNotEmpty && clean.length <= 120) {
              Navigator.pop(ctx, clean);
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () {
              final clean = enteredTitle.trim();
              if (clean.isNotEmpty && clean.length <= 120) {
                Navigator.pop(ctx, clean);
              }
            },
            child: const Text('जोड़ें'),
          ),
        ],
      ),
    );
    if (title == null || !mounted) return;
    try {
      await DatabaseHelper.instance.addCaseChecklistItem(caseId, title);
      await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('कार्य नहीं जुड़ा: $e')));
      }
    }
  }

  Future<void> _setCaseChecklistItemDone(int itemId, bool isDone) async {
    try {
      await DatabaseHelper.instance.updateCaseChecklistItemDone(itemId, isDone);
      await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('स्थिति अपडेट नहीं हुई: $e')));
      }
    }
  }

  Future<void> _removeCaseChecklistItem(CaseChecklistItem item) async {
    if (item.id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('तैयारी का कार्य हटाएँ?'),
        content: Text('"${item.title}" सूची से हट जाएगा।'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('हटाएँ'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await DatabaseHelper.instance.deleteCaseChecklistItem(item.id!);
      await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('कार्य नहीं हटाया गया: $e')));
      }
    }
  }

  Future<void> _addRelatedCase() async {
    final caseId = _caseItem.id;
    if (caseId == null || _isReadOnly) return;
    try {
      final existingIds = _relatedCases
          .map((item) => item.id)
          .whereType<int>()
          .toSet();
      final candidates = (await DatabaseHelper.instance.getAllCases())
          .where((item) => item.id != caseId && !existingIds.contains(item.id))
          .toList(growable: false);
      if (!mounted) return;
      if (candidates.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'लिंक करने के लिए कोई अन्य सक्रिय मुकदमा उपलब्ध नहीं है।',
            ),
          ),
        );
        return;
      }
      var searchText = '';
      final selected = await showDialog<CaseModel>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final query = searchText.trim().toLowerCase();
            final filtered = candidates
                .where((item) {
                  final searchable = [
                    item.parties,
                    item.mukadmaNo,
                    item.crimeNo,
                    item.cnrNo,
                    item.thana,
                    item.courtName,
                    item.year.toString(),
                  ].join(' ').toLowerCase();
                  return query.isEmpty || searchable.contains(query);
                })
                .toList(growable: false);
            return AlertDialog(
              title: const Text('संबंधित मुकदमा चुनें'),
              content: SizedBox(
                width: 520,
                height: 440,
                child: Column(
                  children: [
                    TextFormField(
                      initialValue: searchText,
                      onChanged: (value) =>
                          setDialogState(() => searchText = value),
                      decoration: const InputDecoration(
                        labelText: 'मुकदमा / FIR / CNR / पक्षकार खोजें',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(child: Text('कोई मिलान नहीं मिला।'))
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final item = filtered[index];
                                return ListTile(
                                  leading: const Icon(
                                    Icons.folder_shared_outlined,
                                  ),
                                  title: Text(
                                    item.parties.isEmpty
                                        ? 'मुकदमा ${item.mukadmaNo}'
                                        : item.parties,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    'मुकदमा: ${item.mukadmaNo} | FIR: ${item.crimeNo} | वर्ष: ${item.year}\nन्यायालय: ${item.courtName}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () =>
                                      Navigator.pop(dialogContext, item),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('रद्द करें'),
                ),
              ],
            );
          },
        ),
      );
      if (selected == null || !mounted) return;
      await DatabaseHelper.instance.linkRelatedCases(caseId, selected.id!);
      widget.onUpdated();
      await _loadAll();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('संबंधित मुकदमा लिंक नहीं हुआ: $error')),
        );
      }
    }
  }

  Future<void> _removeRelatedCase(CaseModel related) async {
    final caseId = _caseItem.id;
    final relatedId = related.id;
    if (caseId == null || relatedId == null || _isReadOnly) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('संबंधित मुकदमा हटाएँ?'),
        content: Text(
          'क्या "${related.parties.isEmpty ? related.mukadmaNo : related.parties}" का लिंक हटाना है? दोनों मुकदमों के मूल रिकॉर्ड सुरक्षित रहेंगे।',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('लिंक हटाएँ'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await DatabaseHelper.instance.unlinkRelatedCases(caseId, relatedId);
      widget.onUpdated();
      await _loadAll();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('संबंधित लिंक नहीं हटाया गया: $error')),
        );
      }
    }
  }

  Future<void> _openRelatedCase(CaseModel related) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CaseDetailScreen(
          caseItem: related,
          onUpdated: () {
            widget.onUpdated();
            if (mounted) _loadAll();
          },
        ),
      ),
    );
    if (mounted) await _loadAll();
  }

  List<Widget> _relatedCaseWidgets() => [
    Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'संबंधित मुकदमे',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                Text('${_relatedCases.length}'),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'यहाँ केवल आपके द्वारा स्पष्ट रूप से जोड़े गए मुकदमे दिखते हैं।',
            ),
            if (!_isReadOnly) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _addRelatedCase,
                icon: const Icon(Icons.add_link),
                label: const Text('संबंधित मुकदमा जोड़ें'),
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'आर्काइव / रीसायकल बिन रिकॉर्ड केवल पढ़ा जा सकता है।',
                ),
              ),
          ],
        ),
      ),
    ),
    if (_relatedCases.isEmpty)
      const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text('अभी कोई संबंधित मुकदमा लिंक नहीं है।'),
        ),
      ),
    ..._relatedCases.map(
      (related) => Card(
        child: ListTile(
          leading: const Icon(Icons.folder_shared_outlined),
          title: Text(
            related.parties.isEmpty
                ? 'मुकदमा ${related.mukadmaNo}'
                : related.parties,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            'मुकदमा: ${related.mukadmaNo} | FIR: ${related.crimeNo} | वर्ष: ${related.year}\nन्यायालय: ${related.courtName}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          isThreeLine: true,
          onTap: () => _openRelatedCase(related),
          trailing:
              _isReadOnly ||
                  related.archivedAtUtc != null ||
                  related.deletedAtUtc != null
              ? null
              : IconButton(
                  icon: const Icon(Icons.link_off),
                  tooltip: 'लिंक हटाएँ',
                  onPressed: () => _removeRelatedCase(related),
                ),
        ),
      ),
    ),
  ];

  Widget _buildChecklistTab() {
    final total = _checklistItems.length;
    final done = _checklistItems.where((item) => item.isDone).length;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'सुनवाई तैयारी चेकलिस्ट',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Text('$done / $total'),
                  ],
                ),
                const SizedBox(height: 8),
                if (total > 0) LinearProgressIndicator(value: done / total),
                const SizedBox(height: 10),
                if (_checklistUnavailable)
                  const Text(
                    'तैयारी सूची अभी उपलब्ध नहीं है। डेटा सुरक्षित रखने के लिए बदलाव रोक दिए गए हैं।',
                  )
                else if (_checklistItems.isEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'इस मुकदमे के लिए अभी तैयारी सूची शुरू नहीं की गई है।',
                      ),
                      const SizedBox(height: 8),
                      if (!_isReadOnly)
                        OutlinedButton.icon(
                          onPressed: _createDefaultCaseChecklist,
                          icon: const Icon(Icons.playlist_add_check),
                          label: const Text('सामान्य तैयारी सूची शुरू करें'),
                        ),
                    ],
                  )
                else
                  ..._checklistItems.map(
                    (item) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: false,
                      checkboxScaleFactor: 1.35,
                      key: ValueKey('case.checklist.${item.id}'),
                      controlAffinity: ListTileControlAffinity.leading,
                      value: item.isDone,
                      onChanged: _isReadOnly || item.id == null
                          ? null
                          : (value) {
                              if (value != null)
                                _setCaseChecklistItemDone(item.id!, value);
                            },
                      title: Text(
                        item.title,
                        style: TextStyle(
                          decoration: item.isDone
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      secondary: _isReadOnly
                          ? null
                          : IconButton(
                              tooltip: 'कार्य हटाएँ',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: item.id == null
                                  ? null
                                  : () => _removeCaseChecklistItem(item),
                            ),
                    ),
                  ),
                if (!_checklistUnavailable && !_isReadOnly) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _addCaseChecklistItem,
                    icon: const Icon(Icons.add),
                    label: const Text('अपना कार्य जोड़ें'),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'यह केवल तैयारी की व्यक्तिगत सूची है; टिक करना न्यायालयी आदेश या कार्यवाही का विकल्प नहीं है।',
            style: TextStyle(fontSize: 14),
          ),
        ),
        const SizedBox(height: 20),
        ..._relatedCaseWidgets(),
      ],
    );
  }

  bool _witnessLifecycleBusy = false;

  Future<void> _changeWitnessLifecycle(
    WitnessItem witness,
    String action,
  ) async {
    if (_isReadOnly ||
        _witnessLifecycleBusy ||
        witness.id == null ||
        (action == 'archive' ? witness.isArchived : !witness.isArchived)) {
      return;
    }
    setState(() => _witnessLifecycleBusy = true);
    try {
      final purge = action == 'purge';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            purge
                ? 'साक्षी स्थायी रूप से हटाएँ?'
                : action == 'restore'
                ? 'साक्षी वापस सक्रिय करें?'
                : 'साक्षी आर्काइव करें?',
          ),
          content: Text(
            purge
                ? 'साक्षी की उपस्थिति, परीक्षा, समन व रिमाइंडर इतिहास स्थायी रूप से हट जाएगा। मुकदमा, सुनवाई, दस्तावेज़ और ऑडिट लॉग सुरक्षित रहेंगे। पुराने बैकअप की प्रतियाँ नहीं हटेंगी।'
                : action == 'restore'
                ? 'पुरानी ID और सभी रिकॉर्ड सहित साक्षी वापस सक्रिय होगा।'
                : 'साक्षी सक्रिय सूची से हटेगा; उसका इतिहास सुरक्षित रहेगा।',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('रद्द'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(purge ? 'आगे बढ़ें' : 'पुष्टि करें'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      String? phrase;
      if (purge) {
        var enteredPhrase = '';
        phrase = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('अंतिम पुष्टि'),
            content: TextFormField(
              initialValue: enteredPhrase,
              onChanged: (value) => enteredPhrase = value,
              decoration: const InputDecoration(
                labelText: 'PERMANENTLY DELETE लिखें',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('रद्द'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, enteredPhrase),
                child: const Text('स्थायी रूप से हटाएँ'),
              ),
            ],
          ),
        );
        if (phrase != 'PERMANENTLY DELETE' || !mounted) return;
      }
      final db = DatabaseHelper.instance;
      if (purge) {
        await db.purgeWitness(
          _caseItem.id!,
          witness.id!,
          confirmationPhrase: phrase!,
        );
      } else if (action == 'restore') {
        await db.restoreWitness(_caseItem.id!, witness.id!);
      } else {
        await db.deleteWitness(witness.id!);
      }
      if (!mounted) return;
      await _loadAll();
      if (!mounted) return;
      widget.onUpdated();
      try {
        await WitnessReminderService.reconcile();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'रिकॉर्ड अपडेट हुआ, लेकिन रिमाइंडर अपडेट नहीं हुए।',
              ),
            ),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('साक्षी रिकॉर्ड में बदलाव पूरा नहीं हुआ।'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _witnessLifecycleBusy = false);
    }
  }

  Future<void> _changeWitnessSummary(WitnessItem witness) async {
    if (_isReadOnly ||
        witness.isArchived ||
        witness.id == null ||
        _witnessLifecycleBusy)
      return;
    setState(() => _witnessLifecycleBusy = true);
    try {
      final status = await showDialog<String>(
        context: context,
        builder: (_) =>
            WitnessSummaryStatusDialog(witness: witness, readOnly: _isReadOnly),
      );
      if (!mounted ||
          _isReadOnly ||
          witness.isArchived ||
          status == null ||
          status == witness.summonStatus ||
          !AppConstants.summonStatuses.contains(status))
        return;
      await DatabaseHelper.instance.updateWitnessStatus(witness.id!, status);
      widget.onUpdated();
      if (mounted) await _loadAll();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'पुराने रिकॉर्ड की समन स्थिति सुरक्षित नहीं हुई। फिर प्रयास करें।',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _witnessLifecycleBusy = false);
    }
  }

  Future<void> _openWitnessHistory(WitnessItem witness) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WitnessHistoryScreen(
          witness: witness,
          hearings: _history,
          attachments: _attachments,
          readOnly: _isReadOnly || witness.isArchived,
        ),
      ),
    );
    if (mounted) await _loadAll();
  }

  Widget _buildWitnessTab() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      if (!_isReadOnly)
        FilledButton.icon(
          key: const ValueKey('witness.add'),
          onPressed: _addWitness,
          icon: const Icon(Icons.person_add),
          label: Text(AppActionRegistry.label('witness.add')),
        ),
      const SizedBox(height: 12),
      const Text(
        'साक्षी चुनकर उपस्थिति, गवाही और समन का नया विवरण दर्ज करें या पिछला इतिहास देखें।',
      ),
      if (_witnesses.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('कोई साक्षी दर्ज नहीं है।'),
          ),
        ),
      for (final witness in _witnesses)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        witness.details.combined(witness.name),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (!_isReadOnly)
                      PopupMenuButton<String>(
                        key: ValueKey('witness.more.${witness.id}'),
                        enabled: !_witnessLifecycleBusy,
                        tooltip: '${witness.name} के अन्य विकल्प',
                        onSelected: (action) async {
                          if (action == 'summary')
                            await _changeWitnessSummary(witness);
                          else
                            await _changeWitnessLifecycle(witness, action);
                        },
                        itemBuilder: (_) => [
                          if (witness.isArchived) ...[
                            const PopupMenuItem(
                              value: 'restore',
                              child: Text('वापस सक्रिय करें'),
                            ),
                            const PopupMenuItem(
                              value: 'purge',
                              child: Text('स्थायी रूप से हटाएँ'),
                            ),
                          ] else ...[
                            PopupMenuItem(
                              value: 'summary',
                              child: Text(
                                AppActionRegistry.label('witness.summary'),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'archive',
                              child: Text('आर्काइव करें'),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
                if (witness.role.isNotEmpty) Text('भूमिका: ${witness.role}'),
                if (witness.isArchived)
                  const Text('आर्काइव साक्षी · केवल पढ़ें'),
                Text('पुराने रिकॉर्ड की समन स्थिति: ${witness.summonStatus}'),
                Text(
                  witness.phone.isEmpty
                      ? 'मोबाइल दर्ज नहीं है।'
                      : 'मोबाइल: ${witness.phone}',
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  key: ValueKey('witness.history.${witness.id}'),
                  onPressed: () => _openWitnessHistory(witness),
                  icon: const Icon(Icons.history),
                  label: const Text('उपस्थिति, गवाही और समन खोलें'),
                ),
                if (!_isReadOnly && !witness.isArchived)
                  OutlinedButton.icon(
                    key: ValueKey('witness.summons-draft.${witness.id}'),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => WitnessSummonsDraftScreen(
                          caseItem: _caseItem,
                          witness: witness,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('साक्षी सम्मन का ड्राफ्ट'),
                  ),
                if (witness.phone.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: ValueKey('witness.call.${witness.id}'),
                        onPressed: () =>
                            launchUrl(Uri.parse('tel:${witness.phone}')),
                        icon: const Icon(Icons.call),
                        label: const Text('कॉल करें'),
                      ),
                      OutlinedButton.icon(
                        key: ValueKey('witness.whatsapp.${witness.id}'),
                        onPressed: () => _openWhatsApp(witness),
                        icon: const Icon(Icons.chat),
                        label: const Text('WhatsApp खोलें'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
    ],
  );

  Widget _buildAttachmentsTab() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      OutlinedButton.icon(
        key: const ValueKey('case.linked-dak'),
        onPressed: _caseItem.id == null ? null : () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => DakScreen(
            caseId: _caseItem.id,
            onDataChanged: widget.onUpdated,
          )),
        ),
        icon: const Icon(Icons.markunread_mailbox_outlined),
        label: const Text('इस मुकदमे से जुड़ी डाक'),
      ),
      const SizedBox(height: 10),
      if (!_isReadOnly)
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('document.camera'),
                onPressed: () => _attachFile(true),
                icon: const Icon(Icons.camera_alt),
                label: const Text('फ़ोटो खींचें'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('document.file'),
                onPressed: () => _attachFile(false),
                icon: const Icon(Icons.attach_file),
                label: const Text('PDF / फ़ोटो चुनें'),
              ),
            ),
          ],
        ),
      const SizedBox(height: 10),
      if (_attachments.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('कोई अटैचमेंट सेव नहीं है।'),
          ),
        ),
      ..._attachments.map(
        (a) => Card(
          child: ListTile(
            leading: Icon(
              a.fileType == 'pdf' ? Icons.picture_as_pdf : Icons.image,
              color: a.fileType == 'pdf' ? Colors.red : Colors.blue,
            ),
            title: Text(a.fileName),
            subtitle: const Text('खोलने के लिए टैप करें'),
            onTap: () => _openAttachment(a),
            trailing: _isReadOnly
                ? null
                : IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    key: ValueKey('document.remove.${a.id}'),
                    tooltip: 'दस्तावेज़ हटाएँ: ${a.fileName}',
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('दस्तावेज़ हटाएँ?'),
                          content: Text(
                            'क्या "${a.fileName}" फ़ाइल और उसकी सेव कॉपी हटानी है?',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('रद्द करें'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('हटाएँ'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                      await DatabaseHelper.instance.deleteAttachment(a.id!);
                      if (mounted) await _loadAll();
                    },
                  ),
          ),
        ),
      ),
    ],
  );
}

/// The legacy summary is explicitly edited; it never creates hearing events or
/// treats a label such as 'गवाही पूर्ण' as evidence of an examination.
class WitnessSummaryStatusDialog extends StatefulWidget {
  const WitnessSummaryStatusDialog({
    super.key,
    required this.witness,
    required this.readOnly,
  });
  final WitnessItem witness;
  final bool readOnly;

  @override
  State<WitnessSummaryStatusDialog> createState() =>
      _WitnessSummaryStatusDialogState();
}

class _WitnessSummaryStatusDialogState
    extends State<WitnessSummaryStatusDialog> {
  late String? _status;
  bool get _readOnly => widget.readOnly || widget.witness.isArchived;

  @override
  void initState() {
    super.initState();
    _status = AppConstants.summonStatuses.contains(widget.witness.summonStatus)
        ? widget.witness.summonStatus
        : null;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(AppActionRegistry.label('witness.summary')),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.witness.details.combined(widget.witness.name)),
            const SizedBox(height: 8),
            const Text(
              'यह पुराने रिकॉर्ड का संक्षिप्त समन कॉलम है। इसे बदलने से सुनवाईवार उपस्थिति या गवाही का विवरण नहीं बनेगा।',
            ),
            if (_readOnly) const Text('यह साक्षी केवल पढ़ा जा सकता है।'),
            AppChoiceField<String>(
              id: 'witness.summary.status',
              label: 'पुराने रिकॉर्ड की समन स्थिति',
              value: _status,
              options: [
                for (final status in AppConstants.summonStatuses)
                  AppChoiceOption<String>(value: status, label: status),
              ],
              onChanged: _readOnly
                  ? null
                  : (value) => setState(() => _status = value),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('रद्द करें'),
      ),
      FilledButton(
        key: const ValueKey('witness.summary.save'),
        onPressed:
            _readOnly ||
                _status == null ||
                _status == widget.witness.summonStatus
            ? null
            : () => Navigator.pop(context, _status),
        child: const Text('स्थिति सुरक्षित करें'),
      ),
    ],
  );
}
