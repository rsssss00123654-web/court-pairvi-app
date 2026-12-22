import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../database/dak_repository.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/dak_record.dart';
import '../services/attachment_vault_service.dart';
import '../services/cloud_vision_ocr.dart';
import '../services/local_ocr.dart';
import '../services/unified_ocr.dart';
import '../services/ocr_ai_evidence.dart';
import '../services/pairvi_ai_dispatch.dart';
import 'ocr_session_access.dart';
import '../services/dak_reminder_service.dart';
import '../services/dak_intake_service.dart';
import '../services/document_vault_storage.dart';
import '../services/pairvi_ai.dart';
import '../services/pairvi_ai_scan_upload.dart';
import '../utils/constants.dart';
import '../utils/dak_ocr_parser.dart';
import '../utils/dak_learning.dart';
import '../utils/dak_auto_learning.dart';
import '../utils/secure_settings.dart';
import '../utils/dak_court_match.dart';
import '../utils/dak_identity.dart';
import '../utils/dak_person_identity.dart';
import '../utils/dak_person_edit.dart';
import '../models/dak_intake.dart';
import 'dak_learning_screen.dart';
import '../utils/gd_sentence_templates.dart';
import 'gd_sentence_template_editor.dart';
import '../utils/notification_helper.dart';
import '../utils/ocr_helper.dart';
import '../utils/pdf_ocr_document.dart';
import '../utils/printed_ocr_parser.dart';
import 'cloud_ocr_settings_screen.dart';
import 'dak_widgets.dart';
import 'dak_detail_screen.dart';
import 'dak_source_selection.dart';
import 'dak_intake_screen.dart';
import 'dak_person_editor.dart';
import 'dak_smart_preview.dart';
import 'ocr_photo_review.dart';
import 'pairvi_ai_form.dart';

/// Keeps the receiving form's save lifecycle testable without substituting its
/// validation/review UI. Production still uses the shared encrypted repository.
class DakFormPersistence {
  const DakFormPersistence({
    required this.attachments,
    required this.findDuplicates,
    required this.save,
    required this.reconcileReminders,
  });
  final Future<List<DakAttachment>> Function(int) attachments;
  final Future<List<DakRecord>> Function(DakRecord) findDuplicates;
  final Future<int> Function(DakRecord, List<AttachmentItem>) save;
  final Future<void> Function() reconcileReminders;

  static final live = DakFormPersistence(
    attachments: DakRepository.instance.attachments,
    findDuplicates: DakRepository.instance.findDuplicates,
    save: (record, files) =>
        DakRepository.instance.save(record, stagedAttachments: files),
    reconcileReminders: DakReminderService.reconcile,
  );
}

class DakFormScreen extends StatefulWidget {
  const DakFormScreen({
    super.key,
    this.record,
    this.initialCaseId,
    this.persistence,
    this.draftReview = false,
    this.originalSourceText = '',
    this.originalIsTypedPaste = false,
    this.originalSources = const [],
    this.originalSourcePages = const {},
    this.onRetainDraft,
    this.learningStore,
    required this.onDataChanged,
  });
  final DakRecord? record;
  final int? initialCaseId;
  final DakFormPersistence? persistence;
  final SecureValueStore? learningStore;
  final bool draftReview;
  final String originalSourceText;
  final bool originalIsTypedPaste;
  final List<DakIntakeSource> originalSources;
  final Map<int, List<int>> originalSourcePages;
  final Future<void> Function(DakRecord)? onRetainDraft;
  final VoidCallback onDataChanged;
  @override
  State<DakFormScreen> createState() => _DakFormScreenState();
}

class _DakFormScreenState extends State<DakFormScreen> {
  final _form = GlobalKey<FormState>();
  final _fields = {
    for (final key in DakRecord.fieldLabels.keys) key: TextEditingController(),
  };
  final _notes = TextEditingController();
  final _information = TextEditingController();
  final _deadline = TextEditingController();
  final _intakeText = TextEditingController();
  Timer? _draftDebounce;
  Future<void> _pendingDraftWrite = Future.value();
  String _lastDraftSnapshot = '';
  String _draftWriteError = '';
  DakFormPersistence get _persistence =>
      widget.persistence ?? DakFormPersistence.live;
  final _staged = <AttachmentItem>[];
  final _recovered = <String>{};
  List<DakAttachment> _existing = [];
  bool _loadingFiles = false, _filesFailed = false;
  bool get _filesBlocked => _busy || _loadingFiles || _filesFailed;
  late DakCategory _category;
  late DakStatus _status;
  late String _receivedDate;
  int? _caseId;
  String _caseLabel = '';
  DateTime? _reminder;
  bool _busy = false, _dirty = false, _allowPop = false, _cancelOcr = false;
  bool _committed = false, _choosingText = false, _leaving = false;
  String _progress = '';
  String _sourceText = '';
  String _typedLearningSource = '';
  Map<String, String> _typedLearningBaseline = const {};
  Set<String> _typedAssigned = const {};
  int _categoryRevision = 0;
  String? _subjectType;
  List<String> get _activeFields => _category.fieldsForSubject(_fields['subject']!.text);

  @override
  void initState() {
    super.initState();
    final record = widget.record;
    _category = record?.category ?? DakCategory.other;
    _status = record?.status ?? DakStatus.received;
    _receivedDate = record?.receivedDate ?? AppConstants.todayYmd();
    _caseId = record == null ? widget.initialCaseId : record.caseId;
    _caseLabel = _caseId == null ? '' : 'जुड़ा केस #$_caseId';
    _reminder = record?.reminderAtUtc;
    _sourceText = record?.sourceText ?? '';
    for (final key in _fields.keys) {
      _fields[key]!.text = record != null && record.category == DakCategory.other &&
          record.category.storageFieldKeys.contains(key)
        ? record.fields[key] ?? ''
        : record?.value(key) ?? _category.defaultFields[key] ?? '';
    }
    _deadline.text = record != null && record.value('next_date').isEmpty
        ? record.effectiveDueDate
        : '';
    _subjectType = DakRecord.letterSubjectType(_fields['subject']!.text);
    _fields['subject']!.addListener(() {
      final next = DakRecord.letterSubjectType(_fields['subject']!.text);
      if (mounted && next != _subjectType) setState(() => _subjectType = next);
    });
    _deadline.addListener(_changed);
    for (final controller in _fields.values) {
      controller.addListener(_changed);
    }
    _fields['next_date']!.addListener(() {
      if (_activeFields.contains('next_date') &&
          _fields['next_date']!.text.isNotEmpty) {
        _deadline.clear();
      }
    });
    _notes.text = record?.notes ?? '';
    _notes.addListener(_changed);
    _information.text = record?.informationText ?? '';
    _information.addListener(_changed);
    if (record?.id != null) _loadAttachments();
  }

  void _changed() {
    if (mounted && !_dirty) setState(() => _dirty = true);
    _scheduleDraft();
  }

  void _scheduleDraft() {
    if (widget.onRetainDraft == null || _committed || _busy) return;
    final snapshot = jsonEncode(_draftRecord().toMap());
    if (snapshot == _lastDraftSnapshot) return;
    _lastDraftSnapshot = snapshot;
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_retainDraft().catchError((Object _) {}));
    });
  }

  Future<void> _retainDraft() async {
    _draftDebounce?.cancel();
    final callback = widget.onRetainDraft;
    if (callback == null || _committed) return;
    final record = _draftRecord();
    final operation = _pendingDraftWrite
        .catchError((Object _) {})
        .then((_) => callback(record));
    _pendingDraftWrite = operation;
    try {
      await operation;
      if (mounted && _draftWriteError.isNotEmpty)
        setState(() => _draftWriteError = '');
    } catch (_) {
      if (mounted)
        setState(
          () => _draftWriteError =
              'ड्राफ्ट अभी सुरक्षित नहीं हुआ। जानकारी जाँचकर फिर प्रयास करें।',
        );
      rethrow;
    }
  }

  Future<void> _loadAttachments() async {
    if (_loadingFiles) return;
    setState(() {
      _loadingFiles = true;
      _filesFailed = false;
    });
    try {
      final files = await _persistence.attachments(widget.record!.id!);
      if (mounted) setState(() => _existing = files);
    } catch (_) {
      if (mounted) setState(() => _filesFailed = true);
    } finally {
      if (mounted) setState(() => _loadingFiles = false);
    }
  }

  @override
  void dispose() {
    _draftDebounce?.cancel();
    _cancelOcr = true;
    for (final field in _fields.values) {
      field.dispose();
    }
    _notes.dispose();
    _information.dispose();
    _deadline.dispose();
    _intakeText.dispose();
    super.dispose();
  }

  void _pop(bool saved) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(saved);
    });
  }

  Future<void> _leave() async {
    if (_busy || _leaving) return;
    if (_committed) {
      _pop(true);
      return;
    }
    _leaving = true;
    try {
      if (widget.onRetainDraft != null) {
        await _retainDraft();
        if (mounted) _pop(false);
        return;
      }
      if (_dirty || _staged.isNotEmpty) {
        if (!await confirmDakAction(
              context,
              title: 'बिना सुरक्षित किए लौटें?',
              message: 'इस फॉर्म में किए नए बदलाव और अभी जोड़े दस्तावेज़ हट जाएँगे। पहले से सुरक्षित डाक बनी रहेगी।',
              action: 'बदलाव छोड़ें',
            ) ||
            !mounted)
          return;
      }
      setState(() => _busy = true);
      for (final file in _staged.toList()) {
        if (!_recovered.contains(file.vaultId)) {
          await DatabaseHelper.instance.discardPendingVaultAttachment(
            file.vaultId!,
          );
          _staged.remove(file);
        }
      }
      _staged.clear();
      if (mounted) _pop(false);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        dakMessage(
          context,
          'अस्थायी दस्तावेज़ साफ़ नहीं हो पाए। पुनः प्रयास करें।',
        );
      }
    } finally {
      _leaving = false;
    }
  }

  Future<void> _categoryChanged(DakCategory value) async {
    if (value == _category) return;
    final removed = _category.storageFieldKeys.where(
      (key) =>
          key != 'next_date' &&
          (key == 'subject' || !value.fieldKeys.contains(key)) &&
          _fields[key]!.text.trim().isNotEmpty,
    ).toList();
    if (removed.isNotEmpty &&
        !await confirmDakAction(
          context,
          title: 'डाक की श्रेणी बदलें?',
          message:
              'नई श्रेणी के फॉर्म में ${removed.map((key) => DakRecord.fieldLabels[key]).join(', ')} शामिल नहीं होंगे।',
          action: 'श्रेणी बदलें',
        )) {
      if (mounted) setState(() => _categoryRevision++);
      return;
    }
    if (!mounted) return;
    if (_activeFields.contains('next_date') &&
        !value.fieldKeys.contains('next_date')) {
      final date = _fields['next_date']!.text;
      if (date.isNotEmpty) {
        _fields['next_date']!.clear();
        _deadline.text = date;
      }
    }
    // A type change is explicit. Do not revive a previous category's
    // hidden subject or person fields when switching back.
    for (final key in removed) {
      _fields[key]!.clear();
    }
    setState(() {
      _category = value;
      _dirty = true;
    });
    for (final entry in value.defaultFields.entries) {
      if (_fields[entry.key]!.text.isEmpty)
        _fields[entry.key]!.text = entry.value;
    }
  }

  Future<void> _date(String key) async {
    final current = key == 'received'
        ? _receivedDate
        : _dateController(key).text;
    final value = await pickDakDate(context, current);
    if (!mounted || value == null) return;
    setState(() {
      if (key == 'received')
        _receivedDate = value;
      else
        _dateController(key).text = value;
      _dirty = true;
    });
  }

  Future<void> _pickReminder() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final previous = _reminder?.toLocal();
    final date = await showDatePicker(
      context: context,
      initialDate: previous != null && !previous.isBefore(today)
          ? previous
          : today,
      firstDate: today,
      lastDate: DateTime(2100, 12, 31),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: _reminder == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay.fromDateTime(_reminder!.toLocal()),
    );
    if (!mounted || time == null) return;
    final when = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).toUtc();
    if (!when.isAfter(DateTime.now().toUtc())) {
      dakMessage(context, 'रिमाइंडर का समय भविष्य में चुनें।');
      return;
    }
    try {
      final granted = await NotificationHelper.requestNotificationPermission();
      if (!mounted) return;
      if (!granted) {
        dakMessage(
          context,
          'सूचना की अनुमति नहीं मिली। फोन सेटिंग्स में अनुमति देकर दोबारा चुनें।',
        );
        return;
      }
      setState(() {
        _reminder = when;
        _dirty = true;
      });
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'रिमाइंडर अनुमति नहीं जाँची जा सकी। डाक बिना रिमाइंडर सुरक्षित कर सकते हैं।',
        );
    }
  }

  Future<void> _suggestCourt() async {
    if (_busy || !_activeFields.contains('court_name')) return;
    try {
      final courts = await DakRepository.instance.courtSuggestions();
      if (!mounted) return;
      final ranked = DakCourtMatch.suggestions(_fields['court_name']!.text, courts);
      if (ranked.isEmpty) {
        dakMessage(context, 'अभी पुराने मुकदमों में न्यायालय का नाम नहीं मिला।');
        return;
      }
      final chosen = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('पहले से दर्ज न्यायालय चुनें'),
          children: [
            for (final name in ranked)
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, name),
                child: Text(name)),
          ],
        ),
      );
      if (!mounted || chosen == null || !_activeFields.contains('court_name')) return;
      final old = _fields['court_name']!.text;
      if (old.trim().isNotEmpty && old.trim() != chosen &&
          DakLearning.validCourtPair(old, chosen)) {
        // The explicit court choice already confirms an equivalent spelling.
        // Learning is always active; no additional enable/remember dialog.
        await DakAutoLearning.confirmedCourt(_category, old, chosen, store: widget.learningStore);
      }
      if (mounted && _activeFields.contains('court_name')) _fields['court_name']!.text = chosen;
    } catch (_) {
      if (mounted) dakMessage(context, 'न्यायालय के सुझाव नहीं मिले। स्वयं लिख सकते हैं।');
    }
  }

  /// Names and addresses are suggested only from the explicitly linked case.
  /// Never copy unrelated persons or alter the main case.
  Future<void> _suggestLinkedField(String key) async {
    final id = _caseId;
    if (_busy || id == null || !_activeFields.contains(key)) return;
    final category = _category;
    try {
      final db = DatabaseHelper.instance;
      final item = await db.getCaseById(id);
      if (!mounted || _caseId != id || _category != category) return;
      if (item == null || item.archivedAtUtc != null || item.deletedAtUtc != null) {
        dakMessage(context, 'जुड़ा सक्रिय मुकदमा उपलब्ध नहीं है।');
        return;
      }
      final values = <String>{};
      switch (key) {
        case 'case_no': values.add(item.mukadmaNo); break;
        case 'crime_no': values.add(DakIdentity.caseCrime(item)); break;
        case 'sections': values.add(item.sections); break;
        case 'parties': values.add(item.parties); break;
        case 'accused_name':
          values.addAll((await db.getAccused(id)).map((p) => p.details.combined(p.name)));
          break;
        case 'recipient_name':
          if (category == DakCategory.witnessSummons) {
            values.addAll((await db.getWitnesses(id)).where((p) => !p.isArchived)
                .map((p) => p.details.combined(p.name)));
          }
          break;
        case 'father_name':
        case 'address':
          if (category == DakCategory.witnessSummons) {
            final name = DakIdentity.text(_fields['recipient_name']!.text);
            final witnesses = (await db.getWitnesses(id)).where((p) =>
              !p.isArchived && name.isNotEmpty && DakIdentity.text(p.name) == name).toList();
            if (witnesses.length == 1) {
              final details = witnesses.single.details;
              if (key == 'father_name') {
                final relation = details.relationship.trim().toLowerCase();
                if (const {'पिता','father','पुत्र','पुत्री','s/o','d/o'}.contains(relation))
                  values.add(details.relativeName);
              } else {
                values.add([details.residence,
                  if (details.policeStation.isNotEmpty) 'थाना ${details.policeStation}',
                  if (details.district.isNotEmpty) 'जनपद ${details.district}']
                  .where((v) => v.trim().isNotEmpty).join(', '));
              }
            }
          }
          break;
        default: break;
      }
      if (DakRecord.personFieldKeys.contains(key)) {
        values.addAll(await DakRepository.instance.priorRoleSuggestions(_draftRecord(), key));
      }
      if (!mounted || _caseId != id || _category != category ||
          !_activeFields.contains(key)) return;
      final options = values.where((v) => v.trim().isNotEmpty && v.length <= 2000).toList();
      if (options.isEmpty) {
        dakMessage(context,'जुड़े मुकदमे में इस जानकारी का स्पष्ट सुझाव नहीं है। मूल से स्वयं भरें।');
        return;
      }
      final selected = await showDialog<String>(context:context, builder:(ctx) => SimpleDialog(
        title: Text('जुड़े मुकदमे से ${DakRecord.fieldLabels[key]} चुनें'),
        children: [
          Padding(padding:const EdgeInsets.all(12),
            child:Text('${item.mukadmaNo} • थाना ${item.thana}\nमूल डाक से मिलान करें।')),
          for(final option in options)
            SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,option), child:Text(option)),
        ],
      ));
      if (!mounted || selected == null || _caseId != id || _category != category) return;
      final old = _reviewCurrentField(key);
      if (old.isNotEmpty && old != selected &&
          !await confirmDakAction(context,title:'मौजूदा मान बदलें?',
            message:'पहले: $old\nसुझाव: $selected',action:'बदलें')) return;
      if (mounted && _caseId == id && _category == category &&
          _activeFields.contains(key)) _applyReviewedField(key, selected);
    } catch (_) {
      if(mounted) dakMessage(context,'मुकदमे के सुझाव नहीं मिले। डाक स्वयं भर सकते हैं।');
    }
  }

  bool _canSuggestLinked(String key) => _caseId != null &&
    _activeFields.contains(key) &&
    (const {'case_no','crime_no','sections','parties','accused_name'}.contains(key) ||
      DakRecord.personFieldKeys.contains(key));

  Future<void> _fillFromCase() async {
    if (_busy || _committed || _category == DakCategory.application1734) return;
    final current = _draftRecord();
    setState(() => _busy = true);
    try {
      final db = DatabaseHelper.instance;
      CaseModel? item;
      if (current.caseId != null) {
        item = await db.getCaseById(current.caseId!);
      } else {
        if (current.value('crime_no').isEmpty && current.value('case_no').isEmpty) {
          dakMessage(context, 'पहले मुकदमा/अपराध संख्या भरें या मुकदमा लिंक करें।');
          return;
        }
        item = DakIdentity.uniqueCase(current,
          await db.getFilteredCases(smartSearch: true));
      }
      if (!mounted) return;
      if (item == null || item.id == null ||
          item.archivedAtUtc != null || item.deletedAtUtc != null) {
        dakMessage(context, 'एक स्पष्ट सक्रिय मुकदमा नहीं मिला। मुकदमा चुनकर लिंक करें।');
        return;
      }
      final matched = item;
      final values = DakIdentity.linkedFill(current.copyWith(caseId: matched.id), matched);
      if (values.isEmpty) {
        dakMessage(context, 'सुरक्षित रूप से भरने योग्य खाली कॉलम नहीं मिले। मूल जानकारी जाँचें।');
        return;
      }
      final selected = await showDialog<Set<String>>(context: context,
        builder: (ctx) {
          final chosen = values.keys.toSet();
          return StatefulBuilder(builder: (ctx, update) => AlertDialog(
            scrollable: true,
            title: const Text('पुराने मुकदमे से खाली कॉलम भरें'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${matched.mukadmaNo} • ${matched.courtName} • थाना ${matched.thana}'),
              const Text('केवल चुने हुए खाली कॉलम भरेंगे; नई पेशी और नाम नहीं बदलेंगे।'),
              for (final entry in values.entries)
                CheckboxListTile(contentPadding: EdgeInsets.zero,
                  value: chosen.contains(entry.key),
                  title: Text(DakRecord.fieldLabels[entry.key]!),
                  subtitle: Text(entry.value),
                  onChanged: (yes) => update(() {
                    if (yes == true) { chosen.add(entry.key); }
                    else { chosen.remove(entry.key); }
                  })),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
              FilledButton(onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, chosen),
                child: const Text('लिंक करें और भरें')),
            ],
          ));
        });
      if (!mounted || selected == null || _category != current.category ||
          _caseId != current.caseId) return;
      setState(() {
        _caseId = matched.id;
        _caseLabel = '${matched.mukadmaNo} • ${matched.parties}';
        _dirty = true;
      });
      for (final key in selected) {
        if (_activeFields.contains(key) && _fields[key]!.text.trim().isEmpty)
          _fields[key]!.text = values[key]!;
      }
    } catch (_) {
      if (mounted) dakMessage(context, 'मुकदमे का मिलान पूरा नहीं हुआ। स्वयं भर सकते हैं।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickCase() async {
    final result = await Navigator.of(context).push<CaseModel>(
      MaterialPageRoute(builder: (_) => _DakCasePicker(dak: _draftRecord())),
    );
    if (!mounted || result == null) return;
    setState(() {
      _caseId = result.id;
      _caseLabel = '${result.mukadmaNo} • ${result.parties}'
        '${result.thana.isEmpty ? '' : ' • थाना ${result.thana}'}';
      _dirty = true;
    });
  }

  Future<void> _attach({bool camera = false}) async {
    if (_filesBlocked || _committed) return;
    if (_staged.length + _existing.length >= 20) {
      dakMessage(context, 'एक डाक में अधिकतम 20 दस्तावेज़ जोड़ें।');
      return;
    }
    setState(() => _busy = true);
    try {
      final files = <({String path, String name})>[];
      if (camera) {
        final photo = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 100,
        );
        if (photo != null)
          files.add((path: photo.path, name: p.basename(photo.path)));
      } else {
        final selection = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
          allowMultiple: true,
          withData: false,
        );
        if (selection == null) return;
        if (selection.files.length + _staged.length + _existing.length > 20)
          throw const FormatException('एक डाक में अधिकतम 20 दस्तावेज़ जोड़ें।');
        for (final file in selection.files) {
          if (file.path == null)
            throw const FormatException('चुनी फ़ाइल उपलब्ध नहीं है।');
          files.add((path: file.path!, name: p.basename(file.name)));
        }
      }
      for (final input in files) {
        final file = File(input.path);
        final length = await file.length();
        if (length == 0 || length > 20 * 1024 * 1024)
          throw const FormatException(
            'हर दस्तावेज़ का आकार 20 MB तक होना चाहिए।',
          );
        final pdf = p.extension(input.name).toLowerCase() == '.pdf';
        if (pdf) {
          final handle = await file.open();
          try {
            if (String.fromCharCodes(await handle.read(5)) != '%PDF-')
              throw const FormatException('फ़ाइल मान्य PDF नहीं है।');
          } finally {
            await handle.close();
          }
        } else {
          final handle = await file.open();
          try {
            final header = await handle.read(12);
            final jpeg =
                header.length >= 3 &&
                header[0] == 0xff &&
                header[1] == 0xd8 &&
                header[2] == 0xff;
            final png =
                header.length >= 8 &&
                header.take(8).join(',') == '137,80,78,71,13,10,26,10';
            final webp =
                header.length >= 12 &&
                String.fromCharCodes(header.take(4)) == 'RIFF' &&
                String.fromCharCodes(header.sublist(8, 12)) == 'WEBP';
            if (!jpeg && !png && !webp)
              throw const FormatException(
                'फ़ाइल मान्य JPG, PNG या WebP चित्र नहीं है।',
              );
          } finally {
            await handle.close();
          }
        }
        final staged = await DatabaseHelper.instance.stageVaultAttachment(
          sourcePath: input.path,
          fileName: input.name,
          fileType: pdf ? 'pdf' : 'image',
        );
        if (!mounted) {
          await DatabaseHelper.instance.discardPendingVaultAttachment(
            staged.vaultId!,
          );
          return;
        }
        setState(() {
          _staged.add(staged);
          _dirty = true;
        });
      }
    } on FormatException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } on StateError catch (error) {
      if (mounted)
        dakMessage(context, '${error.message} जानकारी इसी फॉर्म में है।');
    } on ArgumentError catch (error) {
      if (mounted) dakMessage(context, '${error.message}');
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'कुछ दस्तावेज़ नहीं जुड़े। नीचे जुड़ी फ़ाइलें जाँचें और शेष दोबारा चुनें।',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _discardFile(AttachmentItem file) async {
    if (_busy || _committed) return;
    setState(() => _busy = true);
    try {
      final confirmed = await confirmDakAction(
        context,
        title: 'दस्तावेज़ हटाएँ?',
        message: _recovered.contains(file.vaultId)
            ? '${file.fileName} इस फॉर्म से हटेगा। इसे बाद में वापस जोड़ सकते हैं।'
            : '${file.fileName} की अस्थायी प्रति इस फॉर्म से हट जाएगी।',
        action: 'हटाएँ',
      );
      if (!mounted || !confirmed) return;
      if (!_recovered.contains(file.vaultId)) {
        await DatabaseHelper.instance.discardPendingVaultAttachment(
          file.vaultId!,
        );
      }
      if (mounted)
        setState(() {
          _staged.remove(file);
          _dirty = true;
        });
    } catch (_) {
      if (mounted) dakMessage(context, 'दस्तावेज़ नहीं हट सका।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renameStaged(AttachmentItem file) async {
    final name = await renameDakAttachment(context, file.fileName);
    if (!mounted || name == null) return;
    setState(() => _busy = true);
    try {
      await DatabaseHelper.instance.renameStagedVaultAttachment(
        file.vaultId!,
        name,
      );
      if (mounted)
        setState(() {
          final index = _staged.indexOf(file);
          if (index >= 0)
            _staged[index] = AttachmentItem(
              caseId: 0,
              fileName: name,
              filePath: file.filePath,
              fileType: file.fileType,
              storageKind: 'vault',
              vaultId: file.vaultId,
            );
        });
    } catch (_) {
      if (mounted) dakMessage(context, 'दस्तावेज़ का नाम नहीं बदला।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recoverPending() async {
    if (_filesBlocked || _committed) return;
    final remaining = 20 - _existing.length - _staged.length;
    if (remaining <= 0) {
      dakMessage(context, 'एक डाक में अधिकतम 20 दस्तावेज़ जोड़ें।');
      return;
    }
    setState(() => _busy = true);
    try {
      // The external Android camera may outlive the activity. Encrypt recovered
      // files first; the operator chooses which correspondence owns them.
      var cameraRecoveryFailed = false;
      try {
        final lost = await ImagePicker().retrieveLostData();
        if (lost.exception != null) throw lost.exception!;
        for (final image in lost.files ?? <XFile>[]) {
          final source = File(image.path);
          if (!await source.exists()) continue;
          final length = await source.length();
          if (length == 0 || length > 20 * 1024 * 1024) continue;
          await DatabaseHelper.instance.stageVaultAttachment(
            sourcePath: image.path,
            fileName: p.basename(image.name),
            fileType: 'image',
          );
        }
      } catch (_) {
        cameraRecoveryFailed = true;
      }
      await DatabaseHelper.instance.reconcilePendingAttachmentFileOperations();
      final pending =
          (await DatabaseHelper.instance.getUnassignedVaultAttachments())
              .where(
                (row) =>
                    !_staged.any((file) => file.vaultId == row['vault_id']),
              )
              .toList();
      if (!mounted) return;
      if (pending.isEmpty) {
        dakMessage(
          context,
          cameraRecoveryFailed
              ? 'कैमरे की पिछली फ़ोटो नहीं पढ़ी जा सकी। कोई अधूरा सुरक्षित दस्तावेज़ नहीं मिला।'
              : 'कोई अधूरा दस्तावेज़ नहीं मिला।',
        );
        return;
      }
      final selected = <int>{};
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('अधूरे दस्तावेज़ वापस जोड़ें'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'पहले से सुरक्षित अधूरे दस्तावेज़ों में केवल इस डाक की फ़ाइलें चुनें। छोड़ी गई फ़ाइलें वापस जोड़ने के लिए उपलब्ध रहेंगी।',
                    ),
                    Text('चुने दस्तावेज़: ${selected.length} / $remaining'),
                    for (var index = 0; index < pending.length; index++)
                      CheckboxListTile(
                        value: selected.contains(index),
                        title: Text('${pending[index]['file_name']}'),
                        onChanged: (yes) => update(() {
                          if (yes == true)
                            selected.add(index);
                          else
                            selected.remove(index);
                        }),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('अभी नहीं'),
              ),
              FilledButton(
                onPressed:
                    selected.isEmpty ||
                        selected.length + _staged.length + _existing.length > 20
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: const Text('इस डाक में जोड़ें'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || accepted != true) return;
      setState(() {
        for (final index in selected) {
          final row = pending[index];
          final id = row['vault_id'] as String;
          _staged.add(
            AttachmentItem(
              caseId: 0,
              fileName: row['file_name'] as String,
              filePath: row['file_path'] as String,
              fileType: row['file_type'] as String,
              storageKind: 'vault',
              vaultId: id,
            ),
          );
          _recovered.add(id);
        }
        _dirty = true;
      });
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'अधूरे दस्तावेज़ पढ़े नहीं जा सके। सुरक्षित फ़ाइलें रखी गई हैं; दोबारा प्रयास करें।',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan(String path, String name, String type, {
    List<int>? fixedPages, bool useCloud = false,
  }) async {
    if (_busy || _committed) return;
    setState(() {
      _busy = true;
      _cancelOcr = false;
      _progress = useCloud ? 'Cloud OCR की तैयारी…' : 'फोन पर OCR की तैयारी…';
    });
    VaultPreviewFile? preview;
    try {
      preview = await AttachmentVaultService.instance.createPreview(
        vaultPath: path,
        originalFileName: name,
      );
      final selectedPages = type == 'pdf'
          ? (fixedPages ?? await _selectPdfPages(preview.file))
          : null;
      if (!mounted || (type == 'pdf' && selectedPages == null) || _cancelOcr)
        return;
      final mode = await UnifiedOcrSettings.read(preferenceStore: widget.learningStore);
      if (!mounted || _cancelOcr) return;
      final session = await OcrSessionAccess.authorize(
        context, useCloud: useCloud, mode: mode, forDak: true,
        cancelled: () => !mounted || _cancelOcr,
        allowEmbeddedText: type == 'pdf',
        sourceDescription: type == 'pdf'
          ? 'PDF के पृष्ठ ${selectedPages!.join(', ')}' : 'इस चित्र का चुना हिस्सा',
      );
      final draft = await OcrHelper.scanFile(
        preview.file,
        cloud: session,
        selectedPages: selectedPages,
        preferEmbeddedText: !useCloud,
        keepUnreadableLocalPages: !useCloud,
        review: (bytes) => reviewOcrPhoto(context, bytes),
        onProgress: (done, total) {
          if (mounted) setState(() => _progress = 'पृष्ठ $done / $total');
        },
      );
      if (!mounted || _cancelOcr) return;
      if (!draft.hasRecognizedText && !UnifiedOcrMode.parse(draft.recognitionMode).usesCloud) {
        dakMessage(context, 'स्पष्ट पाठ नहीं मिला। मूल सुरक्षित है। फोटो क्रॉप/सीधी करके फिर पढ़ें, स्वयं भरें या अलग से Cloud OCR/AI चुनें।');
        return;
      }
      await _reviewDraft(draft);
    } on OcrScanCancelled {
      if (mounted)
        dakMessage(context, 'पहचान रद्द हुई। दस्तावेज़ सुरक्षित है।');
    } on LocalOcrException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } on CloudOcrException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } on PdfOcrException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'दस्तावेज़ की पहचान पूरी नहीं हुई। मूल फ़ाइल सुरक्षित है; दोबारा प्रयास करें या स्वयं भरें।',
        );
    } finally {
      try {
        await preview?.dispose();
      } catch (_) {
        // Startup clears any remaining preview; preserve the editable draft.
      } finally {
        if (mounted)
          setState(() {
            _busy = false;
            _progress = '';
          });
      }
    }
  }

  Future<List<int>?> _selectPdfPages(File file) async {
    final length = await file.length();
    if (length < 5 || length > PdfOcrDocument.maxFileBytes) {
      throw const PdfOcrException('PDF का आकार 20 MB तक होना चाहिए।');
    }
    await pdfrxFlutterInitialize();
    final document = await PdfDocument.openFile(file.path);
    late final int count;
    try {
      if (document.isEncrypted)
        throw const PdfOcrException(
          'पासवर्ड से सुरक्षित PDF नहीं पढ़ी जा सकती।',
        );
      count = document.pages.length;
    } finally {
      await document.dispose();
    }
    if (!mounted || count == 0) return null;
    final controller = TextEditingController(text: '1');
    final form = GlobalKey<FormState>();
    final result = await showDialog<List<int>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('डाक के पृष्ठ चुनें'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'PDF में $count पृष्ठ हैं। इस पत्र से संबंधित अधिकतम 20 पृष्ठ चुनें।',
              ),
              TextFormField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'पृष्ठ संख्या',
                  hintText: 'उदाहरण: 1-2, 5',
                ),
                validator: (value) {
                  try {
                    parseDakPages(value ?? '', pageCount: count);
                    return null;
                  } on FormatException catch (error) {
                    return error.message;
                  }
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('रद्द'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate())
                Navigator.pop(
                  ctx,
                  parseDakPages(controller.text, pageCount: count),
                );
            },
            child: const Text('चुने पृष्ठ पढ़ें'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    return result;
  }

  Future<void> _reviewDraft(OcrDraft draft) async {
    final learning = await DakLearning.load(store: widget.learningStore);
    if (!mounted) return;
    final pages = DakOcrParser.parseDraft(draft, fallbackToOther: true, learning: learning);
    if (pages.isEmpty) {
      dakMessage(context, 'पढ़ने योग्य जानकारी नहीं मिली। फॉर्म स्वयं भरें।');
      return;
    }
    DakOcrResult? page;
    if (pages.length == 1) {
      page = pages.single;
    } else {
      page = await showDialog<DakOcrResult>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('इस डाक के लिए एक पृष्ठ चुनें'),
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'एक डाक का पृष्ठ चुनें। इसी पत्र का अगला पृष्ठ बाद में फिर पढ़ सकते हैं; अलग पत्र के लिए नई डाक बनाएँ।',
              ),
            ),
            for (final item in pages)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, item),
                child: Text(
                  'पृष्ठ ${item.page} • ${item.category?.label ?? 'श्रेणी चुनना आवश्यक'}',
                ),
              ),
          ],
        ),
      );
    }
    if (!mounted || page == null) return;
    final mode = UnifiedOcrMode.parse(draft.recognitionMode);
    final aiPageIndex = draft.sourcePageNumbers.isEmpty
      ? page.page : draft.sourcePageNumbers.indexOf(page.page) + 1;
    if (mode.usesCloud &&
        (mode.allEngines || UnifiedOcrSession.needsFurtherReview(draft, forDak: true))) {
      final evidence = OcrAiEvidence.fromDraft(draft, form: PairviAiForm.dak, page: aiPageIndex);
      final images = OcrAiEvidence.images(draft, page: aiPageIndex);
      if (images.isNotEmpty || evidence.hasText) {
        if (await _requestAiDraft(images,
          initialInstruction: 'चुने पृष्ठ की डाक की श्रेणी और स्पष्ट जानकारी मूल से जाँचें।',
          ocrMode: mode, ocrEvidence: evidence)) return;
        if (!mounted || _cancelOcr) return;
      }
    }
    var selectedCategory = page.category;
    if (selectedCategory == null) {
      selectedCategory = await _chooseCategory(page.categories);
      if (!mounted || selectedCategory == null) return;
      final selectedPage = page.page;
      page = DakOcrParser.parseDraft(
        draft,
        category: selectedCategory,
        learning: learning,
      ).firstWhere((candidate) => candidate.page == selectedPage);
    }
    final pageIndex = draft.sourcePageNumbers.isEmpty
      ? page.page : draft.sourcePageNumbers.indexOf(page.page) + 1;
    await _reviewFields(
      selectedCategory,
      page.fields,
      sourceText: page.rawText,
      preview: draft.previews[pageIndex],
      evidence: page.evidence,
      warnings: [...page.warnings,
        if (page.missingReviewKeys.isNotEmpty || page.weakReviewKeys.isNotEmpty)
          'मूल से जाँचें: ' + {...page.missingReviewKeys, ...page.weakReviewKeys}.map((key) => DakRecord.fieldLabels[key] ?? key).join(', '),
        ...draft.engineNotes.take(40)],
      sourceLabels: {
        for (final key in page.fields.keys) key: 'मूल पृष्ठ ${page.page}',
      },
    );
  }

  Future<void> _readPdfText(String path, String name, {List<int>? fixedPages}) async {
    if (_busy || _committed) return;
    setState(() {
      _busy = true;
      _cancelOcr = false;
      _progress = 'PDF का पाठ पढ़ा जा रहा है…';
    });
    VaultPreviewFile? preview;
    try {
      preview = await AttachmentVaultService.instance.createPreview(
        vaultPath: path,
        originalFileName: name,
      );
      final selectedPages = fixedPages ?? await _selectPdfPages(preview.file);
      if (!mounted || selectedPages == null || _cancelOcr) return;
      final draft = await PdfOcrDocument.read(
        preview.file,
        selectedPages: selectedPages,
        onProgress: (_, __) {
          if (!mounted || _cancelOcr) throw const OcrScanCancelled();
        },
        recognizePage: (page) async => throw PdfOcrException(
          'पृष्ठ ${page.pageNumber} में पढ़ने योग्य PDF पाठ नहीं है। इस दस्तावेज़ के लिए ऑफलाइन OCR या वैकल्पिक Cloud OCR चुनें।',
        ),
      );
      if (mounted && !_cancelOcr) await _reviewDraft(draft);
    } on OcrScanCancelled {
      if (mounted)
        dakMessage(context, 'पाठ पढ़ना रद्द हुआ। दस्तावेज़ सुरक्षित है।');
    } on PdfOcrException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'PDF पाठ नहीं पढ़ा जा सका। ऑफलाइन OCR या स्वयं भरने का विकल्प चुनें।',
        );
    } finally {
      try {
        await preview?.dispose();
      } catch (_) {
        // Startup retries cleanup; the draft remains editable.
      } finally {
        if (mounted)
          setState(() {
            _busy = false;
            _progress = '';
          });
      }
    }
  }

  Future<void> _pasteText() async {
    if (_busy || _choosingText || _committed) return;
    _choosingText = true;
    try {
      final controller = TextEditingController();
      final text = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('दस्तावेज़ का पाठ पढ़ें'),
          content: SizedBox(
            width: 560,
            child: TextField(
              controller: controller,
              maxLength: 30000,
              minLines: 6,
              maxLines: 12,
              decoration: const InputDecoration(
                labelText: 'एक ही डाक का पाठ यहाँ चिपकाएँ',
                helperText: 'यह पाठ इंटरनेट पर नहीं भेजा जाएगा।',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('जानकारी पढ़ें'),
            ),
          ],
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
      if (!mounted || text == null || text.trim().isEmpty) return;
      if (text.length > 30000) {
        dakMessage(context, 'एक बार में 30,000 अक्षर तक पाठ चुनें।');
        return;
      }
      setState(() => _busy = true);
      try {
        final learning = await DakLearning.load(store: widget.learningStore);
        if (!mounted) return;
        final letters = DakIntakeService.fromText(text, learning: learning);
        if (letters.isEmpty) return;
        final selected = letters.length == 1 ? letters.single :
            await showDialog<DakIntakeCandidate>(
              context: context,
              builder: (ctx) => SimpleDialog(
                title: const Text('इस फॉर्म के लिए एक डाक चुनें'),
                children: [
                  for (var i = 0; i < letters.length; i++)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, letters[i]),
                      child: Text('${i + 1}. ${DakRecord(
                        receivedDate: '', category: letters[i].category,
                        fields: letters[i].fields,
                      ).letterTypeLabel}'),
                    ),
                ],
              ),
            );
        if (!mounted || selected == null) return;
        if (selected.requiresDocumentSplit) {
          dakMessage(context, 'एक से अधिक पत्र या अस्पष्ट श्रेणी मिली। एक पत्र का पाठ अलग करके फिर जाँचें।');
          return;
        }
        await _reviewFields(
          selected.category,
          selected.fields,
          sourceText: selected.originalText,
          typedPaste: true,
          evidence: selected.evidence,
          reviewOnly: {
            if (selected.category == DakCategory.other &&
                DakRecord.letterSubjectType(selected.fields['subject'] ?? '') == null &&
                !RegExp(r'(?:^|[|\t\s])(?:विषय|subject)\s*[:：=|\t]',
                    caseSensitive: false).hasMatch(selected.evidence['subject'] ?? ''))
              'subject',
          },
          warnings: [
            ...selected.warnings,
            if (selected.unmappedFields.isNotEmpty)
              'कुछ अतिरिक्त जानकारी मूल पाठ में है; उसे स्वतः नहीं भरा गया।',
          ],
        );
      } catch (_) {
        if (mounted)
          dakMessage(
            context,
            'पाठ की जानकारी नहीं पढ़ी जा सकी। स्वयं भर सकते हैं।',
          );
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } finally {
      _choosingText = false;
    }
  }

  Future<DakCategory?> _chooseCategory(List<DakCategory> suggestions) =>
      showDialog<DakCategory>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('डाक की श्रेणी चुनें'),
          children: [
            for (final category in [
              ...suggestions,
              ...DakCategory.values.where((c) => !suggestions.contains(c)),
            ])
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, category),
                child: Text(category.label),
              ),
          ],
        ),
      );

  String _reviewCurrentField(String key) {
    final record = _draftRecord();
    if (record.personIdentityKeys.contains(key)) return record.personIdentity(key);
    final value = _fields[key]!.text;
    return key == 'next_date' && value.isEmpty ? _deadline.text : value;
  }

  void _applyReviewedField(String key, String value) {
    final record = _draftRecord();
    if (!record.personIdentityKeys.contains(key)) {
      _fields[key]!.text = value;
      return;
    }
    final old = record.personIdentity(key);
    // A source that only repeats a verified name must not replace that
    // person's more complete existing details.
    if (DakPersonIdentity.isBareNameOf(value, old)) return;
    for (final entry in DakPersonEdit.editIdentity(record, key, value).entries) {
      _fields[entry.key]!.text = entry.value;
    }
  }

  Future<void> _reviewFields(
    DakCategory category,
    Map<String, String> values, {
    Map<String, String> evidence = const {},
    List<String> warnings = const [],
    Map<String, String> sourceLabels = const {},
    Set<String> reviewOnly = const {},
    String sourceText = '',
    bool typedPaste = false,
    OcrPagePreview? preview,
  }) async {
    final subject = values['subject'] ?? (_category == category ? _fields['subject']!.text : '');
    final proposed = {
      for (final entry in values.entries)
        if (category.fieldsForSubject(subject).contains(entry.key)) entry.key: entry.value,
    };
    // Accepting a hearing date clears the common deadline. Show both kinds
    // of existing dates and require an explicit choice before replacing one.
    String previous(String key) => _reviewCurrentField(key);

    bool ownerConflicts(String key) {
      final owner = category.personLegacyOwner(key, subject);
      if (owner == null || category != _category) return false;
      final prior = previous(owner).trim();
      final incoming = proposed[owner]?.trim() ?? '';
      if (prior.isEmpty || incoming.isEmpty || prior == incoming) return false;
      return !DakPersonIdentity.isBareNameOf(prior, incoming) &&
          !DakPersonIdentity.isBareNameOf(incoming, prior);
    }

    final selected = {
      for (final key in proposed.keys)
        if (!reviewOnly.contains(key) && previous(key).trim().isEmpty &&
            !ownerConflicts(key)) key,
    };
    final assigned = <String>{};
    final aiInstruction = PairviAiDispatch.ocrReviewInstruction(sourceText);
    String? confirmed;
    do {
    confirmed = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('पहचानी जानकारी जाँचें'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('श्रेणी: ${category.label}'),
                  for (final label in sourceLabels.values.toSet())
                    Text('स्रोत: $label'),
                  const Text(
                    'केवल सही जानकारी चुनें। यह अभी फॉर्म में भरेगी; सुरक्षित करने से पहले बदल सकते हैं।',
                  ),
                  if (sourceText.isNotEmpty || preview != null)
                    DakSourceSelection(category: category, subject: subject, text: sourceText,
                      typedPaste: typedPaste, learningStore: widget.learningStore,
                      preview: preview, onAssign: (key, value) async {
                        update(() {
                          proposed[key] = value;
                          selected.add(key);
                          assigned.add(key);
                        });
                        return true;
                      }),
                  for (final warning in warnings)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(warning),
                    ),
                  if (proposed.isEmpty)
                    const Text(
                      'इस पृष्ठ से स्पष्ट कॉलम नहीं मिले। फॉर्म में जानकारी स्वयं भर सकते हैं।',
                    ),
                  for (final entry in proposed.entries)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: selected.contains(entry.key),
                      onChanged: (yes) => update(() {
                        if (yes == true)
                          selected.add(entry.key);
                        else
                          selected.remove(entry.key);
                      }),
                      title: Text(
                        '${DakRecord.fieldLabels[entry.key]}: ${entry.value}',
                      ),
                      subtitle: Text(
                        '${previous(entry.key).isEmpty ? '' : 'पहले: ${previous(entry.key)}\n'}'
                        '${evidence[entry.key] == null ? '' : 'स्रोत: ${evidence[entry.key]}'}',
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
            if (aiInstruction != null)
              TextButton(key: const ValueKey('dak-ocr-ai-review'),
                onPressed: () => Navigator.pop(ctx, 'ai'), child: const Text('AI से पाठ जाँचें')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'apply'), child: const Text('फॉर्म में भरें')),
          ],
        ),
      ),
    );
    if (confirmed == 'ai' && mounted && aiInstruction != null) {
      if (await _requestAiDraft(const [], initialInstruction: aiInstruction)) return;
    }
    } while (mounted && confirmed == 'ai');
    if (!mounted || confirmed != 'apply') return;
    // A reviewed page can establish only its category when its text is
    // unreadable. Applying Other must not depend on an extracted field.
    if (selected.isEmpty && category == _category && !typedPaste) return;
    final incoming = sourceText.trim();
    final nextSource = incoming.isEmpty || _sourceText.contains(incoming)
        ? _sourceText
        : _sourceText.isEmpty ? sourceText : '$_sourceText\n\n$sourceText';
    if (nextSource.length > DakRecord.maxSourceTextLength) {
      dakMessage(context, 'मूल पाठ की सीमा पूरी है। अलग डाक बनाकर नया पत्र सुरक्षित करें।');
      return;
    }
    await _categoryChanged(category);
    if (!mounted || _category != category) return;
    // The subject defines the allowed fields. Apply it first if approved;
    // unchecked or incompatible subtype fields never enter the draft.
    if (selected.contains('subject') && _activeFields.contains('subject')) {
      _fields['subject']!.text = proposed['subject']!;
    }
    final roleKeys = _category.personIdentityLabels(_fields['subject']!.text).keys;
    // Apply selected whole identities before any explicitly reviewed legacy
    // component so an older component cannot overwrite a newly reviewed one.
    for (final key in [...selected.where(roleKeys.contains), ...selected.where((key) => !roleKeys.contains(key))]) {
      if (key != 'subject' && _activeFields.contains(key)) {
        _applyReviewedField(key, proposed[key]!);
      }
    }
    _sourceText = nextSource;
    _typedLearningSource = typedPaste ? sourceText : '';
    _typedLearningBaseline = typedPaste ? _draftRecord().fields : const {};
    _typedAssigned = typedPaste ? assigned.intersection(selected) : const {};
    setState(() => _dirty = true);
  }

  Future<bool> _requestAiDraft(
    List<PairviAiAttachment> initialAttachments, {
    String initialInstruction = '',
    UnifiedOcrMode? ocrMode, OcrAiEvidence? ocrEvidence,
  }) async {
    if (initialInstruction.isEmpty && widget.record?.id == null && !widget.draftReview) {
      await _openIntake(attachments: initialAttachments);
      return true;
    }
    final result = await requestPairviFormDraft(
      context,
      form: PairviAiForm.dak,
      initialAttachments: initialAttachments,
      initialInstruction: initialInstruction,
      preferAiReview: initialInstruction.isNotEmpty,
      ocrMode: ocrMode, ocrEvidence: ocrEvidence,
      sendInitialInstruction: ocrEvidence != null,
      currentValues: {
        for (final key in _activeFields) key: _fields[key]!.text,
        'dak_category': _category.name,
      },
      allowedFields: {...DakRecord.fieldLabels.keys, 'dak_category'},
    );
    if (!mounted || result == null) return false;
    final values = {
      for (final field in result.selected.fields) field.key: field.value,
    };
    var category = _category;
    // The original evidenced category scopes values even if its checkbox was
    // not selected in the shared AI review. A category change still needs the
    // local form confirmation below.
    final categoryName =
        values.remove('dak_category') ??
        (result.original.value('dak_category').isEmpty
            ? null
            : result.original.value('dak_category'));
    if (categoryName != null)
      category =
          DakCategory.values.where((c) => c.name == categoryName).firstOrNull ??
          DakCategory.other;
    await _reviewFields(
      category,
      values,
      evidence: {
        for (final field in result.selected.fields) field.key: field.evidence,
      },
      sourceLabels: {
        for (final field in result.selected.fields)
          if (result.sourceLabels.containsKey(field.page))
            field.key: result.sourceLabels[field.page]!,
      },
    );
    return true;
  }

  Future<void> _ai() async {
    if (_busy || _committed) return;
    setState(() => _busy = true);
    try {
      await _requestAiDraft(const []);
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'AI जानकारी लागू नहीं हुई। फॉर्म में बदलाव सुरक्षित नहीं किए गए।',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openIntake({
    List<PairviAiAttachment> attachments = const [],
    String? sourceAction,
    bool parseText = false,
  }) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DakIntakeScreen(
          learningStore: widget.learningStore,
          onDataChanged: widget.onDataChanged,
          initialText: _intakeText.text,
          initialAttachments: attachments,
          initialSourceAction: sourceAction,
          parseInitialText: parseText,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true &&
        !_dirty &&
        _staged.isEmpty &&
        widget.record?.id == null)
      _pop(true);
  }

  Future<void> _aiFromAttachment(String path, String name, String type, {List<int>? fixedPages}) async {
    if (_busy || _committed) return;
    setState(() {
      _busy = true;
      _cancelOcr = false;
      _progress = 'चुने दस्तावेज़ की तैयारी…';
    });
    VaultPreviewFile? preview;
    try {
      preview = await AttachmentVaultService.instance.createPreview(
        vaultPath: path,
        originalFileName: name,
      );
      if (!mounted || _cancelOcr) return;
      final PairviAiAttachment prepared;
      if (type == 'pdf') {
        final pages = fixedPages ?? await _selectPdfPages(preview.file);
        if (!mounted || pages == null || pages.isEmpty || _cancelOcr) return;
        prepared = await PairviAiScanUpload.pdfSubset(
          name: name,
          file: preview.file,
          selectedPages: pages,
          isCancelled: () => !mounted || _cancelOcr,
        );
      } else {
        final length = await preview.file.length();
        if (length == 0 || length > 20 * 1024 * 1024) {
          throw const PairviAiException('चित्र का आकार 20 MB तक होना चाहिए।');
        }
        final selected = await reviewOcrPhoto(
          context,
          await preview.file.readAsBytes(),
        );
        if (!mounted || selected == null || _cancelOcr) return;
        prepared = await PairviAiScanUpload.photo(
          name: name,
          selectedPng: selected,
        );
      }
      if (!mounted || _cancelOcr) return;
      // Only the bounded, explicitly selected copy enters the existing AI
      // composer. It still requires its normal per-request upload consent.
      await preview.dispose();
      preview = null;
      if (!mounted || _cancelOcr) return;
      setState(() => _progress = '');
      await _requestAiDraft([prepared]);
    } on PairviAiException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } on PdfOcrException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } on OcrScanCancelled {
      if (mounted)
        dakMessage(
          context,
          'दस्तावेज़ तैयार करना रद्द हुआ। मूल फ़ाइल सुरक्षित है।',
        );
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'दस्तावेज़ AI के लिए तैयार नहीं हुआ। कम पृष्ठ चुनकर दोबारा प्रयास करें।',
        );
    } finally {
      try {
        await preview?.dispose();
      } catch (_) {
        // Startup retries preview cleanup; the encrypted original is retained.
      } finally {
        if (mounted)
          setState(() {
            _busy = false;
            _progress = '';
          });
      }
    }
  }

  DakRecord _draftRecord() {
    final original = widget.record;
    final values = {
      if (_category == DakCategory.application1734 &&
          original != null && original.category == DakCategory.application1734)
        for (final key in DakRecord.retired1734Fields)
          if (original.fields.containsKey(key)) key: original.fields[key]!,
      if (_category == DakCategory.other &&
          (original?.category == DakCategory.other || original == null))
        for (final key in _category.storageFieldKeys)
          if (!_activeFields.contains(key) && _fields[key]!.text.trim().isNotEmpty)
            key: _fields[key]!.text.trim(),
      for (final key in _activeFields)
        if (_fields[key]!.text.trim().isNotEmpty)
          key: _fields[key]!.text.trim(),
    };
    return DakRecord(
      id: original?.id,
      serialNumber: original?.serialNumber ?? '',
      receivedDate: _receivedDate,
      category: _category,
      status: _status,
      fields: values,
      dueDate:
          _activeFields.contains('next_date') &&
              _fields['next_date']!.text.trim().isNotEmpty
          ? _fields['next_date']!.text.trim()
          : _deadline.text.trim(),
      caseId: _caseId,
      notes: _notes.text.trim(),
      informationText: _information.text,
      sourceText: _sourceText,
      reminderAtUtc: _status.isOpen ? _reminder : null,
      createdAt: original?.createdAt ?? '',
      updatedAt: original?.updatedAt ?? '',
    );
  }

  Future<void> _prepareInformation() async {
    if (_busy || _committed || _choosingText) return;
    setState(() => _busy = true);
    try {
      final text = await GdSentenceTemplates.prepare(_draftRecord(), store: widget.learningStore);
      if (!mounted) return;
      if (text.isEmpty) {
        dakMessage(context, 'सूचना तैयार करने के लिए डाक की जानकारी भरें।');
        return;
      }
      if (text == _information.text) return;
      if (_information.text.trim().isNotEmpty &&
          !await confirmDakAction(
            context,
            title: 'सूचना का पाठ बदलें?',
            message: 'पहले से लिखी सूचना की जगह वर्तमान फ़ील्ड से तैयार पाठ आएगा। अपने जोड़े हुए नाम, पते और विवरण पहले जाँच लें।',
            action: 'नया पाठ भरें',
          ))
        return;
      if (mounted) _information.text = text;
    } on FormatException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || _choosingText || _committed || _allowPop || _leaving) return;
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      _draftDebounce?.cancel();
      await _pendingDraftWrite.catchError((Object _) {});
      final record = _draftRecord();
      record.validate();
      final duplicates = await _persistence.findDuplicates(record);
      if (!mounted) return;
      if (duplicates.isNotEmpty) {
        final choice = await reviewDakDuplicates(context, duplicates,
          newLabel: 'अलग डाक के रूप में सुरक्षित करें');
        if (!mounted) return;
        if (choice.existingId != null) {
          await Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => DakDetailScreen(dakId: choice.existingId!,
              onDataChanged: widget.onDataChanged)));
          return;
        }
        if (!choice.saveNew) return;
      }
      if (!mounted) return;
      await _persistence.save(record, List.unmodifiable(_staged));
      _committed = true;
      if (!widget.draftReview) {
        if (_typedLearningSource.isNotEmpty) {
          await DakAutoLearning.afterTypedSave(
            record,
            source: _typedLearningSource,
            reviewedKeys: {
              ..._typedAssigned,
              for (final key in record.activeFieldKeys)
                if (record.value(key) != (_typedLearningBaseline[key] ?? '')) key,
            },
            store: widget.learningStore,
          );
        } else {
          await DakAutoLearning.afterSave(record, store: widget.learningStore);
        }
      }
      _staged.clear();
      _recovered.clear();
      try {
        widget.onDataChanged();
      } catch (_) {
        if (mounted)
          dakMessage(
            context,
            'डाक सुरक्षित है। सूची ताज़ा करने के लिए उसे दोबारा खोलें।',
          );
      }
      try {
        await _persistence.reconcileReminders();
      } catch (_) {
        if (mounted)
          dakMessage(
            context,
            'डाक सुरक्षित है; रिमाइंडर की स्थिति ऐप दोबारा खोलकर जाँचें।',
          );
      }
      if (mounted) _pop(true);
    } on FormatException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } on StateError catch (error) {
      if (mounted)
        dakMessage(context, '${error.message} जानकारी इसी फॉर्म में है।');
    } on ArgumentError catch (error) {
      if (mounted) dakMessage(context, '${error.message}');
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'डाक सुरक्षित नहीं हुई। जानकारी यहीं है। पुराने बदलाव होने पर फॉर्म दोबारा खोलें।',
        );
    } finally {
      if (mounted && !_allowPop) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dirty) _scheduleDraft();
    return PopScope<bool>(
      canPop: _allowPop,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.draftReview
                ? 'डाक ड्राफ्ट की जाँच'
                : widget.record?.id == null
                ? 'नई डाक'
                : 'डाक बदलें',
          ),
        ),
        body: Form(
          key: _form,
          child: ListView(
            key: const ValueKey('dak-form'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.draftReview)
                for (final source in widget.originalSources)
                  Card(child: Column(children: [
                    ListTile(
                      leading: Icon(source.fileType == 'pdf' ? Icons.picture_as_pdf : Icons.image),
                      title: Text(source.name, overflow: TextOverflow.ellipsis),
                      subtitle: Text(source.fileType == 'pdf'
                        ? 'इस डाक के मूल पृष्ठ: ${(widget.originalSourcePages[source.id] ?? const <int>[]).join(', ')}'
                        : 'मूल दस्तावेज़'),
                      onTap: _busy ? null : () => showDakAttachment(context,
                        filePath: source.filePath, fileName: source.name, fileType: source.fileType),
                    ),
                    Wrap(spacing: 6, children: [
                      if (source.fileType == 'pdf' && source.localPagesFor(
                        widget.originalSourcePages[source.id] ?? const []).isNotEmpty)
                        TextButton(onPressed: _busy ? null : () => _readPdfText(
                          source.filePath, source.name, fixedPages: source.localPagesFor(
                            widget.originalSourcePages[source.id] ?? const [])),
                          child: const Text('इस डाक का स्थानीय पाठ पढ़ें')),
                      if (source.fileType != 'pdf' || source.localPagesFor(
                        widget.originalSourcePages[source.id] ?? const []).isNotEmpty)
                        TextButton(onPressed: _busy ? null : () => _scan(
                          source.filePath, source.name, source.fileType,
                          fixedPages: source.fileType == 'pdf' ? source.localPagesFor(
                            widget.originalSourcePages[source.id] ?? const []) : null),
                          child: const Text('साझा OCR')),
                      if (source.fileType != 'pdf' || source.localPagesFor(
                        widget.originalSourcePages[source.id] ?? const []).isNotEmpty)
                        TextButton(onPressed: _busy ? null : () => _scan(
                          source.filePath, source.name, source.fileType, useCloud: true,
                          fixedPages: source.fileType == 'pdf' ? source.localPagesFor(
                            widget.originalSourcePages[source.id] ?? const []) : null),
                          child: const Text('Cloud OCR (वैकल्पिक)')),
                      if (source.fileType != 'pdf' || source.localPagesFor(
                        widget.originalSourcePages[source.id] ?? const []).isNotEmpty)
                        TextButton(onPressed: _busy ? null : () => _aiFromAttachment(
                          source.filePath, source.name, source.fileType,
                          fixedPages: source.fileType == 'pdf' ? source.localPagesFor(
                            widget.originalSourcePages[source.id] ?? const []) : null),
                          child: const Text('AI से नई जानकारी जाँचें')),
                    ]),
                  ])),
              if (widget.draftReview && widget.originalSources.isNotEmpty)
                TextButton.icon(onPressed: _busy ? null : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const CloudOcrSettingsScreen())),
                  icon: const Icon(Icons.settings_outlined), label: const Text('OCR मॉडल / सेटिंग')),
              if (widget.draftReview && widget.originalSourceText.isNotEmpty)
                DakSourceSelection(category: _category, subject: _fields['subject']!.text, text: widget.originalSourceText,
                   typedPaste: widget.originalIsTypedPaste, learningStore: widget.learningStore,
                  onAssign: (key, value) async {
                    if (_busy || !_activeFields.contains(key)) return false;
                    final old = _reviewCurrentField(key);
                    if (old.isNotEmpty && old != value &&
                        !await confirmDakAction(context, title: 'पुराना मान बदलें?',
                          message: 'पहले: $old\nनया: $value', action: 'बदलें')) return false;
                    if (!mounted || !_activeFields.contains(key)) return false;
                    _applyReviewedField(key, value);
                    return true;
                  }),
              TextButton.icon(
                onPressed: _busy ? null : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => DakLearningScreen(category: _category))),
                icon: const Icon(Icons.tune),
                label: const Text('OCR के सीखे लेबल'),
              ),
              if (_draftWriteError.isNotEmpty) Text(_draftWriteError),
              if (!widget.draftReview && widget.record?.id == null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'डाक से अपने आप कॉलम भरें',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const ValueKey('dak-direct-text'),
                          controller: _intakeText,
                          enabled: !_busy,
                          minLines: 3,
                          maxLines: 8,
                          maxLength: 30000,
                          decoration: const InputDecoration(
                            labelText: 'डाक लिखें या चिपकाएँ',
                            hintText: 'एक या कई डाक अलग अनुच्छेद में लिखें।',
                            alignLabelWithHint: true,
                          ),
                        ),
                        DakSmartPreview(controller: _intakeText, learningStore: widget.learningStore),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: const ValueKey('dak-direct-read'),
                              onPressed: _busy
                                  ? null
                                  : () => _openIntake(parseText: true),
                              icon: const Icon(Icons.auto_awesome),
                              label: const Text('पाठ से डाक भरें'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _openIntake(sourceAction: 'pdf'),
                              icon: const Icon(Icons.picture_as_pdf),
                              label: const Text('PDF जोड़ें / OCR'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _openIntake(sourceAction: 'image'),
                              icon: const Icon(Icons.photo),
                              label: const Text('फोटो जोड़ें / पहचानें'),
                            ),
                            TextButton(
                              onPressed: _busy ? null : () => _openIntake(),
                              child: const Text('अधूरे ड्राफ्ट खोलें'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              const Text(
                'श्रेणी चुनें और पत्र में दी गई जानकारी भरें। बाकी खाने खाली छोड़ सकते हैं।',
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _fields['subject']!,
                builder: (context, value, _) => Text(
                  'मुख्य श्रेणी: ${DakRecord(receivedDate: _receivedDate, category: _category, fields: {'subject': value.text}).mainCategoryLabel}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              DropdownButtonFormField<DakCategory>(
                key: ValueKey(
                  'dak-category-${_category.name}-$_categoryRevision',
                ),
                value: _category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'पत्र का प्रकार'),
                items: [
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
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null) _categoryChanged(value);
                      },
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _date('received'),
                icon: const Icon(Icons.calendar_today),
                label: Text(
                  'प्राप्ति तिथि: ${AppConstants.formatDisplayDate(_receivedDate)}',
                ),
              ),
              if (_category == DakCategory.highCourt)
                const Text(
                  'उच्च न्यायालय की डाक का प्राप्तकर्ता न्यायालय: CJM-18।',
                ),
              if (_category == DakCategory.surrenderApplication)
                const Text(
                  'अपराध संख्या और धारा दस्तावेज़ में न हों तो खाली छोड़ें।',
                ),
              const SizedBox(height: 12),
              if (_category == DakCategory.vehicleRelease || _category == DakCategory.other)
                _letterTypeChoices(),
              for (final key in _commonFieldOrder) _smartField(key),
              _personFields(),
              if (_activeFields.contains('witness_phone')) _smartField('witness_phone'),
              if (_activeFields.contains('next_date')) _smartField('next_date'),
              if (!_activeFields.contains('next_date'))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _dateField(
                    'deadline',
                    label: 'काम की नियत तिथि (वैकल्पिक)',
                    fieldKey: 'next_date',
                  ),
                ),
              if (_activeFields.contains('next_date') &&
                  _fields['next_date']!.text.isEmpty &&
                  _deadline.text.isNotEmpty) ...[
                _dateField('deadline', label: 'पहले सुरक्षित काम की नियत तिथि'),
                const Text(
                  'यह काम की नियत तिथि है; इसे GD में पेशी की तिथि नहीं माना जाएगा। पेशी की तारीख ऊपर स्पष्ट रूप से भरें।',
                ),
              ],
              const Divider(),
              TextFormField(
                key: const ValueKey('dak-information'),
                controller: _information,
                enabled: !_busy,
                minLines: 5,
                maxLines: 16,
                maxLength: DakRecord.maxInformationLength,
                decoration: const InputDecoration(
                  labelText: 'सूचना (GD विवरण)',
                  alignLabelWithHint: true,
                  helperText: 'सभी संबंधित व्यक्तियों का पूरा विवरण लिखें। यही पाठ GD रिपोर्ट में लिया जाएगा।',
                  helperMaxLines: 3,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('dak-information-prepare'),
                  onPressed: _busy ? null : _prepareInformation,
                  icon: const Icon(Icons.article_outlined),
                  label: const Text('फ़ील्ड से तैयार करें'),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('dak-gd-template'),
                onPressed: _busy ? null : () async {
                  final saved = await showDialog<bool>(context: context,
                    builder: (_) => GdSentenceTemplateEditor(record: _draftRecord(),
                      store: widget.learningStore));
                  if (mounted && saved == true)
                    dakMessage(context, 'इस पत्र प्रकार का वाक्य सुरक्षित हुआ। फ़ील्ड से तैयार करें चुनें।');
                },
                icon: const Icon(Icons.edit_note),
                label: const Text('इस पत्र का GD वाक्य बदलें'),
              ),
              const Text(
                'फ़ील्ड या श्रेणी बदलने से लिखी हुई सूचना अपने आप नहीं बदलेगी। तैयार पाठ को मूल पत्र से मिलाकर संपादित कर सकते हैं।',
              ),
              const Divider(),
              DropdownButtonFormField<DakStatus>(
                value: _status,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'स्थिति'),
                items: [
                  for (final status in DakStatus.values)
                    DropdownMenuItem(value: status, child: Text(status.label)),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null)
                          setState(() {
                            _status = value;
                            _dirty = true;
                          });
                      },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notes,
                enabled: !_busy,
                maxLength: 5000,
                minLines: 2,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'अन्य विवरण / की गई कार्रवाई',
                ),
              ),
              const Divider(),
              Text(_caseId == null ? 'कोई मुकदमा लिंक नहीं है।' : _caseLabel),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pickCase,
                    icon: const Icon(Icons.link),
                    label: const Text('मुकदमा लिंक करें'),
                  ),
                  if (_category != DakCategory.application1734)
                    OutlinedButton.icon(
                      key: const ValueKey('dak-fill-linked-case'),
                      onPressed: _busy ? null : _fillFromCase,
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('मुकदमे से खाली कॉलम भरें'),
                    ),
                  if (_caseId != null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _caseId = null;
                              _caseLabel = '';
                              _dirty = true;
                            }),
                      child: const Text('लिंक हटाएँ'),
                    ),
                ],
              ),
              const Text(
                'लिंक से मुकदमे की पेशी या अन्य जानकारी अपने आप नहीं बदलेगी।',
              ),
              const SizedBox(height: 12),
              if (_status.isOpen) ...[
                Text(
                  _reminder == null
                      ? 'रिमाइंडर नहीं चुना गया।'
                      : 'रिमाइंडर: ${_reminder!.toLocal()}',
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _pickReminder,
                      icon: const Icon(Icons.notifications_outlined),
                      label: const Text('रिमाइंडर चुनें'),
                    ),
                    if (_reminder != null)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _reminder = null;
                                _dirty = true;
                              }),
                        child: const Text('रिमाइंडर हटाएँ'),
                      ),
                  ],
                ),
              ] else
                const Text(
                  'कार्रवाई पूर्ण या निस्तारित डाक का रिमाइंडर बंद रहेगा।',
                ),
              if (!widget.draftReview) ...[
                const Divider(),
                Text(
                  'मूल दस्तावेज़',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'फ़ोटो या PDF पहले जोड़ें। पहचान के लिए हर फ़ाइल पर OCR चुनें; फॉर्म की समीक्षा के बाद सुरक्षित करें।',
                ),
                if (_loadingFiles) const LinearProgressIndicator(),
                if (_filesFailed)
                  TextButton.icon(
                    key: const ValueKey('dak-retry-files'),
                    icon: const Icon(Icons.refresh),
                    onPressed: _busy ? null : _loadAttachments,
                    label: const Text(
                      'पुराने दस्तावेज़ नहीं खुले। दोबारा पढ़ें',
                    ),
                  ),
                if (!_loadingFiles && !_filesFailed)
                  Text(
                    'जुड़े दस्तावेज़: ${_existing.length + _staged.length} / 20',
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('dak-camera'),
                      onPressed: _filesBlocked
                          ? null
                          : () => _attach(camera: true),
                      icon: const Icon(Icons.camera_alt),
                      label: const Text('कैमरा'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('dak-attach'),
                      onPressed: _filesBlocked ? null : _attach,
                      icon: const Icon(Icons.attach_file),
                      label: const Text('फ़ोटो / PDF जोड़ें'),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => const CloudOcrSettingsScreen(),
                              ),
                            ),
                      child: const Text('OCR सेटिंग्स'),
                    ),
                    TextButton(
                      onPressed: _filesBlocked ? null : _recoverPending,
                      child: const Text('अधूरे दस्तावेज़ वापस जोड़ें'),
                    ),
                  ],
                ),
                for (final file in _existing)
                  _documentCard(file.fileName, file.filePath, file.fileType),
                for (final file in _staged)
                  _documentCard(
                    file.fileName,
                    file.filePath,
                    file.fileType,
                    staged: file,
                  ),
                const Divider(),
                OutlinedButton.icon(
                  key: const ValueKey('dak-paste-text'),
                  onPressed: _busy ? null : _pasteText,
                  icon: const Icon(Icons.text_snippet),
                  label: const Text('पाठ से जानकारी पढ़ें'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('dak-ai'),
                  onPressed: _busy ? null : _ai,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('AI सहायक से जानकारी भरें'),
                ),
                const Text(
                  'AI सहायक में पाठ लिखें या दस्तावेज़ चुनें। वही सुरक्षित मॉडल और मोड सेटिंग्स लागू होंगी। हर अपलोड से पहले अनुमति ली जाएगी।',
                ),
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_progress.isNotEmpty) ...[
                Text(_progress),
                TextButton(
                  onPressed: () => setState(() => _cancelOcr = true),
                  child: const Text('दस्तावेज़ पढ़ना रद्द करें'),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('dak-save'),
                onPressed: _busy ? null : _save,
                icon: const Icon(Icons.save),
                label: Text(
                  widget.draftReview
                      ? 'जाँच पूरी • ड्राफ्ट रखें'
                      : 'डाक सुरक्षित करें',
                ),
              ),
              TextButton(
                onPressed: _busy ? null : _leave,
                child: const Text('वापस जाएँ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _personFields() {
    final subject = _fields['subject']!.text;
    final roles = _category.personIdentityLabels(subject);
    final legacy = DakRecord.personFieldKeys
        .where((key) => !_isEditableIdentity(key, roles) && _activeFields.contains(key))
        .toList(growable: false);
    if (roles.isEmpty && legacy.isEmpty && !_activeFields.contains('parties')) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_activeFields.contains('parties') && !roles.containsKey('parties'))
          _smartField('parties'),
        for (final role in roles.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DakIdentityField(
              key: ValueKey('dak-identity-${_category.name}-${role.key}'),
              category: _category,
              subject: subject,
              role: role.key,
              label: role.value,
              fields: _fields,
              enabled: !_busy,
              onLinkedSuggestion: _canSuggestLinked(role.key)
                  ? () => _suggestLinkedField(role.key)
                  : null,
            ),
          ),
        // Preserve and expose old values that cannot safely be assigned.
        if (legacy.isNotEmpty)
          AnimatedBuilder(
            animation: Listenable.merge([
              for (final key in {...roles.keys, ...legacy}) _fields[key]!,
            ]),
            builder: (_, _) {
              final record = DakRecord(
                receivedDate: _receivedDate,
                category: _category,
                fields: {
                  'subject': subject,
                  for (final key in {...roles.keys, ...legacy}) key: _fields[key]!.text,
                },
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final key in legacy)
                    if (record.value(key).trim().isNotEmpty &&
                        !DakPersonIdentity.coversLegacyComponent(
                          record.personIdentity(
                            _category.personLegacyOwner(key, subject) ?? '',
                          ), record.value(key),
                        ))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SelectableText(
                          'पुरानी जानकारी (${DakRecord.fieldLabels[key]}): ${record.value(key)}',
                          key: ValueKey('dak-unassigned-$key'),
                        ),
                      ),
                ],
              );
            },
          ),
      ],
    );
  }

  bool _isEditableIdentity(String key, Map<String, String> roles) =>
      key == 'parties' || roles.containsKey(key);

  Widget _letterTypeChoices() {
    final choices = _category == DakCategory.vehicleRelease
        ? DakRecord.vehicleTypes
        : [...DakRecord.knownOtherTypes, ...DakRecord.bwAmountChoices];
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _fields['subject']!,
      builder: (context, value, _) => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final type in choices)
            ChoiceChip(
              label: Text(type),
              selected: DakRecord.letterSubjectValue(value.text) == type ||
                   type == DakRecord.bwType &&
                   DakRecord.letterSubjectType(value.text) == DakRecord.bwType &&
                   !DakRecord.bwAmountChoices.contains(DakRecord.letterSubjectValue(value.text)),
              onSelected: _busy ? null : (selected) {
                if (selected) _fields['subject']!.text = type;
              },
            ),
        ],
      ),
    );
  }

  List<String> get _commonFieldOrder => [
    for (final key in const ['subject','court_name','case_no','crime_no','sections'])
      if (_activeFields.contains(key)) key,
    for (final key in _activeFields)
      if (!DakRecord.personFieldKeys.contains(key) &&
          !const ['subject','court_name','case_no','crime_no','sections','next_date','witness_phone'].contains(key))
        key,
  ];

  Widget _smartField(String key) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: key == 'next_date'
                      ? _dateField(key)
                      : TextFormField(
                          key: ValueKey('dak-field-$key'),
                          controller: _fields[key],
                          enabled: !_busy,
                          keyboardType: key == 'witness_phone' ? TextInputType.phone : null,
                          decoration: InputDecoration(
                            labelText: key == 'subject' &&
                                (_category == DakCategory.vehicleRelease ||
                                  _category == DakCategory.other)
                                ? 'पत्र का वास्तविक प्रकार / विषय'
                                : DakRecord.fieldLabels[key],
                            suffixIcon: key == 'court_name'
                              ? IconButton(tooltip: 'पहले से दर्ज न्यायालय',
                                  onPressed: _busy ? null : _suggestCourt,
                                  icon: const Icon(Icons.list_alt))
                              : _canSuggestLinked(key)
                                ? IconButton(tooltip:'जुड़े मुकदमे से सुझाव',
                                    onPressed: _busy ? null : () => _suggestLinkedField(key),
                                    icon: const Icon(Icons.list_alt))
                                : null,
                          ),
                          maxLength:
                              key.contains('address') ||
                                  key == 'opponent_name' ||
                                  key == 'recipient_name' || key == 'document_details'
                              ? 2000
                              : 500,
                          minLines:
                              key.contains('address') ||
                                  key == 'opponent_name' ||
                                  key == 'recipient_name' || key == 'document_details'
                              ? 2
                              : 1,
                          maxLines:
                              key.contains('address') ||
                                  key == 'opponent_name' ||
                                  key == 'recipient_name' || key == 'document_details'
                              ? 6
                              : 2,
                          validator: (value) {
                            final text = value?.trim() ?? '';
                            if (text.length > 2000) return 'जानकारी बहुत लंबी है।';
                            if (text.isEmpty || text == widget.record?.value(key)) return null;
                            if (key == 'witness_phone' && DakPersonIdentity.witnessPhone(text) == null) {
                              return 'मान्य 10 अंकों का मोबाइल नंबर लिखें।';
                            }
                            if (const {'crime_no','case_no','sections','court_name'}.contains(key) &&
                                DakOcrParser.normalizeField(key, text) == null) {
                              return 'इस कॉलम में सही संख्या / धारा / न्यायालय लिखें।';
                            }
                            return null;
                          },
                        ),
                );

  TextEditingController _dateController(String key) =>
      key == 'deadline' ? _deadline : _fields[key]!;

  Widget _dateField(String key, {String? label, String? fieldKey}) =>
      TextFormField(
        key: ValueKey('dak-field-${fieldKey ?? key}'),
        controller: _dateController(key),
        readOnly: true,
        onTap: _busy ? null : () => _date(key),
        decoration: InputDecoration(
          labelText: label ?? DakRecord.fieldLabels[key],
          hintText: 'तारीख चुनें (वैकल्पिक)',
          suffixIcon: IconButton(
            tooltip: 'तारीख हटाएँ',
            onPressed: _busy
                ? null
                : () => setState(() => _dateController(key).clear()),
            icon: const Icon(Icons.clear),
          ),
        ),
        validator: (value) =>
            value == null || value.isEmpty || DakRecord.validDate(value)
            ? null
            : 'मान्य तारीख चुनें।',
      );

  Widget _documentCard(
    String name,
    String path,
    String type, {
    AttachmentItem? staged,
  }) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(name),
          subtitle: Text(
            staged == null
                ? 'पहले से सुरक्षित'
                : 'नई फ़ाइल — डाक सुरक्षित करना बाकी',
          ),
          leading: Icon(type == 'pdf' ? Icons.picture_as_pdf : Icons.image),
          onTap: _busy
              ? null
              : () => showDakAttachment(
                  context,
                  filePath: path,
                  fileName: name,
                  fileType: type,
                ),
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: _busy ? null : () => _scan(path, name, type),
              child: const Text('साझा OCR से पढ़ें'),
            ),
            TextButton(
              onPressed: _busy ? null : () => _scan(path, name, type, useCloud: true),
              child: const Text('Cloud OCR (वैकल्पिक)'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _aiFromAttachment(path, name, type),
              child: const Text('AI से पढ़ें'),
            ),
            if (type == 'pdf')
              TextButton(
                onPressed: _busy ? null : () => _readPdfText(path, name),
                child: const Text('PDF पाठ पढ़ें'),
              ),
            if (staged != null) ...[
              TextButton(
                onPressed: _busy ? null : () => _renameStaged(staged),
                child: const Text('नाम बदलें'),
              ),
              TextButton(
                onPressed: _busy ? null : () => _discardFile(staged),
                child: const Text('हटाएँ'),
              ),
            ],
          ],
        ),
      ],
    ),
  );
}

class _DakCasePicker extends StatefulWidget {
  const _DakCasePicker({required this.dak});
  final DakRecord dak;
  @override
  State<_DakCasePicker> createState() => _DakCasePickerState();
}

class _DakCasePickerState extends State<_DakCasePicker> {
  final _query = TextEditingController();
  List<CaseModel> _cases = [];
  bool _busy = false, _failed = false;
  int _request = 0;
  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final request = ++_request;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final cases = await DatabaseHelper.instance.getFilteredCases(
        query: _query.text,
        smartSearch: true,
      );
      final ranked = [...cases];
      ranked.sort((a, b) {
        final score = DakIdentity.caseScore(widget.dak, b).compareTo(DakIdentity.caseScore(widget.dak, a));
        return score != 0 ? score : a.nextDate.compareTo(b.nextDate);
      });
      if (mounted && request == _request)
        setState(() {
          _cases = ranked;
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('मुकदमा चुनें')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _query,
            decoration: InputDecoration(
              labelText: 'मुकदमा / अपराध संख्या या नाम',
              suffixIcon: IconButton(
                tooltip: 'खोजें',
                onPressed: _search,
                icon: const Icon(Icons.search),
              ),
            ),
            onSubmitted: (_) => _search(),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_failed)
          TextButton(
            onPressed: _search,
            child: const Text('खोज नहीं हुई। दोबारा प्रयास करें'),
          ),
        if (!_busy && !_failed && _cases.isEmpty)
          const Text('कोई सक्रिय मुकदमा नहीं मिला।'),
        Expanded(
          child: ListView.builder(
            itemCount: _cases.length,
            itemBuilder: (ctx, index) {
              final item = _cases[index];
              return ListTile(
                title: Text('${item.mukadmaNo} • ${item.parties}'),
                subtitle: Text(
                  '${item.courtName} • अपराध ${DakIdentity.caseCrime(item).isEmpty ? item.crimeNo : DakIdentity.caseCrime(item)}'
                  '${item.thana.isEmpty ? '' : ' • थाना ${item.thana}'}'
                  '${DakIdentity.caseScore(widget.dak,item) > 0 ? '\nसंभावित मिलान — जाँचें' : ''}',
                ),
                onTap: () async {
                  if (await confirmDakAction(context, title: 'इस मुकदमे से लिंक करें?',
                    message: '${item.mukadmaNo} • ${item.parties}\n${item.courtName} • ${item.thana}\nकेवल लिंक बनेगा; मुकदमे की जानकारी या तारीख नहीं बदलेगी।',
                    action: 'लिंक करें') && context.mounted) Navigator.pop(context, item);
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
