import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import '../services/attachment_vault_service.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/person_details.dart';
import '../models/ocr_source_audit.dart';
import '../models/case_register_tools.dart';
import '../models/case_draft.dart';
import '../utils/constants.dart';
import '../utils/ocr_helper.dart';
import '../services/cloud_vision_ocr.dart';
import '../services/local_ocr.dart';
import '../services/unified_ocr.dart';
import '../services/ocr_ai_evidence.dart';
import '../services/pairvi_ai_dispatch.dart';
import 'ocr_session_access.dart';
import 'cloud_ocr_settings_screen.dart';
import '../utils/pdf_ocr_document.dart';
import 'pairvi_ai_screen.dart';
import 'case_text_entry_dialog.dart';
import '../services/case_text_entry.dart';
import '../services/case_parser_learning.dart';
import '../utils/smart_parser_core.dart';
import '../utils/secure_settings.dart';
import '../services/pairvi_ai.dart';
import '../services/pairvi_ai_context.dart';
import '../services/cnr_case_import.dart';
import 'cnr_lookup_screen.dart';
import 'ocr_photo_review.dart';
import '../utils/ocr_image_tools.dart';
import '../utils/printed_ocr_parser.dart';
import '../utils/legal_alias_parser.dart';
import '../ui/app_choices.dart';
import '../ui/app_fields.dart';
import '../ui/app_actions.dart';

class _AccusedDraft {
  final TextEditingController nameCtrl;
  String custody;
  PersonDetails details;
  OcrSourceSelection? ocrSource;
  _AccusedDraft({String name = '', this.ocrSource, this.custody = '', this.details = const PersonDetails()})
      : nameCtrl = TextEditingController(text: details.combined(name));
}

class _WitnessDraft {
  final int? id;
  final TextEditingController nameCtrl;
  final TextEditingController roleCtrl;
  final TextEditingController phoneCtrl;
  String examStatus;
  String summonStatus;
  PersonDetails details;
  OcrSourceSelection? ocrSource;
  _WitnessDraft({
    this.id,
    this.ocrSource,
    this.details = const PersonDetails(),
    String name = '',
    String role = 'PW',
    String phone = '',
    this.examStatus = 'अपरीक्षित',
    this.summonStatus = 'लंबित',
  })  : nameCtrl = TextEditingController(text: details.combined(name)),
        roleCtrl = TextEditingController(text: role),
        phoneCtrl = TextEditingController(text: phone);
}

typedef CaseFormRelatedData = ({
  List<AccusedItem> accused,
  List<WitnessItem> witnesses,
  List<AttachmentItem> attachments,
});

/// Read dependencies are injectable for UI regression tests. Production uses
/// the existing encrypted database and image picker; writes are unchanged.
class CaseFormReadAccess {
  const CaseFormReadAccess({
    required this.related,
    required this.pendingAttachments,
    required this.lostCamera,
    this.lookupCnr,
    this.learningStore,
  });
  final Future<CaseFormRelatedData> Function(int) related;
  final Future<List<Map<String, Object?>>> Function() pendingAttachments;
  final Future<LostDataResponse> Function() lostCamera;
  final Future<CnrCaseImport?> Function(String)? lookupCnr;
  final SecureValueStore? learningStore;
}

class CaseFormScreen extends StatefulWidget {
  final CaseModel? existingCase;
  final CaseDraft? initialDraft;
  final PairviAiSelection? initialAiSelection;
  final CaseFormReadAccess? readAccess;
  const CaseFormScreen({super.key, this.existingCase, this.initialDraft,
    this.initialAiSelection, this.readAccess});

  @override
  State<CaseFormScreen> createState() => _CaseFormScreenState();
}

class _CaseFormScreenState extends State<CaseFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _identitySectionKey = GlobalKey();
  final _courtSectionKey = GlobalKey();
  final _peopleKey = GlobalKey();
  final _notesKey = GlobalKey();
  final _extraKey = GlobalKey();
  final _filesKey = GlobalKey();
  static const _peopleTitle = '2. अभियुक्त और साक्षी';
  static const _notesTitle = '4. पैरवी की टिप्पणी और अतिरिक्त जानकारी';
  static const _extraTitle = 'अधिक विवरण (वैकल्पिक)';
  static const _filesTitle = '5. फोटो और दस्तावेज़';
  static const _identityTitle = '1. मुकदमे की जानकारी';
  static const _courtTitle = '3. न्यायालय और अगली पेशी';
  final Set<String> _expandedSections = {_identityTitle};
  final Set<TextEditingController> _retiredControllers = {};
  bool _relatedLoadFailed = false;
  bool _showOcrTools = false;
  bool _useCloudOcr = false;
  final _thanaCtrl = TextEditingController();
  final _customCourtCtrl = TextEditingController();
  final _cnrCtrl = TextEditingController();
  final _mukadmaCtrl = TextEditingController();
  final _crimeCtrl = TextEditingController();
  final _yearCtrl = TextEditingController();
  final _sectionsCtrl = TextEditingController();
  final _partiesCtrl = TextEditingController();
  final _officerCtrl = TextEditingController();
  final _disposalNoteCtrl = TextEditingController();
  final _remarksCtrl = TextEditingController();

  // 13-Column Officer Proforma Fields
  final _csDateCtrl = TextEditingController();
  final _cogDateCtrl = TextEditingController();
  final _chargeDateCtrl = TextEditingController();
  final _chiefExamCtrl = TextEditingController();
  final _crossExamCtrl = TextEditingController();
  final _reExamCtrl = TextEditingController();
  final _remWitCtrl = TextEditingController();
  final _nextActionCtrl = TextEditingController();

  String _courtName = '';
  String _caseStage = '';
  String _fileCategory = '';
  String _summonStatus = '';
  String _custodyStatus = '';
  String _disposalStatus = '';
  String _priority = 'normal';
  String _priorityReason = '';
  DateTime? _pendingSinceDate;
  DateTime? _nextDate;
  bool _cnrDateEdited = false;
  bool _cnrCourtEdited = false;
  bool _cnrImporting = false;

  final List<_AccusedDraft> _accusedDrafts = [];
  final List<_WitnessDraft> _witnessDrafts = [];
  final List<Map<String, String>> _pendingAttachments = [];
  List<AttachmentItem> _savedAttachments = [];

  bool _saving = false;
  Set<int>? _loadedWitnessIds;
  bool _scanning = false;
  OcrDocumentHint _ocrDocumentHint = OcrDocumentHint.automatic;
  bool _cancelOcr = false;
  ({int completed, int total})? _ocrProgress;
  final _ocrSources = <String, OcrSourceSelection>{};
  // Memory only; persisted learning contains generic label mappings only.
  final _caseLearningSources = <String>[];
  final _typedLearningSources = <String>[];
  final _recognizedSources = <String, ({String kind, String value, String evidence, int page})>{};
  void _markRecognized(String key, String kind, String value, String evidence, int page) {
    if (OcrFieldAudit.caseColumns.containsKey(key) && value.isNotEmpty) {
      _recognizedSources[key] = (kind:kind, value:value,
        evidence:evidence.length > 500 ? evidence.substring(0,500) : evidence, page:page);
    }
  }
  Map<String,Object> _confirmedSources(CaseModel saved) {
    final data = saved.toMap();
    return {
      for (final entry in _recognizedSources.entries)
        if (data[OcrFieldAudit.caseColumns[entry.key]]?.toString() == entry.value.value
            && !_ocrSources.containsKey(entry.key))
          entry.key: {'kind':entry.value.kind,'evidence':entry.value.evidence,'page':entry.value.page},
    };
  }
  void _rememberCaseSource(String source) {
    if (source.isEmpty || source.length > 30000 || _caseLearningSources.contains(source)) return;
    if (_caseLearningSources.length >= 20) _caseLearningSources.removeAt(0);
    _caseLearningSources.add(source);
  }
  bool _draftRestoreError = false;
  bool _recoveringCameraData = true;
  int? _currentDraftId;
  late final String _initialDraftSnapshot;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initializePendingAttachments());
    final c = widget.existingCase;
    if (c != null) {
      _thanaCtrl.text = c.thana;
      _cnrCtrl.text = c.cnrNo;
      _mukadmaCtrl.text = c.mukadmaNo;
      _crimeCtrl.text = c.crimeNo;
      _yearCtrl.text = c.year==0?'':'${c.year}';
      _sectionsCtrl.text = c.sections;
      _partiesCtrl.text = c.parties;
      _officerCtrl.text = c.prosecutionOfficer;
      _disposalNoteCtrl.text = c.disposalNote;
      _priority = CaseModel.priorityLabels.containsKey(c.priority) ? c.priority : 'normal';
      _priorityReason = c.priorityReason;
      _pendingSinceDate = _parsePendingSinceDate(c.pendingSinceDate);
      _remarksCtrl.text = c.remarks;
      _csDateCtrl.text = c.chargesheetDate;
      _cogDateCtrl.text = c.cognizanceDate;
      _chargeDateCtrl.text = c.chargeFrameDate;
      _chiefExamCtrl.text = c.chiefExam;
      _crossExamCtrl.text = c.crossExam;
      _reExamCtrl.text = c.reExam;
      _remWitCtrl.text = c.remainingWitnesses;
      _nextActionCtrl.text = c.nextAction;
      if (c.courtName.isEmpty || AppConstants.courts.contains(c.courtName) && c.courtName != 'अन्य (मैन्युअल लिखें)') {
        _courtName = c.courtName;
      } else {
        _courtName = 'अन्य (मैन्युअल लिखें)';
        _customCourtCtrl.text = c.courtName;
      }
      _caseStage = AppConstants.stages.contains(c.caseStage) ? c.caseStage : '';
      _fileCategory = AppConstants.fileCategories.contains(c.fileCategory) ? c.fileCategory : '';
      _summonStatus = AppConstants.caseSummonStatuses.contains(c.summonStatus) ? c.summonStatus : '';
      _custodyStatus = AppConstants.custodyOptions.contains(c.custodyStatus) ? c.custodyStatus : '';
      _disposalStatus = AppConstants.disposalOptions.contains(c.disposalStatus) ? c.disposalStatus : '';
      _nextDate = CaseRegisterTools.validDate(c.nextDate) ? DateTime.parse(c.nextDate) : null;
      if (c.id != null) {
        unawaited(_loadRelated(c.id!));
      } else {
        _relatedLoadFailed = true;
      }
    } else if (widget.initialDraft != null) {
      _currentDraftId = widget.initialDraft!.id;
      _restoreDraft(widget.initialDraft!);
    } else {
      _yearCtrl.text = '';
      _accusedDrafts.add(_AccusedDraft());
      _witnessDrafts.add(_WitnessDraft(role: 'PW-1'));
    }
    // Changes after initial hydration (including OCR/AI and clearing a
    // date) must not be silently undone by a later CNR import.
    _initialDraftSnapshot = jsonEncode(_buildDraftPayload());
    final selection = widget.initialAiSelection;
    if (selection != null && c == null && widget.initialDraft == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_applyPairviAi(selection));
      });
    }
  }


  void _restoreDraft(CaseDraft draft) {
    final payload = draft.payload;
    if (payload == null) {
      _draftRestoreError = true;
      return;
    }
    final rawFields = payload['fields'];
    if (rawFields is! Map) {
      _draftRestoreError = true;
      return;
    }
    final fields = Map<String, dynamic>.from(rawFields);
    String value(String key, [String fallback = '']) =>
        (fields[key] ?? fallback).toString();
    void setText(TextEditingController controller, String key) {
      controller.text = value(key);
    }

    setText(_thanaCtrl, 'thana');
    setText(_customCourtCtrl, 'customCourt');
    setText(_cnrCtrl, 'cnrNo');
    setText(_mukadmaCtrl, 'mukadmaNo');
    setText(_crimeCtrl, 'crimeNo');
    setText(_yearCtrl, 'year',);
    setText(_sectionsCtrl, 'sections');
    setText(_partiesCtrl, 'parties');
    setText(_officerCtrl, 'officer');
    setText(_disposalNoteCtrl, 'disposalNote');
    setText(_remarksCtrl, 'remarks');
    setText(_csDateCtrl, 'chargesheetDate');
    setText(_cogDateCtrl, 'cognizanceDate');
    setText(_chargeDateCtrl, 'chargeFrameDate');
    setText(_chiefExamCtrl, 'chiefExam');
    setText(_crossExamCtrl, 'crossExam');
    setText(_reExamCtrl, 'reExam');
    setText(_remWitCtrl, 'remainingWitnesses');
    setText(_nextActionCtrl, 'nextAction');

    final court = value('courtName', '');
    if (court.isEmpty || AppConstants.courts.contains(court) &&
        court != 'अन्य (मैन्युअल लिखें)') {
      _courtName = court;
    } else {
      _courtName = 'अन्य (मैन्युअल लिखें)';
      if (_customCourtCtrl.text.trim().isEmpty && court != 'अन्य' && court != 'अन्य (मैन्युअल लिखें)') {
        _customCourtCtrl.text = court;
      }
    }
    final stage = value('caseStage', '');
    _caseStage = stage.isEmpty||AppConstants.stages.contains(stage) ? stage : '';
    final category = value('fileCategory', '');
    _fileCategory = AppConstants.fileCategories.contains(category) ? category : '';
    final summon = value('summonStatus', '');
    _summonStatus = summon.isEmpty||AppConstants.caseSummonStatuses.contains(summon) ? summon : '';
    final custody = value('custodyStatus', '');
    _custodyStatus = custody.isEmpty||AppConstants.custodyOptions.contains(custody) ? custody : '';
    final disposal = value('disposalStatus', '');
    _disposalStatus = disposal.isEmpty||AppConstants.disposalOptions.contains(disposal) ? disposal : '';
    final priority = value('priority', 'normal');
    _priority = CaseModel.priorityLabels.containsKey(priority) ? priority : 'normal';
    _priorityReason = value('priorityReason');
    _pendingSinceDate = _parsePendingSinceDate(value('pendingSinceDate'));
    final draftDate = value('nextDate');
    _nextDate = CaseRegisterTools.validDate(draftDate) ? DateTime.parse(draftDate) : null;

    final sources = payload['ocrSources'];
    if (sources is Map) {
      for (final key in {...OcrFieldAudit.caseColumns.keys, ...OcrFieldAudit.legalDocumentFields}) {
        final source = OcrSourceSelection.fromDraft(sources[key]);
        if (source != null) _ocrSources[key] = source;
      }
    }

    _accusedDrafts.clear();
    final rawAccused = payload['accused'];
    if (rawAccused is List) {
      for (final raw in rawAccused) {
        if (raw is! Map) continue;
        final row = Map<String, dynamic>.from(raw);
        final rawCustody = (row['custody'] ?? '').toString();
        _accusedDrafts.add(_AccusedDraft(
          name: (row['name'] ?? '').toString(),
          details: PersonDetails.fromMap(row),
          ocrSource: OcrSourceSelection.fromDraft(row['ocrSource']),
          custody: rawCustody.isEmpty||AppConstants.custodyOptions.contains(rawCustody)
              ? rawCustody
              : '',
        ));
      }
    }
    if (_accusedDrafts.isEmpty) _accusedDrafts.add(_AccusedDraft());

    _witnessDrafts.clear();
    final rawWitnesses = payload['witnesses'];
    if (rawWitnesses is List) {
      for (final raw in rawWitnesses) {
        if (raw is! Map) continue;
        final row = Map<String, dynamic>.from(raw);
        final exam = (row['examStatus'] ?? 'अपरीक्षित').toString();
        final summonValue = (row['summonStatus'] ?? 'लंबित').toString();
        _witnessDrafts.add(_WitnessDraft(
          name: (row['name'] ?? '').toString(),
          details: PersonDetails.fromMap(row),
          ocrSource: OcrSourceSelection.fromDraft(row['ocrSource']),
          role: (row['role'] ?? 'PW').toString(),
          phone: (row['phone'] ?? '').toString(),
          examStatus: exam.isEmpty||AppConstants.examStatuses.contains(exam) ? exam : '',
          summonStatus: summonValue.isEmpty||AppConstants.summonStatuses.contains(summonValue)
              ? summonValue
              : '',
        ));
      }
    }
    if (_witnessDrafts.isEmpty) {
      _witnessDrafts.add(_WitnessDraft(role: 'PW-1 (वादी)'));
    }
  }

  Map<String, dynamic> _buildDraftPayload() => {
        'version': 1,
        'fields': {
          'thana': _thanaCtrl.text,
          'customCourt': _customCourtCtrl.text,
          'cnrNo': _cnrCtrl.text,
          'mukadmaNo': _mukadmaCtrl.text,
          'crimeNo': _crimeCtrl.text,
          'year': _yearCtrl.text,
          'sections': _sectionsCtrl.text,
          'parties': _partiesCtrl.text,
          'officer': _officerCtrl.text,
          'disposalNote': _disposalNoteCtrl.text,
          'remarks': _remarksCtrl.text,
          'chargesheetDate': _csDateCtrl.text,
          'cognizanceDate': _cogDateCtrl.text,
          'chargeFrameDate': _chargeDateCtrl.text,
          'chiefExam': _chiefExamCtrl.text,
          'crossExam': _crossExamCtrl.text,
          'reExam': _reExamCtrl.text,
          'remainingWitnesses': _remWitCtrl.text,
          'nextAction': _nextActionCtrl.text,
          'courtName': _courtName,
          'caseStage': _caseStage,
          'fileCategory': _fileCategory,
          'summonStatus': _summonStatus,
          'custodyStatus': _custodyStatus,
          'disposalStatus': _disposalStatus,
          'priority': _priority,
          'priorityReason': _priorityReason,
          'pendingSinceDate': _pendingSinceDate == null
              ? ''
              : AppConstants.toYmd(_pendingSinceDate!),
          'nextDate': _nextDate == null ? '' : AppConstants.toYmd(_nextDate!),
        },
        if (_ocrSources.isNotEmpty)
          'ocrSources': _ocrSources.map((key, source) => MapEntry(key, source.toDraft())),
        'accused': _accusedDrafts
            .map((a) => {
                  'name': _personName(a.nameCtrl.text),
                  'custody': a.custody,
                  ..._personDetails(a.nameCtrl.text).toMap(),
                  if (a.ocrSource != null) 'ocrSource': a.ocrSource!.toDraft(),
                })
            .toList(),
        'witnesses': _witnessDrafts
            .map((w) => {
                  'name': _personName(w.nameCtrl.text),
                  'role': w.roleCtrl.text,
                  'phone': w.phoneCtrl.text,
                  ..._personDetails(w.nameCtrl.text).toMap(),
                  if (w.ocrSource != null) 'ocrSource': w.ocrSource!.toDraft(),
                  'examStatus': w.examStatus,
                  'summonStatus': w.summonStatus,
                })
            .toList(),
      };

  String _draftTitle() {
    final party = _partiesCtrl.text.trim();
    if (party.isNotEmpty) return party.length > 120 ? party.substring(0, 120) : party;
    final caseNo = _mukadmaCtrl.text.trim();
    if (caseNo.isNotEmpty) return 'मुकदमा सं. $caseNo';
    final crimeNo = _crimeCtrl.text.trim();
    if (crimeNo.isNotEmpty) return 'अपराध सं. $crimeNo';
    return 'अपूर्ण मुकदमा ड्राफ्ट';
  }

  // Use the encrypted database's existing draft transaction on normal exit.
  // Unattached documents are never silently discarded or put in preferences.
  Future<void> _handleBack() async {
    if (_leaving || !mounted) return;
    if (_saving || _scanning || _recoveringCameraData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('चल रहा काम पूरा होने दें।')),
      );
      return;
    }
    _leaving = true;
    try {
      final changed = widget.existingCase != null ||
          _draftRestoreError ||
          _pendingAttachments.isNotEmpty ||
          jsonEncode(_buildDraftPayload()) != _initialDraftSnapshot;
      if (!changed) {
        Navigator.pop(context);
        return;
      }
      final canDraft = widget.existingCase == null &&
          !_draftRestoreError && _pendingAttachments.isEmpty;
      if (canDraft) {
        await _saveDraft();
        return;
      }
      final leave = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('बदलाव सुरक्षित नहीं हैं'),
          content: Text(_pendingAttachments.isNotEmpty
            ? 'नई फ़ोटो/PDF ड्राफ्ट में नहीं जुड़तीं। वापस जाने से पहले मुकदमा सुरक्षित करें या इस प्रविष्टि के बिना बाहर जाएँ।'
            : 'मुकदमे में किए असुरक्षित बदलाव खो सकते हैं। क्या बिना सुरक्षित किए बाहर जाना है?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('फॉर्म पर रहें'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('बिना सुरक्षित किए बाहर जाएँ'),
            ),
          ],
        ),
      );
      if (leave == true && mounted) Navigator.pop(context);
    } finally {
      _leaving = false;
    }
  }

  Future<void> _saveDraft() async {
    if (_saving || widget.existingCase != null || _draftRestoreError) return;
    if (_recoveringCameraData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('कैमरे से वापस आ रही फ़ोटो की जाँच पूरी होने दें।')),
      );
      return;
    }
    if (_pendingAttachments.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('ड्राफ्ट में नई फ़ोटो/PDF शामिल नहीं होतीं। पहले इन्हें हटाएँ; केस सक्रिय करने के बाद दोबारा जोड़ें।'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await DatabaseHelper.instance.saveCaseDraft(
        id: _currentDraftId,
        title: _draftTitle(),
        payload: _buildDraftPayload(),
      );
      if (!mounted) return;
      Navigator.pop(context, _currentDraftId == null ? true : 'draft_saved');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ड्राफ्ट सुरक्षित नहीं हुआ: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _initializePendingAttachments() async {
    await _recoverLostCameraData();
    if (!mounted) return;
    try {
      final recoveredIds = _pendingAttachments
          .map((attachment) => attachment['vaultId'])
          .whereType<String>()
          .toSet();
      final pending = (await (widget.readAccess?.pendingAttachments() ??
          DatabaseHelper.instance.getUnassignedVaultAttachments()))
          .where((row) => !recoveredIds.contains(row['vault_id']))
          .toList(growable: false);
      if (!mounted || pending.isEmpty) return;
      final attach = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('पिछली अधूरी अटैचमेंट मिली'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('ये एन्क्रिप्टेड फ़ाइलें पिछली बार केस में जोड़ने से पहले सुरक्षित रह गई थीं। इन्हें इसी केस प्रविष्टि में जोड़ें?'),
                const SizedBox(height: 8),
                ...pending.map((row) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.lock_outline),
                  title: Text((row['file_name'] ?? 'अटैचमेंट').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: const Text('सुरक्षित एन्क्रिप्टेड फ़ाइल'),
                )),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('अभी नहीं')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('इस प्रविष्टि में जोड़ें')),
          ],
        ),
      );
      if (attach != true || !mounted) return;
      setState(() {
        _pendingAttachments.addAll(pending.map((row) => {
          'name': (row['file_name'] ?? '').toString(),
          'path': (row['file_path'] ?? '').toString(),
          'type': (row['file_type'] ?? 'image').toString(),
          'storageKind': 'vault',
          'vaultId': (row['vault_id'] ?? '').toString(),
        }));
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('पिछली अटैचमेंट की जाँच नहीं हो सकी: $error')),
        );
      }
    }
  }

  /// Android may destroy the Flutter activity while the external camera app
  /// is open. Recover the returned image on form restoration instead of silently
  /// losing the user's attachment.
  Future<void> _recoverLostCameraData() async {
    final recovered = <Map<String, String>>[];
    try {
      final response = await (widget.readAccess?.lostCamera() ??
          ImagePicker().retrieveLostData());
      if (response.isEmpty) return;
      if (response.exception != null) throw response.exception!;
      final images = response.files;
      if (images == null || images.isEmpty) return;

      for (final image in images) {
        final source = File(image.path);
        if (!await source.exists()) continue;
        final safeName = p.basename(image.name).replaceAll(
          RegExp(r'[^A-Za-z0-9._-]'),
          '_',
        );
        final stored = await DatabaseHelper.instance.stageVaultAttachment(
          sourcePath: source.path,
          fileName: safeName,
          fileType: 'image',
        );
        recovered.add({
          'name': stored.fileName,
          'path': stored.filePath,
          'type': stored.fileType,
          'storageKind': 'vault',
          'vaultId': stored.vaultId!,
        });
      }

      if (!mounted) {
        for (final attachment in recovered) {
          final vaultId = attachment['vaultId'];
          if (vaultId != null) {
            await DatabaseHelper.instance.discardPendingVaultAttachment(vaultId);
          }
        }
        return;
      }
      if (recovered.isEmpty) return;

      setState(() => _pendingAttachments.addAll(recovered));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            recovered.length == 1
                ? 'कैमरे से वापस मिली फ़ोटो सुरक्षित अटैचमेंट में जोड़ दी गई है।'
                : '${recovered.length} वापस मिली फ़ोटो सुरक्षित अटैचमेंट में जोड़ दी गई हैं।',
          ),
        ),
      );
    } catch (e) {
      // If recovery failed part-way through, discard only the vault files
      // created by this attempt; never delete the camera source or legacy data.
      for (final attachment in recovered) {
        final vaultId = attachment['vaultId'];
        if (vaultId != null) {
          try { await DatabaseHelper.instance.discardPendingVaultAttachment(vaultId); } catch (_) {}
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('कैमरे की अधूरी फ़ोटो वापस नहीं मिल सकी: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _recoveringCameraData = false);
    }
  }

  Future<void> _loadRelated(int caseId) async {
    try {
      final CaseFormRelatedData related;
      if (widget.readAccess != null) {
        related = await widget.readAccess!.related(caseId);
      } else {
        final acc = await DatabaseHelper.instance.getAccused(caseId);
        final wits = await DatabaseHelper.instance.getWitnesses(caseId);
        final attachments = await DatabaseHelper.instance.getAttachments(caseId);
        related = (accused: acc, witnesses: wits, attachments: attachments);
      }
      if (!mounted) return;
      setState(() {
        _retireControllers([
          for (final a in _accusedDrafts) a.nameCtrl,
          for (final w in _witnessDrafts) ...[w.nameCtrl, w.roleCtrl, w.phoneCtrl],
        ]);
        _accusedDrafts.clear();
        if (related.accused.isEmpty) {
          _accusedDrafts.add(_AccusedDraft());
        } else {
          for (final a in related.accused) {
            _accusedDrafts.add(_AccusedDraft(name: a.name, custody: a.custodyStatus, details: a.details));
          }
        }
        _savedAttachments = related.attachments;
        _loadedWitnessIds = related.witnesses.map((w) => w.id!).toSet();
        _witnessDrafts.clear();
        if (related.witnesses.isEmpty) {
          _witnessDrafts.add(_WitnessDraft(role: 'PW-1 (वादी)'));
        } else {
          for (final w in related.witnesses) {
            _witnessDrafts.add(_WitnessDraft(
              id: w.id, name: w.name, details: w.details, role: w.role, phone: w.phone,
              examStatus: AppConstants.examStatuses.contains(w.examStatus) ? w.examStatus : '',
              summonStatus: w.summonStatus,
            ));
          }
        }
        _relatedLoadFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _relatedLoadFailed = true);
    }
  }

  // EditableText must detach its listeners before its controller is disposed.
  // This also covers removal while a person's text field has keyboard focus.
  void _retireControllers(Iterable<TextEditingController> controllers) {
    final retired = controllers.toList();
    if (retired.isEmpty) return;
    _retiredControllers.addAll(retired);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in retired) {
        if (_retiredControllers.remove(controller)) controller.dispose();
      }
    });
  }

  @override
  void dispose() {
    // Do not purge staged journaled files merely because the form was closed.
    // They remain encrypted and can be explicitly attached or discarded later.
    for (final c in [
      _thanaCtrl, _customCourtCtrl, _cnrCtrl, _mukadmaCtrl, _crimeCtrl, _yearCtrl, _sectionsCtrl, _partiesCtrl,
      _officerCtrl, _disposalNoteCtrl, _remarksCtrl, _csDateCtrl, _cogDateCtrl,
      _chargeDateCtrl, _chiefExamCtrl, _crossExamCtrl, _reExamCtrl, _remWitCtrl, _nextActionCtrl,
    ]) {
      c.dispose();
    }
    for (final a in _accusedDrafts) {
      a.nameCtrl.dispose();
    }
    for (final w in _witnessDrafts) {
      w.nameCtrl.dispose();
      w.roleCtrl.dispose();
      w.phoneCtrl.dispose();
    }
    for (final controller in _retiredControllers) {
      controller.dispose();
    }
    _retiredControllers.clear();
    super.dispose();
  }


  Future<void> _deletePendingAttachment(Map<String, String> attachment) async {
    final path = attachment['path'];
    if (path == null || path.isEmpty) return;
    if (attachment['storageKind'] == 'vault') {
      final vaultId = attachment['vaultId'];
      if (vaultId == null || vaultId.isEmpty) {
        throw StateError('अटैचमेंट recovery पहचान उपलब्ध नहीं है।');
      }
      await DatabaseHelper.instance.discardPendingVaultAttachment(vaultId);
      return;
    }
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  String _ocrDateText(DateTime? date) => date == null ? '' : AppConstants.toYmd(date);

  Map<String, TextEditingController> get _ocrTextFields => {
    'case_no': _mukadmaCtrl, 'crime_no': _crimeCtrl, 'year': _yearCtrl,
    'cnr': _cnrCtrl, 'thana': _thanaCtrl, 'sections': _sectionsCtrl,
    'parties': _partiesCtrl, 'officer': _officerCtrl,
    'chargesheet_date': _csDateCtrl, 'cognizance_date': _cogDateCtrl,
    'charge_date': _chargeDateCtrl,
    'chief_exam': _chiefExamCtrl, 'cross_exam': _crossExamCtrl,
    're_exam': _reExamCtrl, 'remaining_witnesses': _remWitCtrl,
    'next_action': _nextActionCtrl, 'remarks': _remarksCtrl,
    'disposal_note': _disposalNoteCtrl,
  };

  String _ocrNameKey(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  String _ocrCurrent(OcrCandidate c) {
    if (OcrFieldAudit.legalDocumentFields.contains(c.key)) {
      return _ocrSources[c.key]?.accepted['value'] ?? '';
    }
    if (_ocrTextFields.containsKey(c.key)) return _ocrTextFields[c.key]!.text;
    switch (c.key) {
      case 'court': return _courtName == 'अन्य (मैन्युअल लिखें)' ? _customCourtCtrl.text : _courtName;
      case 'stage': return _caseStage;
      case 'file_category': return _fileCategory;
      case 'next_date': return _ocrDateText(_nextDate);
      case 'witness': return _witnessDrafts.any((w) => _ocrNameKey(LegalAliasParser.withoutPno(_personName(w.nameCtrl.text))) == _ocrNameKey(c.value)) ? 'समान नाम मौजूद — अलग व्यक्ति हो सकता है' : '';
      case 'accused': return _accusedDrafts.any((a) => _ocrNameKey(_personName(a.nameCtrl.text)) == _ocrNameKey(c.value)) ? 'समान नाम मौजूद — अलग व्यक्ति हो सकता है' : '';
      default: return '';
    }
  }

  bool _ocrCanApply(OcrCandidate c) {
    if (OcrFieldAudit.legalDocumentFields.contains(c.key)) return true;
    if (c.key == 'crime_no') return CaseFormParser.crime(c.value)?.serial == c.value;
    if (c.key == 'case_no' || c.key == 'year' || c.key == 'cnr') {
      return CaseParserLearning.normalize(c.key,c.value) == c.value;
    }
    if (c.key == 'court') return widget.existingCase == null && c.value.length <= 120 && c.value != 'अन्य (मैन्युअल लिखें)';
    if (c.key == 'stage') return AppConstants.stages.contains(c.value);
    if (c.key == 'file_category') return AppConstants.fileCategories.contains(c.value);
    if (c.key == 'next_date') {
      final date = DateTime.tryParse(c.value);
      return date != null && !date.isBefore(DateTime(2000)) && !date.isAfter(DateTime(2040));
    }
    return c.isPerson || _ocrTextFields.containsKey(c.key);
  }

  String _personName(String text) {
    final clean = LegalAliasParser.withoutPno(text);
    final identity = LegalAliasParser.parse(clean);
    if (identity == null) return text.trim();
    return LegalAliasParser.withPno(identity.name, LegalAliasParser.pno(text));
  }

  PersonDetails _personDetails(String text) {
    final identity = LegalAliasParser.parse(LegalAliasParser.withoutPno(text));
    return PersonDetails(relationship: identity?.relationship ?? '', relativeName: identity?.relativeName ?? '', residence: identity?.residence ?? '', policeStation: identity?.policeStation ?? '', district: identity?.district ?? '');
  }

  PersonDetails _ocrPersonDetails(OcrCandidate c) => PersonDetails(
    relationship: c.identity?.relationship ?? '',
    relativeName: c.identity?.relativeName ?? '',
    residence: c.identity?.residence ?? '',
    policeStation: c.identity?.policeStation ?? '',
    district: c.identity?.district ?? '',
  );

  void _applyOcrCandidate(OcrCandidate c, OcrDraft draft, DateTime confirmedAt, {bool manual = false, OcrCandidate? original}) {
    final details = _ocrPersonDetails(c);
    final evidence = original ?? c;
    final evidenceDetails = _ocrPersonDetails(evidence);
    final source = OcrSourceSelection(
      document: draft.sourceDocuments[c.page - 1],
      page: c.page,
      line: c.line,
      confirmedAt: confirmedAt,
      continuation: c.continuedPage == null ? null : {
        'document': draft.sourceDocuments[c.continuedPage! - 1],
        'page': c.continuedPage!,
        'line': c.continuedLine!,
      },
      accepted: {
        'value': LegalAliasParser.withPno(evidence.value.trim(), evidence.pno),
        if (evidence.role?.trim().isNotEmpty == true) 'role': evidence.role!.trim(),
        if (evidence.phone?.trim().isNotEmpty == true) 'phone': evidence.phone!.trim(),
        ...Map.fromEntries(evidenceDetails.toMap().entries.where((e) => e.value.isNotEmpty)),
      },
      previous: c.isPerson ? '' : _ocrSources[c.key]?.previous ?? _ocrCurrent(c).trim(),
    );
    if (!c.isPerson) { if (manual) { _ocrSources.remove(c.key); } else { _ocrSources[c.key] = source; } }
    final controller = _ocrTextFields[c.key];
    if (controller != null) {
      controller.text = c.value;
      return;
    }
    switch (c.key) {
      case 'court':
        if (AppConstants.courts.contains(c.value)) {
          _courtName = c.value;
        } else {
          _courtName = 'अन्य (मैन्युअल लिखें)';
          _customCourtCtrl.text = c.value;
        }
        break;
      case 'stage': _caseStage = c.value; break;
      case 'file_category': _fileCategory = c.value; break;
      case 'next_date': _nextDate = DateTime.parse(c.value); break;
      case 'witness':
        _witnessDrafts.add(_WitnessDraft(name: LegalAliasParser.withPno(c.value, c.pno), role: c.role ?? '', phone: c.phone ?? '', details: details, ocrSource: manual ? null : source));
        break;
      case 'accused': _accusedDrafts.add(_AccusedDraft(name: c.value, details: details, ocrSource: manual ? null : source)); break;
    }
  }

  Future<OcrRecognitionSession> _authorizeOcr({bool pdf = false}) =>
      OcrSessionAccess.authorize(
        context, useCloud: _useCloudOcr,
        cancelled: () => !mounted || _cancelOcr,
        allowEmbeddedText: pdf,
        sourceDescription: pdf ? 'चुनी PDF के पृष्ठ' : 'चुनी फोटो का हिस्सा',
      );

  Future<void> _runOcr(ImageSource source) {
    final hint = _ocrDocumentHint;
    return _runOcrJob(() async {
      final cloud = await _authorizeOcr();
      return OcrHelper.scanImage(source, hint: hint, cloud: cloud,
        review: (bytes) => reviewOcrPhoto(context, bytes));
    });
  }

  String _aiCurrent(String key) {
    switch (key) {
      case 'summon_status': return _summonStatus;
      case 'custody_status': return _custodyStatus;
      case 'disposal_status': return _disposalStatus;
      case 'pending_since_date': return _ocrDateText(_pendingSinceDate);
      default: return _ocrCurrent(OcrCandidate(key, '', '', 1));
    }
  }

  Future<void> _runTextEntry() async {
    if (!mounted || _scanning || _saving || _draftRestoreError || _recoveringCameraData ||
        (widget.existingCase != null && _loadedWitnessIds == null)) return;
    setState(() => _scanning = true);
    try {
      final result = await showDialog<CaseTextResult>(context: context,
        builder: (_) => CaseTextEntryDialog(learningStore: widget.readAccess?.learningStore));
      if (!mounted || result == null) return;
      if (result.requestAi) {
        // Existing AI review requires explicit provider/send confirmation.
        // The pasted text never goes to a provider automatically.
        final instruction = PairviAiDispatch.ocrReviewInstruction(result.sourceText);
        if (instruction != null) {
          await _openPairviAiReview(initialInstruction: instruction);
        }
        return;
      }
      if (!result.canFill) return;
      final original = result.proposal;
      // Existing remarks are not overwritten; append explicit new lines.
      final old = _remarksCtrl.text.trim();
      final fields = [
        for (final v in original.fields)
          if (v.key == 'remarks' && old.isNotEmpty)
            PairviAiValue(v.key, [...old.split('\n'),
              ...v.value.split('\n').where((line) => !old.split('\n').contains(line))].join('\n'),
              v.evidence,0)
          else v,
      ];
      await _applyPairviAi(PairviAiSelection(original, PairviAiCase(fields,original.people),
        cloud:false), fromText:true, recognitionWarnings:result.warnings, learningSource:result.sourceText);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _runPairviAi() async {
    if (!mounted || _scanning || _saving || _draftRestoreError ||
        (widget.existingCase != null && _loadedWitnessIds == null)) return;
    setState(() => _scanning = true);
    try {
      await _openPairviAiReview();
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<bool> _openPairviAiReview({String initialInstruction = '',
    List<PairviAiAttachment> attachments = const [],
    UnifiedOcrMode? ocrMode, OcrAiEvidence? ocrEvidence,
  }) async {
    if (!mounted || _saving) return false;
    final result = await Navigator.of(context).push<PairviAiScreenResult>(
      MaterialPageRoute(builder: (_) => PairviAiScreen(
        caseOnly: true,
        initialInstruction: initialInstruction,
        initialAttachments: attachments,
        initialOcrMode: ocrMode,
        initialOcrEvidence: ocrEvidence,
        sendInitialInstruction: ocrEvidence != null,
        preferAiReview: initialInstruction.isNotEmpty,
        aiContext: PairviAiContext(
          form: PairviAiForm.caseDraft,
          currentValues: {
            for (final key in PairviAiRegistry.fields.keys) key: _aiCurrent(key),
          },
          caseIdentity: {
            for (final key in PairviAiRegistry.identityFields) key: _aiCurrent(key),
          },
        ),
      )));
    if (!mounted || result?.selection == null) return false;
    await _applyPairviAi(result!.selection!);
    return true;
  }

  Future<void> _importCnr() async {
    if (_saving || _scanning || _cnrImporting || _recoveringCameraData || _draftRestoreError ||
        (widget.existingCase != null && _loadedWitnessIds == null)) return;
    final cnr = CnrCaseImport.normalizeCnr(_cnrCtrl.text);
    if (cnr == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('16 अक्षर/अंक वाला सही CNR नंबर दर्ज करें।')));
      return;
    }
    final existingCnr = widget.existingCase?.cnrNo.trim().toUpperCase() ?? '';
    if (existingCnr.isNotEmpty && existingCnr != cnr) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('सुरक्षित मुकदमे के CNR से अलग केस आयात नहीं कर सकते।')));
      return;
    }
    setState(() => _cnrImporting = true);
    try {
      final lookup = widget.readAccess?.lookupCnr;
      final data = lookup != null
          ? await lookup(cnr)
          : await Navigator.push<CnrCaseImport>(context,
              MaterialPageRoute(builder: (_) => CnrLookupScreen(cnr: cnr)));
      if (!mounted || data == null || _saving ||
          CnrCaseImport.normalizeCnr(_cnrCtrl.text) != cnr) return;

      if (data.fields['cnr'] != cnr) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('खोले गए केस का CNR दर्ज CNR से मेल नहीं खाता।')));
        return;
      }

      // A partially filled or saved case must not silently become another case.
      for (final key in ['case_no', 'crime_no', 'year']) {
        final old = _ocrTextFields[key]!.text.trim();
        final incoming = data.fields[key];
        final same = incoming == null || old == incoming ||
            (key != 'year' && SmartParserCore.canonicalNumber(old) != null &&
              SmartParserCore.canonicalNumber(old) == SmartParserCore.canonicalNumber(incoming));
        if (old.isNotEmpty && incoming != null && !same) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('मुकदमा/FIR की पहचान अलग है। पहले सही केस और पहचान जाँचें।')));
          return;
        }
      }

      final fields = <String, String>{};
      final current = <String, String>{};
      final selected = <String>{};
      const labels = {
        'cnr': 'CNR नंबर', 'case_no': 'मुकदमा संख्या',
        'crime_no': 'अपराध संख्या (FIR)', 'year': 'अपराध वर्ष',
        'thana': 'थाना', 'sections': 'अधिनियम और धाराएँ',
        'parties': 'पक्षकार', 'court': 'न्यायालय', 'next_date': 'तारीख पेशी',
        'registration_date': 'Registration Date → न्यायालय संज्ञान दिनांक',
      };
      for (final entry in data.fields.entries) {
        final key = entry.key;
        if (!labels.containsKey(key)) continue;
        // Court transfers remain in the existing court-transfer workflow.
        if (key == 'court' && widget.existingCase != null) continue;
        final old = switch (key) {
          'court' => _courtName == 'अन्य (मैन्युअल लिखें)' ? _customCourtCtrl.text : _courtName,
          'next_date' => _ocrDateText(_nextDate),
          'registration_date' => _cogDateCtrl.text.trim(),
          _ => _ocrTextFields[key]!.text.trim(),
        };
        if (old == entry.value) continue;
        fields[key] = entry.value;
        current[key] = old;
        if (key == 'next_date') {
          if (CnrCaseImport.selectDateByDefault(current: _nextDate,
              existingOrRestored: widget.existingCase != null || widget.initialDraft != null,
              manuallyEdited: _cnrDateEdited)) selected.add(key);
        } else if (key == 'registration_date') {
          // Registration is not proof of cognizance. Keep this optional
          // mapping unchecked even for a new record with an empty date.
          continue;
        } else if (old.isEmpty ||
            (key == 'court' && old == AppConstants.courts.first &&
             widget.existingCase == null && widget.initialDraft == null &&
             !_cnrCourtEdited)) {
          selected.add(key);
        }
      }

      final names = <String>[];
      final seen = _accusedDrafts.map((a) =>
          CnrCaseImport.nameKey(_personName(a.nameCtrl.text))).toSet();
      for (final name in data.accused) {
        if (seen.add(CnrCaseImport.nameKey(name))) names.add(name);
      }
      final selectedNames = <int>{
        if (widget.existingCase == null && _accusedDrafts.every((a) => a.nameCtrl.text.trim().isEmpty))
          for (var i = 0; i < names.length; i++) i,
      };
      final approved = await showDialog<bool>(context: context, builder: (ctx) =>
        StatefulBuilder(builder: (ctx, change) => AlertDialog(
          title: const Text('eCourts जानकारी की पुष्टि'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('केवल चुनी जानकारी आएगी। पहले से भरी तारीख बदलने के लिए स्वयं चुनें।'),
              if (data.missingFields.isNotEmpty)
                Text('कुछ जानकारी स्पष्ट नहीं मिली: ${data.missingFields.map((key) => labels[key] ?? key).join(', ')}। पुरानी जानकारी सुरक्षित रहेगी।'),
              Text(switch (data.source) {
                'DOM' => 'स्रोत: वेबसाइट की टेबल',
                'DOM+TEXT' => 'स्रोत: वेबसाइट की टेबल और उसी केस का दिखाई देने वाला टेक्स्ट',
                _ => 'स्रोत: वेबसाइट का दिखाई देने वाला टेक्स्ट',
              }),
              if (fields.containsKey('registration_date'))
                const Text('eCourts की Registration Date (पंजीकरण दिनांक) और वास्तविक संज्ञान दिनांक अलग हो सकते हैं। संज्ञान दिनांक में भरने से पहले न्यायालय के रिकॉर्ड से मिलाएँ। सिर्फ दोनों तारीखें एक होने की पुष्टि पर यह विकल्प चुनें।'),
              if (data.stage.isNotEmpty) Text('eCourts अवस्था (संदर्भ): ${data.stage}'),
              if (widget.existingCase != null && data.fields['court'] != null)
                Text('eCourts न्यायालय: ${data.fields['court']}। बदलाव के लिए स्थानांतरण दर्ज करें।'),
              for (final entry in fields.entries)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(labels[entry.key]!),
                  subtitle: Text('${current[entry.key]!.isEmpty ? 'खाली' : current[entry.key]} → ${entry.value}'),
                  value: selected.contains(entry.key),
                  onChanged: (value) => change(() {
                    if (value == true) { selected.add(entry.key); }
                    else { selected.remove(entry.key); }
                  }),
                ),
              if (names.isNotEmpty)
                const Text('अभियुक्तों के नाम मूल भाषा में हैं। पहचान और ज़मानत/हिरासत की स्थिति स्वयं सत्यापित करें। समान नाम वाले अलग व्यक्तियों को मैन्युअल जोड़ें।'),
              for (var i = 0; i < names.length; i++)
                CheckboxListTile(contentPadding: EdgeInsets.zero,
                  title: Text(names[i]), value: selectedNames.contains(i),
                  onChanged: (value) => change(() {
                    if (value == true) { selectedNames.add(i); }
                    else { selectedNames.remove(i); }
                  })),
              if (fields.isEmpty && names.isEmpty)
                const Text('कोई नई आयात योग्य जानकारी नहीं मिली।'),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द')),
            FilledButton(onPressed: selected.isEmpty && selectedNames.isEmpty ? null :
              () => Navigator.pop(ctx, true), child: const Text('फॉर्म में भरें')),
          ],
        )));
      if (!mounted || approved != true || _saving ||
          CnrCaseImport.normalizeCnr(_cnrCtrl.text) != cnr) return;
      setState(() {
        for (final key in selected) {
          final value = fields[key]!;
          final auditKey = key == 'registration_date' ? 'cognizance_date' : key;
          _ocrSources.remove(auditKey);
          _markRecognized(auditKey, 'ecourts', value, '${data.source}: ${labels[key]}', 0);
          // Only the expressly selected source fields can teach the parser;
          // registration date is never used as a cognizance training label.
          const learningLabels = {'cnr':'cnr number','case_no':'case number',
            'crime_no':'fir number','year':'अपराध वर्ष','next_date':'next hearing date','sections':'sections'};
          if (learningLabels.containsKey(key)) {
            _rememberCaseSource('${learningLabels[key]}: $value');
          }
          if (key == 'registration_date') {
            _cogDateCtrl.text = value;
          } else if (key == 'next_date') {
            _nextDate = CnrCaseImport.parseDate(value);
            _cnrDateEdited = true;
          } else if (key == 'court') {
            _cnrCourtEdited = true;
            if (AppConstants.courts.contains(value)) {
              _courtName = value;
            } else {
              _courtName = 'अन्य (मैन्युअल लिखें)';
              _customCourtCtrl.text = value;
            }
          } else {
            _ocrTextFields[key]!.text = value;
          }
        }
        if (selectedNames.isNotEmpty) {
          for (final person in _accusedDrafts.where((a) => a.nameCtrl.text.trim().isEmpty).toList()) {
            _accusedDrafts.remove(person);
            _retireControllers([person.nameCtrl]);
          }
          final already = _accusedDrafts.map((a) =>
              CnrCaseImport.nameKey(_personName(a.nameCtrl.text))).toSet();
          for (final i in selectedNames) {
            if (already.add(CnrCaseImport.nameKey(names[i]))) {
              _accusedDrafts.add(_AccusedDraft(name: names[i]));
            }
          }
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('जानकारी फॉर्म में भरी गई। जाँचकर केस सुरक्षित करें।')));
    } finally {
      if (mounted) setState(() => _cnrImporting = false);
    }
  }

  Future<void> _applyPairviAi(PairviAiSelection selection, {bool fromText = false,
    List<String> recognitionWarnings = const [], String learningSource = ''}) async {
    if (!mounted || _saving) return;
    final originalCase = CaseFormParser.proposal(selection.original);
    final selectedCase = CaseFormParser.proposal(selection.selected);
    if (originalCase == null || selectedCase == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('अपराध संख्या और वर्ष का मेल नहीं है; मूल दस्तावेज़ से जाँचें।')));
      return;
    }
    final existing = widget.existingCase;
    const identity = ['case_no','crime_no','year','cnr','thana'];
    final current = {for (final key in identity) key: _aiCurrent(key)};
    if (originalCase.conflictsWith(current)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('AI प्रस्ताव और खुले केस की पहचान अलग है। इसे नए केस में खोलें।')));
      return;
    }
    final fields = selectedCase.fields.where((v) {
      if (!(fromText && v.key == 'remarks' && v.value.trim().isNotEmpty) &&
          PairviAiRegistry.normalize(v.key, v.value) != v.value) return false;
      if (existing != null && identity.contains(v.key) && _aiCurrent(v.key).trim().isNotEmpty) return false;
      if (v.key == 'court' && existing != null) return false;
      if (v.key == 'disposal_status' && existing != null && existing.disposalStatus != 'लंबित') return false;
      if (v.key == 'pending_since_date') {
        final d = DateTime.tryParse(v.value);
        return d != null && !d.isAfter(DateTime.now());
      }
      return PairviAiRegistry.options.containsKey(v.key) ||
        _ocrCanApply(OcrCandidate(v.key, v.value, v.evidence, 1));
    }).toList();
    final identities = <String>{
      for (final a in _accusedDrafts) 'accused|${_ocrNameKey(a.nameCtrl.text)}',
      for (final w in _witnessDrafts) 'witness|${_ocrNameKey(w.nameCtrl.text)}',
    };
    String personIdentity(PairviAiPerson person) {
      final details = PersonDetails.fromMap({for (final field in person.details) field.key: field.value});
      final pno = person.value('pno');
      return details.combined(LegalAliasParser.withPno(person.name.value, pno.isEmpty ? null : pno));
    }
    final existingNames = <String>{
      for (final a in _accusedDrafts)
        if (a.nameCtrl.text.trim().isNotEmpty) 'accused|${_ocrNameKey(LegalAliasParser.withoutPno(_personName(a.nameCtrl.text)))}',
      for (final w in _witnessDrafts)
        if (w.nameCtrl.text.trim().isNotEmpty) 'witness|${_ocrNameKey(LegalAliasParser.withoutPno(_personName(w.nameCtrl.text)))}',
    };
    final people = selectedCase.people.where((person) =>
        (person.kind == 'accused' || person.kind == 'witness') &&
        (!fromText || existingNames.add('${person.kind}|${_ocrNameKey(person.name.value)}')) &&
        identities.add('${person.kind}|${_ocrNameKey(personIdentity(person))}')).toList();
    if (fields.isEmpty && people.isEmpty) {
      if (selectedCase.fields.isNotEmpty || selectedCase.people.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('कोई सुरक्षित नया फ़ील्ड नहीं मिला। समान पहचान या संरक्षित फ़ील्ड स्वयं जाँचें।')));
      }
      return;
    }
    final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(fromText ? 'टेक्स्ट से मिली जानकारी जाँचें' : 'AI बदलाव की अंतिम पुष्टि'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('केवल चुनी हुई जानकारी फॉर्म में आएगी। यह अभी डेटाबेस में सुरक्षित नहीं होगी। पुराने और नए मान मिलाएँ।'),
          if (fromText)
            Text('${fields.length} फ़ील्ड · ${people.where((p) => p.kind == 'accused').length} अभियुक्त · '
              '${people.where((p) => p.kind == 'witness').length} साक्षी',
              key: const ValueKey('case.text.review.summary')),
          for (final warning in recognitionWarnings) Text(warning,
            style: fromText ? TextStyle(color: Theme.of(ctx).colorScheme.error) : null),
          if (existing != null) const Text('खुले मुकदमे से दस्तावेज का संबंध स्वयं सत्यापित करें।'),
          for (final v in fields) ListTile(dense: true,
            title: Text(PairviAiRegistry.fields[v.key] ?? v.key),
            subtitle: Text('${_aiCurrent(v.key).isEmpty ? "खाली" : _aiCurrent(v.key)} → ${v.value}\n${v.page > 0 ? "पृष्ठ ${v.page}: " : "स्रोत: "}${v.evidence}')),
          for (final person in people)
            Text([
              '${person.kind == "accused" ? "अभियुक्त" : "साक्षी"}: ${personIdentity(person)}',
              if (fromText && person.value('phone').isNotEmpty) 'मोबाइल: ${person.value('phone')}',
              if (fromText && person.value('role').isNotEmpty) 'भूमिका: ${person.value('role')}',
            ].join('\n')),
          if (fields.length != selectedCase.fields.length || people.length != selectedCase.people.length)
            Text(fromText ? 'संरक्षित फ़ील्ड, समान नाम या अमान्य मान छोड़े गए हैं। समान नाम वाले अलग व्यक्ति को स्वयं जाँचकर जोड़ें।' : 'संरक्षित फ़ील्ड / समान पूरी पहचान / अमान्य मान छोड़े गए हैं।'),
        ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('फॉर्म में भरें')),
      ],
    ));
    if (!mounted || approved != true || _saving) return;
    if (fromText) {
      _rememberCaseSource(learningSource);
      if (learningSource.isNotEmpty && !_typedLearningSources.contains(learningSource)) {
        if (_typedLearningSources.length >= 20) _typedLearningSources.removeAt(0);
        _typedLearningSources.add(learningSource);
      }
    }
    else {
      for (final field in fields) { _rememberCaseSource(field.evidence); }
    }
    setState(() {
      for (final v in fields) {
        _ocrSources.remove(v.key);
        _markRecognized(v.key, fromText ? 'text' : 'ai', v.value, v.evidence, v.page);
        final ctrl = _ocrTextFields[v.key];
        if (ctrl != null) { ctrl.text = v.value; continue; }
        switch (v.key) {
          case 'court':
            if (AppConstants.courts.contains(v.value)) { _courtName = v.value; }
            else { _courtName = 'अन्य (मैन्युअल लिखें)'; _customCourtCtrl.text = v.value; }
            break;
          case 'stage': _caseStage = v.value; break;
          case 'file_category': _fileCategory = v.value; break;
          case 'next_date': _nextDate = DateTime.parse(v.value); break;
          case 'summon_status': _summonStatus = v.value; break;
          case 'custody_status': _custodyStatus = v.value; break;
          case 'disposal_status': _disposalStatus = v.value; break;
          case 'pending_since_date': _pendingSinceDate = DateTime.parse(v.value); break;
        }
      }
      // Replace only the initial unused person placeholders for this local
      // paste route; preserve every nonempty or saved person.
      if (fromText && people.any((p) => p.kind == 'witness')) {
        final empty = _witnessDrafts.where((w) => w.id == null && w.nameCtrl.text.trim().isEmpty && w.phoneCtrl.text.trim().isEmpty).toList();
        for (final w in empty) {
          _witnessDrafts.remove(w);
          _retireControllers([w.nameCtrl,w.roleCtrl,w.phoneCtrl]);
        }
      }
      if (fromText && people.any((p) => p.kind == 'accused') && widget.existingCase == null) {
        final empty = _accusedDrafts.where((a) => a.nameCtrl.text.trim().isEmpty).toList();
        for (final a in empty) { _accusedDrafts.remove(a); _retireControllers([a.nameCtrl]); }
      }
      for (final p in people) {
        final details = PersonDetails.fromMap({for (final v in p.details) v.key: v.value});
        if (p.kind == 'accused') {
          _accusedDrafts.add(_AccusedDraft(name: p.name.value, details: details));
        } else {
          _witnessDrafts.add(_WitnessDraft(name: LegalAliasParser.withPno(p.name.value, p.value('pno')),
            details: details, role: p.value('role'), phone: p.value('phone')));
        }
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(fromText ? 'टेक्स्ट की जानकारी फॉर्म में है। जाँचकर सुरक्षित करें।' : 'AI जानकारी फॉर्म में है। मूल स्रोत से जाँचकर सुरक्षित करें।')));
  }

  void _reportOcrProgress(int completed, int total) {
    if (!mounted || _cancelOcr) throw const OcrScanCancelled();
    setState(() => _ocrProgress = (completed: completed, total: total));
  }

  Future<void> _showOcrSource(OcrPagePreview preview, OcrCandidate candidate, {
    OcrPagePreview? continuation,
  }) async {
    final region = preview.lines[OcrPagePreview.lineKey(candidate.rawLine)];
    var bytes = preview.bytes;
    var cropped = false;
    if (region != null) {
      final image = await OcrImageTools.decode(bytes);
      try {
        final area = ui.Rect.fromLTRB(region.left * image.width,
          region.top * image.height, region.right * image.width, region.bottom * image.height);
        final page = ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
        if (!area.isEmpty && area.overlaps(page)) {
          bytes = await OcrImageTools.crop(image, area.inflate(9));
          cropped = true;
        }
      } finally {
        image.dispose();
      }
    }
    if (!mounted) return;
    String? retryText;
    var reading = false;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
      builder:(ctx,refresh)=>AlertDialog(
      title: Text('स्रोत पृष्ठ ${candidate.page}'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!cropped) const Text('पूरा पृष्ठ देखें और नीचे लिखी पंक्ति मिलाएँ।'),
        InteractiveViewer(child: Image.memory(bytes)),
        SelectableText(candidate.rawLine),
        if (retryText != null) ...[
          const Text('स्थानीय पुनः पहचान (केवल तुलना, अपने आप कोई कॉलम नहीं बदलेगा)'),
          SelectableText(retryText!),
        ],
        if (continuation != null) ...[
          Text('जारी स्रोत पृष्ठ ${candidate.continuedPage}'),
          InteractiveViewer(child: Image.memory(continuation.bytes)),
        ],
      ])),
      actions: [
        TextButton(onPressed:reading ? null : () async {
          refresh(()=>reading=true);
          try {
            // Only the displayed local crop; no cloud call and no automatic fill.
            final chosen = cropped ? bytes : await reviewOcrPhoto(ctx,bytes);
            if (chosen == null || !ctx.mounted) return;
            final recognized = await LocalOcrService.recognize(chosen);
            if (ctx.mounted) refresh(()=>retryText=recognized.rawText.trim().isEmpty ? 'पाठ नहीं मिला।' : recognized.rawText);
          } catch (_) {
            if (ctx.mounted) refresh(()=>retryText='स्थानीय पुनः पहचान नहीं हुई। अधिक साफ हिस्सा चुनें।');
          } finally {
            if(ctx.mounted) refresh(()=>reading=false);
          }
        },child:Text(reading ? 'पहचान जारी…' : 'इस हिस्से को दोबारा पढ़ें')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('बंद करें')),
      ],
    )));
  }

  Future<OcrDraft?> _chooseCasePages(OcrDraft result) async {
    final selected = <int>{};
    final pages = await showDialog<Set<int>>(context:context,
      builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
        title:const Text('अलग मुकदमों के पृष्ठ मिले'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('केवल एक मुकदमे के संबंधित पृष्ठ चुनें। बाकी पृष्ठ इस फॉर्म में नहीं आएँगे।'),
          for(var page=1;page<=result.pageCount;page++)
            CheckboxListTile(title:Text('पृष्ठ ${result.sourcePageNumbers.isEmpty ? page : result.sourcePageNumbers[page-1]}'),
              subtitle:Text(result.candidates.where((c)=>c.page==page &&
                const {'cnr','case_no','crime_no','year'}.contains(c.key)).map((c)=>c.value).toSet().join(' • ')),
              value:selected.contains(page),onChanged:(v)=>refresh(() {
                if(v==true){selected.add(page);}else{selected.remove(page);}
              })),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('रद्द')),
          FilledButton(onPressed:selected.isEmpty || selected.length==result.pageCount ? null : ()=>Navigator.pop(ctx,selected),
            child:const Text('चुने पृष्ठ जाँचें')),
        ],
      )));
    if(pages==null) return null;
    final draft=result.selectPages(pages);
    if(CaseFormParser.multipleCases(draft.candidates)) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('चुने पृष्ठों में अभी भी अलग मुकदमे हैं।')));
      return null;
    }
    return draft;
  }

  Future<void> _runOcrJob(Future<OcrDraft?> Function() scan) async {
    if (!mounted || _scanning || _saving) return;
    setState(() {
      _scanning = true;
      _cancelOcr = false;
      _ocrProgress = null;
    });
    var retry = false;
    try {
      final scanned = await scan();
      if (!mounted || scanned == null || _cancelOcr) return;
      var result = scanned;
      if (_ocrProgress != null) setState(() => _ocrProgress = null);
      if (CaseFormParser.multipleCases(result.candidates)) {
        final picked = await _chooseCasePages(result);
        if (!mounted || picked == null || _cancelOcr) return;
        result = picked;
      }
      final mode = UnifiedOcrMode.parse(result.recognitionMode);
      if (mode.usesCloud &&
          (mode.allEngines || UnifiedOcrSession.needsFurtherReview(result))) {
        final evidence = OcrAiEvidence.fromDraft(result, form: PairviAiForm.caseDraft);
        final images = OcrAiEvidence.images(result);
        // Preserve original page mapping. Oversized or multi-page text-only
        // scans retain the existing review and explicit AI options.
        if (images.isNotEmpty || (result.pageCount == 1 && evidence.hasText)) {
          if (await _openPairviAiReview(
            initialInstruction: 'चुने दस्तावेज़ की जानकारी मूल से मिलाकर केस के कॉलम में प्रस्तावित करें।',
            attachments: images, ocrMode: mode, ocrEvidence: evidence)) return;
          if (!mounted || _cancelOcr) return;
        }
      }
      final selected = <int>{};
      var rawTextCopied = false;
      final learnedLabels = await CaseParserLearning.read();
      if (!mounted || _cancelOcr) return;
      final sourceReadings = OcrAiEvidence.readings(result);
      final candidates = CaseFormParser.ocrFields([
        ...result.candidates,
        ...CaseParserLearning.supplements(sourceReadings, result.candidates, learnedLabels),
      ]);
      if (CaseFormParser.multipleCases(candidates)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:Text('अलग मुकदमे के पृष्ठ मिले। पृष्ठ अलग करके पहचानें।')));
        return;
      }
      final originalCandidates = candidates.toList();
      final manual = <int>{};
      final editedRows = <int>{};
      final personDocuments = {
        for (final candidate in candidates)
          if (candidate.isPerson) result.sourceDocuments[candidate.page - 1],
      };
      final previouslyUsed = <String>{
        for (final person in _witnessDrafts)
          if (person.ocrSource case final source?) source.document,
        for (final person in _accusedDrafts)
          if (person.ocrSource case final source?) source.document,
      };
      if (widget.existingCase?.id case final caseId?) {
        previouslyUsed.addAll(await DatabaseHelper.instance.findOcrPersonDocuments(
          caseId, personDocuments,
        ));
        if (!mounted) return;
      }
      final repeatedInputs = result.repeatedPhotoDocuments;
      final seenNames = <String>{};
      String nameKey(OcrCandidate row) =>
          '${row.key}|${_ocrNameKey(row.value)}';
      final repeatedNames = <String>{};
      for (final candidate in candidates.where((row) => row.isPerson)) {
        final key = nameKey(candidate);
        if (!seenNames.add(key)) repeatedNames.add(key);
      }
      bool duplicateSource(OcrCandidate row) {
        final id = result.sourceDocuments[row.page - 1];
        return previouslyUsed.contains(id) || repeatedInputs.contains(id);
      }
      final safeBulk = <int>{
        for (var i = 0; i < candidates.length; i++)
          if (candidates[i].isPerson && !candidates[i].alternative && !candidates[i].superseded &&
              _ocrCanApply(candidates[i]) &&
              _ocrCurrent(candidates[i]).isEmpty &&
              !duplicateSource(candidates[i]) &&
              !repeatedNames.contains(nameKey(candidates[i])))
            i,
      };
      selected.addAll(OcrDraft(candidates,result.rawText).suggestedScalarSelections(
        canFill: (c) => c.sourceType != 'explicit_label_fallback' && _ocrCanApply(c) && !OcrFieldAudit.legalDocumentFields.contains(c.key),
        isEmpty: (c) => _ocrCurrent(c).trim().isEmpty,
      ));
      selected.addAll(safeBulk);
      final witnessCount = candidates.where((row) => row.key == 'witness').length;
      final accusedCount = candidates.where((row) => row.key == 'accused').length;
      Future<void> editCandidate(BuildContext dialogContext, StateSetter refresh, {int? index}) async {
        final original = index == null ? null : candidates[index];
        final keys = <String>{..._ocrTextFields.keys, 'court', 'next_date', 'witness', 'accused'};
        var key = original?.key ?? 'crime_no';
        var value = original == null ? '' : _ocrPersonDetails(original).combined(LegalAliasParser.withPno(original.value, original.pno));
        var phone = original?.phone ?? '';
        var page = original?.page ?? 1;
        String? error;
        final edited = await showDialog<OcrCandidate>(context: dialogContext, builder: (editContext) =>
          StatefulBuilder(builder: (editContext, redraw) => AlertDialog(
            title: Text(index == null ? 'छूटी जानकारी भरें' : 'OCR जानकारी सुधारें'),
            content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (index == null) AppChoiceField<String>(
                id: 'case.ocr.missing_field', label: 'कौन सी जानकारी भरनी है?',
                value: key, options: keys.map((k) => AppChoiceOption(value: k, label: PrintedOcrParser.labels[k] ?? k)).toList(),
                onChanged: (v) { if (v != null) redraw(() => key = v); }),
              if (index == null && result.pageCount > 1) AppChoiceField<int>(
                id: 'case.ocr.source_page', label: 'स्रोत पृष्ठ', value: page,
                options: List.generate(result.pageCount, (i) => AppChoiceOption(value: i + 1, label: 'पृष्ठ ' + (i + 1).toString())),
                onChanged: (v) { if (v != null) redraw(() => page = v); }),
              if (result.previews[page] case final preview?)
                SizedBox(height: 160, child: InteractiveViewer(child: Image.memory(preview.bytes))),
              if (original != null) SelectableText(original.rawLine),
              TextFormField(initialValue: value, maxLines: 4, minLines: 1,
                decoration: InputDecoration(
                  labelText: key == 'witness' || key == 'accused'
                      ? 'नाम, पिता / संबंधित व्यक्ति का नाम व पूरा पता'
                      : PrintedOcrParser.labels[key] ?? key,
                  hintText: key == 'witness' || key == 'accused'
                      ? 'राम पिता मोहन निवासी ग्राम रामपुर थाना उदाहरणपुर जनपद उदाहरण' : null,
                ),
                onChanged: (v) => value = v),
              if (key == 'witness') TextFormField(initialValue: phone, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'मोबाइल नंबर (अलग)'),
                onChanged: (v) => phone = v),
              if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(editContext), child: const Text('रद्द')),
              FilledButton(onPressed: () {
                var clean = value.trim();
                final number = key == 'witness' ? LegalAliasParser.pno(clean) : null;
                final person = key == 'witness' || key == 'accused';
                final identity = person ? LegalAliasParser.parse(LegalAliasParser.withoutPno(clean)) : null;
                if (person && number != null) clean = LegalAliasParser.withoutPno(clean);
                if (key.endsWith('_date')) clean = PrintedOcrParser.date(clean) ?? '';
                final mobile = PrintedOcrParser.digits(phone.trim());
                final item = OcrCandidate(key, identity?.name ?? clean, original?.rawLine ?? 'मैन्युअल प्रविष्टि', original?.line ?? 1,
                  page: page, identity: identity, pno: number, role: original?.role,
                  phone: key == 'witness' && mobile.isNotEmpty ? mobile : null,
                  alternative: original?.alternative ?? false, sourceType: original?.sourceType ?? '', superseded: original?.superseded ?? false,
                  continuedPage: original?.continuedPage, continuedLine: original?.continuedLine);
                if (clean.isEmpty || !_ocrCanApply(item) || (key == 'witness' && mobile.isNotEmpty &&
                    !RegExp(r'^[6-9][0-9]{9}$').hasMatch(mobile))) {
                  redraw(() => error = 'मान या मोबाइल नंबर जाँचें।'); return;
                }
                Navigator.pop(editContext, item);
              }, child: const Text('लागू करें')),
            ],
          )));
        if (edited == null || !dialogContext.mounted) return;
        refresh(() {
          final i = index ?? candidates.length;
          if (index == null) { candidates.add(edited); manual.add(i); } else { candidates[i] = edited; editedRows.add(i); }
          if (!edited.isPerson) selected.removeWhere((j) => candidates[j].key == edited.key);
          else selected.removeWhere((j) => j != i && candidates[j].page == edited.page && candidates[j].key == edited.key && (edited.alternative || candidates[j].alternative) && (nameKey(candidates[j]) == nameKey(edited) || (edited.pno != null && edited.pno == candidates[j].pno)));
          selected.add(i);
        });
      }
      final aiInstruction = result.hasRecognizedText
          ? PairviAiDispatch.ocrReviewInstruction(result.rawText) : null;
      String? confirmed;
      do {
      confirmed = await showDialog<String>(context: context, builder: (ctx) =>
          StatefulBuilder(builder: (ctx, setDlg) => AlertDialog(
        title: const Text('OCR — जानकारी की पुष्टि'),
        content: SizedBox(width: 520, height: 420, child: ListView.builder(
          itemCount: candidates.length + 2,
          itemBuilder: (_, itemIndex) {
            if (itemIndex == 0) return Column(children: [
          const Text('स्पष्ट खाली फ़ील्ड और नए व्यक्ति पहले से चुने हैं। मूल दस्तावेज़ से मिलाएँ। पहले से भरी जानकारी स्वतः नहीं बदलेगी। केवल चुनी जानकारी भरेगी; रिकॉर्ड अभी सुरक्षित नहीं होगा।'),
          Text('पृष्ठ: ${result.pageCount} | चयनित: ${selected.length} / ${candidates.length}'),
          if (const ['case_no','crime_no','year','sections','court','next_date']
              .any((key)=>!candidates.any((c)=>c.key==key)))
            Text('छूटे कॉलम: ${const ['case_no','crime_no','year','sections','court','next_date']
                .where((key)=>!candidates.any((c)=>c.key==key)).map((key)=>PrintedOcrParser.labels[key] ?? key).join(', ')}। '
                'इनके लिए संबंधित हिस्से का साफ फोटो लेकर दोबारा पहचानें।'),
          for (final note in result.engineNotes.take(40)) Text(note),
          if (candidates.isEmpty) ...[
            const SizedBox(height: 8),
            Text(!result.hasRecognizedText
                ? 'फोटो से पढ़ने योग्य पाठ नहीं मिला।'
                : 'पाठ पढ़ा गया, लेकिन फ़ील्ड नहीं पहचान पाए।'),
            const Text('नीचे मूल पाठ जाँचें या छूटी जानकारी भरें। दोबारा स्कैन करते समय केवल कागज़ का हिस्सा चुनें और लिखावट सीधी रखें। स्क्रीनशॉट की जगह मूल फोटो या PDF चुनें, यदि उपलब्ध हो।'),
          ],
          if (witnessCount + accusedCount + result.unresolvedPersonRows > 0)
            Text('साक्षी: $witnessCount • अभियुक्त: $accusedCount • मैन्युअल जाँच: ${result.unresolvedPersonRows}'),
          if (candidates.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: safeBulk.isEmpty ? null : () => setDlg(() => selected.addAll(safeBulk.where((i) => !editedRows.contains(i)))),
                  child: const Text('सभी नए व्यक्ति चुनें'),
                ),
                TextButton(
                  onPressed: selected.isEmpty ? null : () => setDlg(selected.clear),
                  child: const Text('चयन हटाएँ'),
                ),
              ],
            ),
          TextButton.icon(onPressed: () => unawaited(editCandidate(ctx, setDlg)), icon: const Icon(Icons.add), label: const Text('छूटी जानकारी भरें')),
            ]);
              if (itemIndex == candidates.length + 1) {
                return ExpansionTile(
                  key: const ValueKey('ocr-raw-text'),
                  initiallyExpanded: candidates.isEmpty,
                  title: const Text('पहचाना गया पूरा मूल पाठ'),
                  children: [
                    TextButton.icon(
                      onPressed: !result.hasRecognizedText ? null : () async {
                        await Clipboard.setData(ClipboardData(text: result.rawText));
                        if (ctx.mounted) setDlg(() => rawTextCopied = true);
                      },
                      icon: Icon(rawTextCopied ? Icons.check : Icons.copy),
                      label: Text(rawTextCopied ? 'पाठ कॉपी हो गया' : 'पूरा पाठ कॉपी करें'),
                    ),
                    SelectableText(!result.hasRecognizedText ? 'पाठ नहीं मिला।' : result.rawText),
                  ],
                );
              }
              final index = itemIndex - 1;
              final c = candidates[index];
              final current = _ocrCurrent(c);
              final conflict = !c.isPerson && candidates.where((v) => v.key == c.key).map((v) => v.value).toSet().length > 1;
              final allowed = _ocrCanApply(c);
              final preview = result.previews[c.page];
              return Column(mainAxisSize: MainAxisSize.min, children: [CheckboxListTile(
                secondary: preview == null ? null : IconButton(
                  tooltip: 'मूल स्रोत देखें',
                  icon: const Icon(Icons.image_search),
                  onPressed: () => unawaited(_showOcrSource(
                    preview, c, continuation: result.previews[c.continuedPage],
                  )),
                ),
                controlAffinity: ListTileControlAffinity.trailing,
                value: selected.contains(index),
                title: Text('${PrintedOcrParser.labels[c.key]}: ${LegalAliasParser.withPno(c.value, c.pno)}'),
                subtitle: Text('पृष्ठ ${c.page}, पंक्ति ${c.line}: ${c.rawLine}\nविश्वसनीयता: अज्ञात'
                    '${c.sourceType == 'charge_sheet' ? "\nस्रोत: आरोपपत्र" : c.sourceType == 'fir' ? "\nस्रोत: FIR" : ""}'
                    '${c.superseded ? "\nआरोपपत्र को प्राथमिकता — यह पुराना FIR विकल्प है" : ""}'
                    '${c.alternative ? "\nवैकल्पिक OCR — मूल से मिलाएँ" : ""}'
                    '${c.phone != null ? "\nमोबाइल: ${c.phone}" : ""}'
                    '${c.role != null ? "\nभूमिका: ${c.role}" : ""}'
                    '${c.identity != null ? "\n${c.identity!.reviewText}\nचयन पर नाम, संबंध और पता एक ही संपादन योग्य कॉलम में भरेंगे।" : ""}'
                    '${c.continuedPage != null ? "\nजारी स्रोत: पृष्ठ ${c.continuedPage}, पंक्ति ${c.continuedLine}" : ""}'
                    '${OcrFieldAudit.legalDocumentFields.contains(c.key) ? "\nचयन पर केस के रिकॉर्ड इतिहास में दस्तावेज़ विवरण जुड़ेंगे।" : ""}'
                    '${conflict ? "\nएक से अधिक अलग मान — केवल एक चुनें" : ""}'
                    '${current.isNotEmpty ? "\nवर्तमान: $current" : ""}'
                    '${c.isPerson && duplicateSource(c) ? "\nयह दस्तावेज़ पहले इस्तेमाल हुआ है या इसी स्कैन में दोहराया गया है।" : ""}'
                    '${c.isPerson && repeatedNames.contains(nameKey(c)) ? "\nइसी स्कैन में समान नाम है। स्रोत देखकर अलग से चुनें।" : ""}'
                    '${!allowed ? "\nयह मान मैन्युअल जाँच के लिए है" : ""}'),
                onChanged: !allowed ? null : (checked) => setDlg(() {
                  if (checked != true) {
                    selected.remove(index);
                  } else {
                    if (!c.isPerson) {
                      selected.removeWhere((i) => candidates[i].key == c.key);
                    } else {
                      selected.removeWhere((i) => i != index && candidates[i].page == c.page && candidates[i].key == c.key &&
                        (c.alternative || candidates[i].alternative) &&
                        (nameKey(candidates[i]) == nameKey(c) || (c.pno != null && c.pno == candidates[i].pno)));
                    }
                    selected.add(index);
                  }
                }),
              ), TextButton.icon(onPressed: () => unawaited(editCandidate(ctx, setDlg, index: index)), icon: const Icon(Icons.edit), label: const Text('सुधारें'))]);
            },
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'retry'), child: const Text('दोबारा स्कैन')),
          if (aiInstruction != null)
            TextButton(key: const ValueKey('case-ocr-ai-review'),
              onPressed: () => Navigator.pop(ctx, 'ai'), child: const Text('AI से पाठ जाँचें')),
          FilledButton(onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, 'apply'),
              child: Text(selected.any((i) => candidates[i].isPerson) ? 'चुने व्यक्ति जोड़ें' : 'चुनी जानकारी भरें')),
        ],
      )));
      if (confirmed == 'ai' && mounted && aiInstruction != null) {
        if (await _openPairviAiReview(initialInstruction: aiInstruction)) return;
      }
      } while (mounted && confirmed == 'ai');
      retry = confirmed == 'retry';
      if (!mounted || confirmed != 'apply') return;
      final confirmedAt = DateTime.now().toUtc();
      setState(() {
        for (var i = 0; i < candidates.length; i++) {
          if (selected.contains(i) && _ocrCanApply(candidates[i])) {
            _applyOcrCandidate(candidates[i], result, confirmedAt, manual: manual.contains(i), original: editedRows.contains(i) && i < originalCandidates.length ? originalCandidates[i] : null);
            if (!manual.contains(i) && !candidates[i].isPerson) {
              _rememberCaseSource(originalCandidates[i].rawLine);
            }
          }
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('OCR जानकारी फॉर्म में भरी गई। जाँचकर ही सुरक्षित करें।')),
      );
    } on OcrScanCancelled {
      // The scanner releases its files and returns without applying any fields.
    } on LocalOcrException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } on CloudOcrException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } on PdfOcrException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('OCR सफल नहीं हुआ। अधिकतम 20 पृष्ठ / 20 MB प्रति फाइल। दोबारा स्कैन करें या मैन्युअल जानकारी भरें।')),
        );
      }
    } finally {
      if (mounted) setState(() {
        _scanning = false;
        _ocrProgress = null;
        if (!retry) _ocrDocumentHint = OcrDocumentHint.automatic;
      });
      if (mounted && retry) unawaited(_runOcrJob(scan));
    }
  }

  Future<void> _pickProformaDate(TextEditingController ctrl) async {
    final first = DateTime(1900), last = DateTime(2100, 12, 31);
    final value = CnrCaseImport.parseDate(ctrl.text) ?? DateTime.now();
    final initial = value.isBefore(first) ? first : value.isAfter(last) ? last : value;
    final picked = await showDatePicker(context: context, initialDate: initial,
      firstDate: first, lastDate: last);
    if (picked != null && mounted) {
      setState(() => ctrl.text = AppConstants.toYmd(picked));
    }
  }


  Future<void> _pickAttachment(bool fromCamera) async {
    try {
      late String srcPath;
      String name = '';
      String type = 'image';

      if (fromCamera) {
        final img = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 80,
        );
        if (!mounted || img == null) return;
        srcPath = img.path;
        name = p.basename(img.path);
      } else {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
        );
        if (!mounted || res == null || res.files.isEmpty) return;
        final selectedPath = res.files.single.path;
        if (selectedPath == null) return;
        srcPath = selectedPath;
        name = p.basename(res.files.single.name);
        type = name.toLowerCase().endsWith('.pdf') ? 'pdf' : 'image';
      }

      if (!await File(srcPath).exists()) {
        throw Exception('चुनी गई फ़ाइल उपलब्ध नहीं है');
      }
      if (!mounted) return;

      final stored = await DatabaseHelper.instance.stageVaultAttachment(
        sourcePath: srcPath,
        fileName: name,
        fileType: type,
      );
      if (!mounted) {
        await DatabaseHelper.instance.discardPendingVaultAttachment(stored.vaultId!);
        return;
      }

      setState(() {
        _pendingAttachments.add({
          'name': stored.fileName,
          'path': stored.filePath,
          'type': stored.fileType,
          'storageKind': 'vault',
          'vaultId': stored.vaultId!,
        });
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('फ़ाइल सफलतापूर्वक जोड़ी गई')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('फ़ाइल जोड़ने में समस्या: $e')),
        );
      }
    }
  }

  Future<String?> _askAttachmentName(String currentName) async {
    final extension = p.extension(currentName);
    var enteredName = p.basenameWithoutExtension(currentName);
    return await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('फ़ाइल का नाम बदलें'),
        content: TextFormField(
          initialValue: enteredName,
          onChanged: (value) => enteredName = value,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: 'नया नाम',
            suffixText: extension.isEmpty ? null : extension,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () {
              final value = enteredName.trim();
              if (value.isEmpty ||
                  value.contains('/') ||
                  value.contains(String.fromCharCode(92)) ||
                  value == '.' ||
                  value == '..') {
                return;
              }
              Navigator.pop(ctx, '$value$extension');
            },
            child: const Text('सुरक्षित करें'),
          ),
        ],
      ),
    );
  }

  Future<void> _renamePendingAttachment(Map<String, String> attachment) async {
    final oldName = attachment['name'] ?? '';
    final newName = await _askAttachmentName(oldName);
    if (!mounted || newName == null || newName == oldName) return;
    final oldPath = attachment['path'];
    if (oldPath == null || oldPath.isEmpty) return;
    try {
      var newPath = oldPath;
      if (attachment['storageKind'] != 'vault') {
        final oldFile = File(oldPath);
        if (!await oldFile.exists()) {
          throw Exception('फ़ाइल फ़ोन में उपलब्ध नहीं है');
        }
        newPath = p.join(p.dirname(oldPath), newName);
        if (newPath != oldPath && await File(newPath).exists()) {
          throw Exception('इस नाम की फ़ाइल पहले से मौजूद है');
        }
        if (newPath != oldPath) await oldFile.rename(newPath);
      }
      final vaultId = attachment['vaultId'];
      if (attachment['storageKind'] == 'vault') {
        if (vaultId == null || vaultId.isEmpty) {
          throw StateError('अटैचमेंट का recovery journal नहीं मिला।');
        }
        await DatabaseHelper.instance.renameStagedVaultAttachment(vaultId, newName);
      }
      if (!mounted) return;
      setState(() {
        attachment['name'] = newName;
        attachment['path'] = newPath;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('फ़ोटो / PDF का नाम बदल दिया गया')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('नाम नहीं बदला जा सका: $e')),
        );
      }
    }
  }

  Future<void> _renameSavedAttachment(AttachmentItem attachment) async {
    if (attachment.id == null) return;
    final newName = await _askAttachmentName(attachment.fileName);
    if (!mounted || newName == null || newName == attachment.fileName) return;
    final oldPath = attachment.filePath;
    final oldFile = File(oldPath);
    var newPath = oldPath;
    var moved = false;
    try {
      if (attachment.storageKind != 'vault' && await oldFile.exists()) {
        newPath = p.join(p.dirname(oldPath), newName);
        if (newPath != oldPath && await File(newPath).exists()) {
          throw Exception('इस नाम की फ़ाइल पहले से मौजूद है');
        }
        if (newPath != oldPath) {
          await oldFile.rename(newPath);
          moved = true;
        }
      }
      final updated = await DatabaseHelper.instance.renameAttachment(
        attachment.id!,
        newName,
        newPath,
      );
      if (updated != 1) {
        throw StateError('अटैचमेंट रिकॉर्ड अपडेट नहीं हुआ');
      }
      if (!mounted) return;
      setState(() {
        _savedAttachments = _savedAttachments.map((item) {
          if (item.id != attachment.id) return item;
          return AttachmentItem(
            id: item.id,
            caseId: item.caseId,
            fileName: newName,
            filePath: newPath,
            fileType: item.fileType,
            storageKind: item.storageKind,
            vaultId: item.vaultId,
          );
        }).toList();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('फ़ोटो / PDF का नाम बदल दिया गया')),
      );
    } catch (e) {
      if (moved) {
        try {
          await File(newPath).rename(oldPath);
        } catch (_) {}
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('नाम नहीं बदला जा सका: $e')),
        );
      }
    }
  }

  Future<void> _removeSavedAttachment(AttachmentItem attachment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('अटैचमेंट हटाएँ?'),
        content: Text('क्या "${attachment.fileName}" को इस मुकदमे से हटाना चाहते हैं?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रहने दें')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('हटाएँ')),
        ],
      ),
    );
    if (confirmed != true || attachment.id == null) return;
    try {
      final deleted = await DatabaseHelper.instance.deleteAttachment(attachment.id!);
      if (!mounted) return;
      if (deleted != 1) throw StateError('अटैचमेंट रिकॉर्ड नहीं मिला');
      setState(() => _savedAttachments.removeWhere((a) => a.id == attachment.id));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('अटैचमेंट हटा दिया गया')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('अटैचमेंट नहीं हटाया जा सका: $e')),
        );
      }
    }
  }

  Future<void> _openSavedAttachment(AttachmentItem attachment) async {
    try {
      var openPath = attachment.filePath;
      if (attachment.storageKind == 'vault') {
        final preview = await AttachmentVaultService.instance.createPreview(
          vaultPath: attachment.filePath,
          originalFileName: attachment.fileName,
        );
        // External viewers may continue reading after OpenFilex returns. Keep
        // the private preview until the next startup cleanup instead.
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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('फ़ाइल खोलने में समस्या: $e')),
        );
      }
    }
  }

  Future<void> _showDuplicateCasesDialog(
    List<CaseModel> duplicates,
  ) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('डुप्लीकेट मुकदमा रोक दिया गया'),
        content: SizedBox(
          width: double.maxFinite,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'इस CNR या पूरी मुकदमा-पहचान से मेल खाने वाला रिकॉर्ड पहले से मौजूद है। '
                    'सुरक्षा के लिए सेव रोक दिया गया है। रिकॉर्ड अपने-आप merge नहीं होंगे।',
                  ),
                  const SizedBox(height: 8),
                  ...duplicates.map((duplicate) {
                    final thana = duplicate.thana.isEmpty
                        ? 'उपलब्ध नहीं'
                        : duplicate.thana;
                    final cnr = duplicate.cnrNo.isEmpty
                        ? 'उपलब्ध नहीं'
                        : duplicate.cnrNo;
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.warning_amber_rounded),
                        title: Text(
                          'मुकदमा ${duplicate.mukadmaNo}/${duplicate.year}',
                        ),
                        subtitle: Text(
                          'अपराध संख्या: ${duplicate.crimeNo}\n'
                          'थाना: $thana\n'
                          'न्यायालय: ${duplicate.courtName}\n'
                          'CNR: $cnr\n'
                          'रिकॉर्ड ID: ${duplicate.id ?? '—'}',
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('समझ गया'),
          ),
        ],
      ),
    );
  }

  List<OcrFieldAudit> _ocrAuditForSave(
    CaseModel item,
    List<_AccusedDraft> accused,
    List<_WitnessDraft> witnesses,
  ) {
    final fields = item.toMap();
    final entries = <OcrFieldAudit>[];
    for (final entry in _ocrSources.entries) {
      if (OcrFieldAudit.legalDocumentFields.contains(entry.key)) {
        entries.add(OcrFieldAudit(entry.key, entry.value, entry.value.accepted));
        continue;
      }
      if (entry.key == 'parties' && _partiesCtrl.text.trim().isEmpty) continue;
      final value = fields[OcrFieldAudit.caseColumns[entry.key]]?.toString();
      if (value == null || value.isEmpty) continue;
      entries.add(OcrFieldAudit(entry.key, entry.value, {'value': value}));
    }

    void addPerson(String field, OcrSourceSelection? source, int row,
        Map<String, String> values) {
      if (source == null) return;
      entries.add(OcrFieldAudit(
        field, source,
        {for (final key in source.accepted.keys) if (values.containsKey(key)) key: values[key]!},
        personRow: row,
      ));
    }

    for (var i = 0; i < accused.length; i++) {
      final person = accused[i];
      addPerson('accused', person.ocrSource, i + 1, {
        'value': _personName(person.nameCtrl.text), ..._personDetails(person.nameCtrl.text).toMap(),
      });
    }
    for (var i = 0; i < witnesses.length; i++) {
      final person = witnesses[i];
      final role = person.roleCtrl.text.trim();
      addPerson('witness', person.ocrSource, i + 1, {
        'value': _personName(person.nameCtrl.text),
        'role': role.isEmpty ? 'साक्षी' : role,
        'phone': person.phoneCtrl.text.trim(),
        ..._personDetails(person.nameCtrl.text).toMap(),
      });
    }
    return entries;
  }

  Future<String?> _askOcrCorrectionReason() {
    var reason = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('OCR से मिली जानकारी में सुधार'),
          content: TextField(
            autofocus: true,
            maxLength: 500,
            decoration: const InputDecoration(labelText: 'सुधार का कारण'),
            onChanged: (text) => update(() => reason = text.trim()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('वापस')),
            FilledButton(
              onPressed: reason.isEmpty ? null : () => Navigator.pop(ctx, reason),
              child: const Text('पुष्टि करें'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_scanning || _saving) return;
    if (widget.existingCase != null && _loadedWitnessIds == null) return;
    if (_recoveringCameraData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('कैमरे से वापस आ रही फ़ोटो की जाँच पूरी होने दें।')),
      );
      return;
    }
    // Collapsed sections may be outside the viewport; required values must
    // still be checked directly, not only through mounted FormFields.
    final partial=widget.existingCase!=null;
    if ((!partial&&[_mukadmaCtrl,_crimeCtrl,_yearCtrl,_sectionsCtrl]
            .any((field)=>field.text.trim().isEmpty)) ||
        (partial&&!CaseRegisterTools.validPartialIdentity(
          thana:_thanaCtrl.text,crimeNo:_crimeCtrl.text,
          year:int.tryParse(SmartParserCore.digits(_yearCtrl.text.trim())),cnr:_cnrCtrl.text))) {
      _showSection(_identityTitle, _identitySectionKey);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('मुकदमे की जानकारी के जरूरी फ़ील्ड भरें।')),
      );
      return;
    }
    if (!partial && _courtName == 'अन्य (मैन्युअल लिखें)' &&
        _customCourtCtrl.text.trim().isEmpty) {
      _showSection(_courtTitle, _courtSectionKey);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('न्यायालय का नाम लिखें।')));
      return;
    }
    if (_priority != 'normal' && _priorityReason.trim().isEmpty) {
      _showSection(_courtTitle, _courtSectionKey);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('जरूरी या कम प्राथमिकता का कारण लिखें।')));
      return;
    }
    if (_saving || _formKey.currentState?.validate() != true) return;
    final year = int.tryParse(SmartParserCore.digits(_yearCtrl.text.trim()));
    final crime = CaseFormParser.crime(_crimeCtrl.text);
    final docketRaw = _mukadmaCtrl.text.trim();
    final caseNo = SmartParserCore.caseNumber(docketRaw) ??
        (widget.existingCase?.mukadmaNo == docketRaw ? docketRaw : null);
    final cnr = SmartParserCore.cnr(_cnrCtrl.text);
    if ((_crimeCtrl.text.trim().isNotEmpty && (crime == null ||
          (_crimeCtrl.text.contains('/') && (crime.year == null || crime.year != year?.toString())))) ||
        (_mukadmaCtrl.text.trim().isNotEmpty && caseNo == null) ||
        (_cnrCtrl.text.trim().isNotEmpty && cnr == null)) {
      _showSection(_identityTitle, _identitySectionKey);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('मुकदमा संख्या, अपराध संख्या/वर्ष और CNR मूल दस्तावेज़ से जाँचें।')));
      return;
    }
    if ((!partial||_yearCtrl.text.trim().isNotEmpty)&&!CaseRegisterTools.validYear(year)) {
      _showSection(_identityTitle, _identitySectionKey);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('वैध अपराध वर्ष लिखें; अज्ञात हो तो ड्राफ्ट में रखें।')));
      return;
    }
    setState(() => _saving = true);

    final validAccused = _accusedDrafts.where((a) => _personName(a.nameCtrl.text).isNotEmpty).toList();
    final partiesText = _partiesCtrl.text.trim().isNotEmpty
        ? _partiesCtrl.text.trim()
        : (validAccused.isNotEmpty
            ? 'राज्य बनाम ${validAccused.map((a) => _personName(a.nameCtrl.text)).join(', ')}'
            : (partial?'':'राज्य बनाम अज्ञात'));

    final model = CaseModel(
      id: widget.existingCase?.id,
      thana: _thanaCtrl.text.trim(),
      mukadmaNo: caseNo ?? '',
      crimeNo: crime?.serial ?? '',
      year: year??0,
      sections: _sectionsCtrl.text.trim(),
      parties: partiesText,
      courtName: _courtName == 'अन्य (मैन्युअल लिखें)' ? _customCourtCtrl.text.trim() : _courtName,
      caseStage: _caseStage,
      nextDate: _nextDate == null ? '' : AppConstants.toYmd(_nextDate!),
      prosecutionOfficer: _officerCtrl.text.trim(),
      fileCategory: _fileCategory,
      summonStatus: _summonStatus,
      custodyStatus: _custodyStatus,
      disposalStatus: _disposalStatus,
      priority: _priority,
      priorityReason: _priorityReason.trim(),
      pendingSinceDate: _pendingSinceDate == null ? '' : AppConstants.toYmd(_pendingSinceDate!),
      disposalNote: _disposalNoteCtrl.text.trim(),
      chargesheetDate: _csDateCtrl.text.trim(),
      cognizanceDate: _cogDateCtrl.text.trim(),
      chargeFrameDate: _chargeDateCtrl.text.trim(),
      chiefExam: _chiefExamCtrl.text.trim(),
      crossExam: _crossExamCtrl.text.trim(),
      reExam: _reExamCtrl.text.trim(),
      remainingWitnesses: _remWitCtrl.text.trim(),
      nextAction: _nextActionCtrl.text.trim(),
      cnrNo: cnr ?? '',
      pairviDoneDate: widget.existingCase?.pairviDoneDate ?? '',
      suchnaTag: widget.existingCase?.suchnaTag ?? '',
      remarks: _remarksCtrl.text.trim(),
    );

    final validWitnesses = _witnessDrafts.where((w) => _personName(w.nameCtrl.text).isNotEmpty).toList();
    final pendingAttachments = _pendingAttachments.map((att) => AttachmentItem(
      caseId: model.id ?? 0,
      fileName: att['name']!,
      filePath: att['path']!,
      fileType: att['type']!,
      storageKind: att['storageKind'] ?? 'legacy',
      vaultId: att['vaultId'],
    )).toList();
    try {
      final missing = CaseRegisterTools.missingFields(model);
      if (missing.isNotEmpty) {
        final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('अधूरी जानकारी की पुष्टि'),
          content: Text('इन फ़ील्ड की जानकारी दर्ज नहीं है: ${missing.join(', ')}।\nरिकॉर्ड में अनुमानित जानकारी नहीं जोड़ी जाएगी। बाद में इन्हें पूरा करें।'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('वापस संपादित करें')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('अधूरी जानकारी सहित सुरक्षित करें')),
          ],
        ));
        if (confirmed != true || !mounted) return;
      }
      final duplicates =
          await DatabaseHelper.instance.findDuplicateCases(model);
      if (duplicates.isNotEmpty) {
        await _showDuplicateCasesDialog(duplicates);
        return;
      }
      if (!mounted) return;
      final ocrAudit = _ocrAuditForSave(model, validAccused, validWitnesses);
      String? correctionReason;
      if (ocrAudit.any((entry) => entry.corrected)) {
        correctionReason = await _askOcrCorrectionReason();
        if (correctionReason == null || !mounted) return;
      }
      await DatabaseHelper.instance.saveCaseWithRelatedData(
        item: model,
        expectedCase: widget.existingCase,
        ocrAudit: ocrAudit,
        recognizedSources: _confirmedSources(model),
        ocrCorrectionReason: correctionReason,
        sourceDraftId: _currentDraftId,
        accused: validAccused.map((a) => AccusedItem(
          caseId: model.id ?? 0, name: _personName(a.nameCtrl.text), custodyStatus: a.custody, details: _personDetails(a.nameCtrl.text),
        )).toList(),
        expectedWitnessIds: _loadedWitnessIds,
        witnesses: validWitnesses.map((w) => WitnessItem(
          id: w.id,
          caseId: model.id ?? 0, name: _personName(w.nameCtrl.text),
          role: w.roleCtrl.text.trim().isEmpty ? 'साक्षी' : w.roleCtrl.text.trim(),
          phone: w.phoneCtrl.text.trim(),
          details: _personDetails(w.nameCtrl.text),
          summonStatus: w.summonStatus,
          examStatus: w.examStatus,
        )).toList(),
        attachments: pendingAttachments,
      );
      _pendingAttachments.clear();
      // Learning runs only after the transaction succeeds and cannot turn a
      // committed record into a failed save if local storage is unavailable.
      try {
        final savedLearningFields = <String,String>{
          'case_no': model.mukadmaNo, 'crime_no': model.crimeNo,
          'year': model.year.toString(), 'cnr': model.cnrNo,
          'sections': model.sections, 'next_date': model.nextDate,
          'chargesheet_date': model.chargesheetDate,
          'cognizance_date': model.cognizanceDate, 'charge_date': model.chargeFrameDate,
          'court': model.courtName, 'thana': model.thana,
        };
        await CaseParserLearning.remember(_caseLearningSources, savedLearningFields,
            store: widget.readAccess?.learningStore).timeout(const Duration(seconds:3));
        await CaseTextEntry.learnReviewed(_typedLearningSources, savedLearningFields,
            store: widget.readAccess?.learningStore).timeout(const Duration(seconds:3));
      } catch (_) { /* Best effort, never roll back saved data. */ }
      if (!mounted) return;
      Navigator.pop(context, _currentDraftId == null ? true : 'activated');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('केस सुरक्षित नहीं हुआ: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  DateTime? _parsePendingSinceDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;
    final canonical = '${parsed.year.toString().padLeft(4, '0')}-'
        '${parsed.month.toString().padLeft(2, '0')}-'
        '${parsed.day.toString().padLeft(2, '0')}';
    if (canonical != value) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  Future<void> _pickPendingSinceDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final firstAllowedDate = DateTime(1900);
    final selectedDate = _pendingSinceDate;
    final initialDate = selectedDate == null
        ? today
        : selectedDate.isBefore(firstAllowedDate)
            ? firstAllowedDate
            : selectedDate.isAfter(today)
                ? today
                : selectedDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstAllowedDate,
      lastDate: today,
    );
    if (picked != null && mounted) {
      setState(() => _pendingSinceDate = DateTime(picked.year, picked.month, picked.day));
    }
  }
  Widget _entryTools() => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('जानकारी भरें', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            key: const ValueKey('case.text.fill'),
            onPressed: _scanning || _saving || _recoveringCameraData || _draftRestoreError ? null : _runTextEntry,
            icon: const Icon(Icons.content_paste), label: const Text('टेक्स्ट से भरें'),
          ),
          FilledButton.icon(
            key: const ValueKey('case.ai.fill'),
            onPressed: _scanning || _saving ? null : _runPairviAi,
            icon: const Icon(Icons.auto_awesome), label: const Text('AI से भरें'),
          ),
          OutlinedButton.icon(
            key: const ValueKey('case.ocr.open'),
            onPressed: _scanning || _saving ? null : () => setState(() => _showOcrTools = !_showOcrTools),
            icon: const Icon(Icons.document_scanner_outlined), label: const Text('फोटो / PDF पढ़ें'),
          ),
          OutlinedButton.icon(
            key: const ValueKey('case.manual.fill'),
            onPressed: _scanning || _saving ? null : () {
              setState(() => _showOcrTools = false);
              _showSection(_identityTitle, _identitySectionKey);
            },
            icon: const Icon(Icons.edit_outlined), label: const Text('खुद भरें'),
          ),
        ]),
        const Padding(padding: EdgeInsets.only(top: 8),
          child: Text('टेक्स्ट, AI या फोटो से मिली जानकारी पहले जाँचें, फिर सुरक्षित करें।')),
        if (_showOcrTools) ...[
          const Divider(height: 24),
          Text('दस्तावेज़ पहचान', style: Theme.of(context).textTheme.titleSmall),
          Wrap(spacing: 8, children: [
            ChoiceChip(key: const ValueKey('case-ocr-local-engine'),
              label: const Text('साझा OCR'), selected: !_useCloudOcr,
              onSelected: _scanning || _saving ? null : (_) => setState(() => _useCloudOcr = false)),
            ChoiceChip(key: const ValueKey('case-ocr-cloud-engine'),
              label: const Text('Cloud Vision'), selected: _useCloudOcr,
              onSelected: _scanning || _saving ? null : (_) => setState(() => _useCloudOcr = true)),
          ]),
          Text(_useCloudOcr ? 'Cloud पहचान अलग अनुमति से होगी।' :
            'स्कैन सेटिंग में चुना OCR मोड लागू होगा। PDF का मूल पाठ पहले पढ़ सकते हैं।'),
          AppChoiceGroup<OcrDocumentHint>(
            id: 'case.ocr.document_hint', label: 'किस तरह का पन्ना है?', value: _ocrDocumentHint,
            options: const [
              AppChoiceOption(value: OcrDocumentHint.automatic, label: 'अपने-आप पहचानें'),
              AppChoiceOption(value: OcrDocumentHint.witnessList, label: 'साक्षी सूची'),
              AppChoiceOption(value: OcrDocumentHint.accusedList, label: 'अभियुक्त सूची'),
            ],
            onChanged: _scanning || _saving ? null : (value) {
              if (value != null) setState(() => _ocrDocumentHint = value);
            },
            helperText: 'FIR और आरोपपत्र साथ हों तो अपने-आप पहचानें चुनें।',
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              key: const ValueKey('case.ocr.camera'),
              onPressed: _scanning || _saving ? null : () => _runOcr(ImageSource.camera),
              icon: const Icon(Icons.camera_alt), label: const Text('फोटो लें'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('case.ocr.photos'),
              onPressed: _scanning || _saving ? null : () {
                final hint = _ocrDocumentHint;
                unawaited(_runOcrJob(() async {
                  final cloud = await _authorizeOcr();
                  return OcrHelper.scanPhotos(hint: hint, cloud: cloud, onProgress: _reportOcrProgress, review: (bytes) => reviewOcrPhoto(context, bytes));
                }));
              },
              icon: const Icon(Icons.photo_library_outlined), label: const Text('फोटो चुनें'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('case.ocr.pdf'),
              onPressed: _scanning || _saving ? null : () {
                final hint = _ocrDocumentHint;
                unawaited(_runOcrJob(() async {
                  final cloud = await _authorizeOcr(pdf: true);
                  return OcrHelper.scanPdf(hint: hint, cloud: cloud, onProgress: _reportOcrProgress);
                }));
              },
              icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('PDF चुनें'),
            ),
            TextButton.icon(
              key: const ValueKey('case.ocr.settings'),
              onPressed: _scanning || _saving ? null : () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const CloudOcrSettingsScreen())),
              icon: const Icon(Icons.settings_outlined), label: const Text('स्कैन सेटिंग्स'),
            ),
          ]),
        ],
      ]),
    ),
  );

  void _showSection(String title, GlobalKey key) {
    if (!mounted) return;
    setState(() => _expandedSections.add(title));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext;
      if (mounted && target != null) {
        unawaited(Scrollable.ensureVisible(target,
          duration: const Duration(milliseconds: 200)));
      }
    });
  }

  // Keep section expansion in the form state, not in a recycled ListView
  // child or a nested animated ExpansionTile. Controller-backed values survive
  // collapse; a single scroll viewport keeps every section reachable.
  Widget _formSection({
    Key? sectionKey,
    required String title,
    String? help,
    String? status,
    required List<Widget> children,
  }) {
    final expanded = _expandedSections.contains(title);
    return Card(
      key: sectionKey ?? ValueKey('case-section-card-$title'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            key: ValueKey('case-form-section-$title'),
            tileColor: expanded ? Theme.of(context).colorScheme.primaryContainer : null,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: Text(title, style: Theme.of(context).textTheme.titleMedium),
            subtitle: status == null ? null : Text(status),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() {
                if (expanded) {
                  _expandedSections.remove(title);
                } else {
                  _expandedSections.add(title);
                }
              });
            },
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (help != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(help, style: Theme.of(context).textTheme.bodySmall),
                    ),
                  ...children,
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existingCase != null;
    final sections = <String, GlobalKey>{
      _identityTitle: _identitySectionKey,
      _peopleTitle: _peopleKey,
      _courtTitle: _courtSectionKey,
      _notesTitle: _notesKey,
      _extraTitle: _extraKey,
      _filesTitle: _filesKey,
    };
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(AppActionRegistry.label(isEdit ? 'case.edit' : 'case.create')),
        leading: BackButton(onPressed: _handleBack),
        actions: [
          PopupMenuButton<String>(
            key: const ValueKey('case-section-jump'),
            tooltip: 'सीधे भाग पर जाएँ',
            icon: const Icon(Icons.format_list_bulleted),
            enabled: !_saving && (!isEdit || _loadedWitnessIds != null),
            onSelected: (title) {
              FocusManager.instance.primaryFocus?.unfocus();
              _showSection(title, sections[title]!);
            },
            itemBuilder: (_) => [
              for (final title in sections.keys)
                PopupMenuItem(
                  value: title,
                  child: Text(title, softWrap: true),
                ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: FilledButton(
                key: const ValueKey('case-save'),
                onPressed: _saving || _draftRestoreError || _recoveringCameraData || (widget.existingCase != null && _loadedWitnessIds == null) ? null : _save,
                child: Text(isEdit
                    ? 'बदलाव सुरक्षित करें'
                    : widget.initialDraft == null
                        ? 'केस सुरक्षित करें'
                        : 'ड्राफ्ट को सक्रिय मुकदमा बनाएं'),
              ),
            ),
        ),
      ),
      body: isEdit && _loadedWitnessIds == null
        ? Center(child: Padding(
            padding: const EdgeInsets.all(16),
            child: _relatedLoadFailed
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('मुकदमे के अभियुक्त, साक्षी और दस्तावेज़ नहीं खुल सके। पुराने रिकॉर्ड की सुरक्षा के लिए संपादन रोका गया है।'),
                  OutlinedButton.icon(
                    onPressed: widget.existingCase?.id == null ? null : () {
                      setState(() => _relatedLoadFailed = false);
                      unawaited(_loadRelated(widget.existingCase!.id!));
                    },
                    icon: const Icon(Icons.refresh), label: const Text('फिर कोशिश करें')),
                ])
              : const CircularProgressIndicator(),
          ))
        : Form(
        key: _formKey,
        child: SingleChildScrollView(
          key: const ValueKey('case-form-scroll'),
          padding: const EdgeInsets.all(12),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            if (_ocrProgress case final progress?)
              ListTile(
                title: Text(_cancelOcr ? 'स्कैन रोका जा रहा है…' :
                    'OCR पृष्ठ ${progress.completed} / ${progress.total}'),
                subtitle: LinearProgressIndicator(value: progress.completed / progress.total),
                trailing: TextButton(
                  onPressed: _cancelOcr ? null : () => setState(() => _cancelOcr = true),
                  child: const Text('रोकें'),
                ),
              ),
            _entryTools(),
            _formSection(
              sectionKey: _identitySectionKey,
              title: _identityTitle,
              help: '* वाली जानकारी सुरक्षित करने के लिए जरूरी है।',
              children: [
                _field(_cnrCtrl, 'CNR नंबर (वैकल्पिक)'),
                OutlinedButton.icon(
                  key: const ValueKey('case.cnr_import'),
                  onPressed: _saving || _scanning || _cnrImporting ||
                      _recoveringCameraData || _draftRestoreError ||
                      (widget.existingCase != null && _loadedWitnessIds == null)
                      ? null : _importCnr,
                  icon: const Icon(Icons.search),
                  label: const Text('CNR से जानकारी प्राप्त करें'),
                ),
                const SizedBox(height: 12),
                _field(_mukadmaCtrl, widget.existingCase==null?'मुकदमा संख्या *':'मुकदमा संख्या', required: widget.existingCase==null),
                _field(_crimeCtrl, widget.existingCase==null?'अपराध संख्या (FIR) *':'अपराध संख्या (FIR)', required: widget.existingCase==null, keyboard: TextInputType.number),
                _field(_yearCtrl, widget.existingCase==null?'अपराध वर्ष *':'अपराध वर्ष', required: widget.existingCase==null, keyboard: TextInputType.number),
                _field(_thanaCtrl, 'थाना'),
                _field(_sectionsCtrl, widget.existingCase==null?'अधिनियम और धाराएँ *':'अधिनियम और धाराएँ', required: widget.existingCase==null),
                _field(_partiesCtrl, 'पक्षकार (राज्य बनाम अभियुक्त)'),
              ],
            ),
            _formSection(
              sectionKey: _peopleKey, title: _peopleTitle,
              status: '${_accusedDrafts.length} अभियुक्त · ${_witnessDrafts.length} साक्षी',
              help: 'नाम के साथ पिता / संबंधी और पूरा पता लिखें।',
              children: [
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text('अभियुक्त (${_accusedDrafts.length})', style: Theme.of(context).textTheme.titleMedium),
                    OutlinedButton.icon(
                      key: const ValueKey('case.accused.add'),
                      onPressed: _saving || _scanning ? null : () => setState(() => _accusedDrafts.add(_AccusedDraft())),
                      icon: const Icon(Icons.person_add_alt_1), label: const Text('अभियुक्त जोड़ें'),
                    ),
                  ]),
                  ...List.generate(_accusedDrafts.length, (i) {
                    final a = _accusedDrafts[i];
                    return Padding(
                      key: ObjectKey(a), padding: const EdgeInsets.only(top: 12, bottom: 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Expanded(child: Text('अभियुक्त ${i + 1}', style: Theme.of(context).textTheme.titleSmall)),
                          IconButton(
                            tooltip: 'अभियुक्त ${i + 1} हटाएँ', icon: const Icon(Icons.delete_outline),
                            onPressed: _saving || _scanning ? null : () => setState(() {
                              FocusManager.instance.primaryFocus?.unfocus();
                              _retireControllers([_accusedDrafts.removeAt(i).nameCtrl]);
                            }),
                          ),
                        ]),
                        TextField(
                          key: ValueKey('case.accused.$i.name'),
                          enabled: !_saving && !_scanning,
                          controller: a.nameCtrl, minLines: 2, maxLines: 5,
                          decoration: const InputDecoration(labelText: 'नाम, पिता / संबंधी और पूरा पता', border: OutlineInputBorder()),
                        ),
                        AppChoiceGroup<String>(
                          id: 'case.accused.$i.custody_status', label: 'इस अभियुक्त की स्थिति',
                          value: AppConstants.custodyOptions.contains(a.custody) ? a.custody : '',
                          options: [for(final value in AppConstants.custodyOptions) AppChoiceOption(value: value, label: value), const AppChoiceOption(value:'',label:'अज्ञात / दर्ज नहीं')],
                          onChanged: _saving || _scanning ? null : (value) { if (value != null) setState(() => a.custody = value); },
                        ),
                        if (i < _accusedDrafts.length - 1) const Divider(),
                      ]),
                    );
                  }),
                ]),
              ),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text('साक्षी (${_witnessDrafts.length})', style: Theme.of(context).textTheme.titleMedium),
                    OutlinedButton.icon(
                      key: const ValueKey('case.witness.add'),
                      onPressed: _saving || _scanning ? null : () => setState(() => _witnessDrafts.add(_WitnessDraft(role: 'PW-${_witnessDrafts.length + 1}'))),
                      icon: const Icon(Icons.person_add_alt_1), label: Text(AppActionRegistry.label('witness.add')),
                    ),
                  ]),
                  ...List.generate(_witnessDrafts.length, (i) {
                    final w = _witnessDrafts[i];
                    return Padding(
                      key: ObjectKey(w), padding: const EdgeInsets.only(top: 12, bottom: 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Expanded(child: Text('साक्षी ${i + 1}', style: Theme.of(context).textTheme.titleSmall)),
                          IconButton(
                            tooltip: 'साक्षी ${i + 1} हटाएँ', icon: const Icon(Icons.delete_outline),
                            onPressed: _saving || _scanning ? null : () => setState(() {
                              final removed = _witnessDrafts.removeAt(i);
                              FocusManager.instance.primaryFocus?.unfocus();
                              _retireControllers([removed.nameCtrl, removed.roleCtrl, removed.phoneCtrl]);
                            }),
                          ),
                        ]),
                        TextField(
                          key: ValueKey('case.witness.$i.name'),
                          enabled: !_saving && !_scanning,
                          controller: w.nameCtrl, minLines: 2, maxLines: 5,
                          decoration: const InputDecoration(labelText: 'नाम, पिता / संबंधी और पूरा पता', border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: ValueKey('case.witness.$i.phone'),
                          enabled: !_saving && !_scanning,
                          controller: w.phoneCtrl, keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(labelText: 'मोबाइल नंबर (वैकल्पिक)', border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: ValueKey('case.witness.$i.role'),
                          enabled: !_saving && !_scanning,
                          controller: w.roleCtrl,
                          decoration: const InputDecoration(labelText: 'साक्षी का क्रम / भूमिका', border: OutlineInputBorder()),
                        ),
                        AppChoiceGroup<String>(
                          id: 'case.witness.$i.exam_status', label: 'साक्षी की परीक्षा की स्थिति',
                          value: w.examStatus,
                          options: [for(final value in AppConstants.examStatuses) AppChoiceOption(value: value, label: value),const AppChoiceOption(value:'',label:'अज्ञात / दर्ज नहीं')],
                          helperText: 'रिकॉर्ड के अनुसार एक स्थिति चुनें।',
                          onChanged: _saving || _scanning ? null : (value) { if (value != null) setState(() => w.examStatus = value); },
                        ),
                        AppChoiceField<String>(
                          id: 'case.witness.$i.summon_status',
                          label: 'इस साक्षी के समन / वारंट की स्थिति',
                          value: w.summonStatus,
                          options: [
                            for (final status in AppConstants.summonStatuses)
                              AppChoiceOption(value: status, label: status),
                            if (!AppConstants.summonStatuses.contains(w.summonStatus))
                              AppChoiceOption(value: w.summonStatus, label: w.summonStatus.isEmpty?'अज्ञात / दर्ज नहीं':w.summonStatus),
                          ],
                          onChanged: _saving || _scanning ? null : (value) {
                            if (value != null) setState(() => w.summonStatus = value);
                          },
                        ),
                        if (i < _witnessDrafts.length - 1) const Divider(),
                      ]),
                    );
                  }),
                ]),
              ),
            ),

              ],
            ),
            _formSection(sectionKey: _courtSectionKey, title: _courtTitle,
              status: _nextDate == null ? 'अगली पेशी निर्धारित नहीं' : AppConstants.formatDisplayDate(AppConstants.toYmd(_nextDate!)),
              children: [
            _drop(
              'case.court',
              'न्यायालय *',
              _courtName,
              AppConstants.courts,
              (v) => setState(() { _courtName = v; _cnrCourtEdited = true; }),
              enabled: widget.existingCase == null || widget.existingCase!.courtName.trim().isEmpty,
            ),
            if (_courtName == 'अन्य (मैन्युअल लिखें)')
              _field(
                _customCourtCtrl,
                'न्यायालय का नाम मैन्युअल लिखें (जैसे: ACJM-IV / ASJ-VII) *',
                required: widget.existingCase==null,
                enabled: widget.existingCase == null || widget.existingCase!.courtName.trim().isEmpty,
              ),
            if (widget.existingCase != null)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'मौजूदा मुकदमे का न्यायालय बदलने के लिए इतिहास में स्थानांतरण दर्ज करें।',
                ),
              ),
            _drop('case.stage', AppFieldRegistry.label('stage'), _caseStage, AppConstants.stages, (v) => setState(() => _caseStage = v)),
            ListTile(
              key: const ValueKey('case.next_date'),
              shape: RoundedRectangleBorder(side: BorderSide(color: Theme.of(context).colorScheme.outline), borderRadius: BorderRadius.circular(12)),
              title: const Text('अगली नियत तारीख़ (अग्रिम तिथि)'),
              subtitle: Text(_nextDate == null ? 'अज्ञात / निर्धारित नहीं' : AppConstants.formatDisplayDate(AppConstants.toYmd(_nextDate!))),
              trailing: const Icon(Icons.calendar_month),
              onTap: _saving || _scanning ? null : () async {
                final first = DateTime(1900), last = DateTime(2100, 12, 31);
                final value = _nextDate ?? DateTime.now();
                final initial = value.isBefore(first) ? first : value.isAfter(last) ? last : value;
                final picked = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: last);
                if (picked != null && mounted) setState(() { _nextDate = picked; _cnrDateEdited = true; });
              },
            ),
            if (_nextDate != null) TextButton(onPressed: _saving || _scanning ? null : () => setState(() { _nextDate = null; _cnrDateEdited = true; }), child: const Text('तारीख अभी तय नहीं है')),
            const SizedBox(height: 12),
            _drop('case.file_category', AppFieldRegistry.label('file_category'), _fileCategory, AppConstants.fileCategories, (v) => setState(() => _fileCategory = v)),
            _drop('case.summon_status', AppFieldRegistry.label('summon_status'), _summonStatus, AppConstants.caseSummonStatuses, (v) => setState(() => _summonStatus = v)),
            _drop('case.custody_status', AppFieldRegistry.label('custody_status'), _custodyStatus, AppConstants.custodyOptions, (v) => setState(() => _custodyStatus = v)),
            _drop(
              'case.disposal_status',
              AppFieldRegistry.label('disposal_status'),
              _disposalStatus,
              widget.existingCase != null &&
                      AppConstants.disposalOptions.contains(widget.existingCase!.disposalStatus) &&
                      widget.existingCase!.disposalStatus != 'लंबित'
                  ? [widget.existingCase!.disposalStatus]
                  : AppConstants.disposalOptions,
              (v) => setState(() => _disposalStatus = v),
              enabled: widget.existingCase == null ||
                  !AppConstants.disposalOptions.contains(widget.existingCase!.disposalStatus) ||
                  widget.existingCase!.disposalStatus == 'लंबित',
            ),
            if (widget.existingCase != null &&
                AppConstants.disposalOptions.contains(widget.existingCase!.disposalStatus) &&
                widget.existingCase!.disposalStatus != 'लंबित')
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'पूर्व निस्तारण और उसका विवरण सुरक्षित है। बदलाव के लिए पहले कारण सहित मुकदमा फिर खोलें।',
                ),
              ),
            AppChoiceGroup<String>(
              id: 'case.priority', label: 'मुकदमे की प्राथमिकता',
              value: _priority,
              options: const [
                AppChoiceOption(value: 'high', label: 'जरूरी'),
                AppChoiceOption(value: 'normal', label: 'सामान्य'),
                AppChoiceOption(value: 'low', label: 'कम प्राथमिकता'),
              ],
              onChanged: _saving || _scanning ? null : (value) {
                if (value != null) setState(() => _priority = value);
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const ValueKey('case.priority_reason'),
              enabled: !_saving && !_scanning,
              initialValue: _priorityReason,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'प्राथमिकता का कारण (जरूरी / कम के लिए अनिवार्य)',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => _priorityReason = value,
              validator: (value) => _priority != 'normal' &&
                      (value == null || value.trim().isEmpty)
                  ? 'जरूरी या कम प्राथमिकता का कारण लिखें'
                  : null,
            ),
            const SizedBox(height: 10),
            ListTile(
              key: const ValueKey('case.pending_since_date'),
              contentPadding: EdgeInsets.zero,
              title: const Text('लंबित अवधि की आधार तारीख़ (वैकल्पिक)'),
              subtitle: Text(
                _pendingSinceDate == null
                    ? 'अज्ञात — अवधि की गणना नहीं होगी'
                    : AppConstants.formatDisplayDate(AppConstants.toYmd(_pendingSinceDate!)),
              ),
              trailing: const Icon(Icons.calendar_month),
              onTap: _saving || _scanning ? null : _pickPendingSinceDate,
            ),
            if (_pendingSinceDate != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _saving || _scanning ? null : () => setState(() => _pendingSinceDate = null),
                  icon: const Icon(Icons.clear),
                  label: const Text('आधार तारीख़ अज्ञात रखें'),
                ),
              ),
            _field(
              _disposalNoteCtrl,
              'सज़ा / निस्तारण विवरण (वैकल्पिक)',
              enabled: widget.existingCase == null ||
                  !AppConstants.disposalOptions.contains(widget.existingCase!.disposalStatus) ||
                  widget.existingCase!.disposalStatus == 'लंबित',
            ),
            ]),
            _formSection(sectionKey: _notesKey, title: _notesTitle, children: [
            _field(_officerCtrl, 'अभियोजन अधिकारी / पैरोकार'),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                'गवाह उपस्थित, जिरह पूर्ण',
                'समन तामील',
                'अभियुक्त अनुपस्थित, NBW',
                'पीठासीन अधिकारी अवकाश पर',
                'अंतिम बहस नियत',
              ].map((txt) => ActionChip(
                    label: Text(txt),
                    onPressed: _saving || _scanning ? null : () {
                      final cur = _remarksCtrl.text.trim();
                      _remarksCtrl.text = cur.isEmpty ? txt : '$cur; $txt';
                    },
                  )).toList(),
            ),
            const SizedBox(height: 6),
            _field(_remarksCtrl, 'पैरवी की टिप्पणी', maxLines: 9),

            // The eight officer-proforma fields have their own top-level
            // section, as before the nested expansion regression.
            ]),
            _formSection(
              sectionKey: _extraKey, title: _extraTitle,
              status: 'आरोपपत्र, संज्ञान और गवाही का विवरण',
              children: [
                _dateTile('chargesheet_date', 'आरोप पत्र प्रेषित दिनांक', _csDateCtrl),
                _dateTile('cognizance_date', 'मा0 न्यायालय संज्ञान दिनांक', _cogDateCtrl),
                _dateTile('charge_date', 'मा0 न्यायालय आरोप तय दिनांक', _chargeDateCtrl),
                _field(_chiefExamCtrl, 'मुख्य परीक्षा (संख्या / स्थिति)'),
                _field(_crossExamCtrl, 'प्रति परीक्षा (संख्या / स्थिति)'),
                _field(_reExamCtrl, 'पुनः परीक्षा'),
                _field(_remWitCtrl, 'शेष गवाह'),
                _field(_nextActionCtrl, 'अग्रिम कार्यवाही', maxLines: 3),
              ],
            ),

            // सीधा पत्रावली फ़ोटो / PDF अटैचमेंट
            _formSection(
              sectionKey: _filesKey, title: _filesTitle,
              status: '${_savedAttachments.length + _pendingAttachments.length} दस्तावेज़',
              children: [
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8, runSpacing: 8,
                      children: [
                        OutlinedButton.icon(onPressed: _saving || _scanning ? null : () => _pickAttachment(true), icon: const Icon(Icons.camera_alt), label: const Text('फोटो लें')),
                        OutlinedButton.icon(onPressed: _saving || _scanning ? null : () => _pickAttachment(false), icon: const Icon(Icons.attach_file), label: const Text('दस्तावेज़ चुनें')),
                      ],
                    ),
                    if (_savedAttachments.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      const Text('पहले से सुरक्षित फ़ोटो / PDF', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      ..._savedAttachments.map((a) => Card(
                            margin: const EdgeInsets.only(top: 4),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              ListTile(
                                leading: Icon(a.fileType == 'pdf' ? Icons.picture_as_pdf : Icons.image),
                                title: Text(a.fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
                                subtitle: const Text('खोलने के लिए टैप करें'),
                                onTap: _saving || _scanning ? null : () => _openSavedAttachment(a),
                              ),
                              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Wrap(
                                spacing: 8, runSpacing: 4, children: [
                                  TextButton.icon(
                                    icon: const Icon(Icons.edit_outlined), label: const Text('नाम बदलें'),
                                    onPressed: _saving || _scanning ? null : () => _renameSavedAttachment(a),
                                  ),
                                  TextButton.icon(
                                    icon: const Icon(Icons.delete_outline), label: const Text('हटाएँ'),
                                    onPressed: _saving || _scanning ? null : () => _removeSavedAttachment(a),
                                  ),
                                ],
                              )),
                            ]),
                          )),
                    ],
                    if (_pendingAttachments.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 6,
                          children: _pendingAttachments
                              .map((a) => InputChip(
                                    label: Text(a['name']!, maxLines: 2, overflow: TextOverflow.ellipsis),
                                    onPressed: () => _renamePendingAttachment(a),
                                    onDeleted: () {
                                      final messenger = ScaffoldMessenger.of(context);
                                      unawaited(() async {
                                        try {
                                          await _deletePendingAttachment(a);
                                          if (mounted) setState(() => _pendingAttachments.remove(a));
                                        } catch (error) {
                                          if (!mounted) return;
                                          messenger.showSnackBar(
                                            SnackBar(content: Text('अटैचमेंट सुरक्षित रूप से नहीं हटाई गई: $error')),
                                          );
                                        }
                                      }());
                                    },
                                  ))
                              .toList(),
                        ),
                      ),
              ],
            ),

            if (_draftRestoreError)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('इस ड्राफ्ट का डेटा पढ़ा नहीं जा सका। इसे सुरक्षित रखने के लिए अभी overwrite या activate नहीं किया जा सकता।',
                    style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
                ),
              ),
            if (!isEdit && !_draftRestoreError) ...[
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(10),
                  child: Text(
                    'अधूरी जानकारी को ड्राफ्ट में सुरक्षित किया जा सकता है। ड्राफ्ट सक्रिय मुकदमा/डैशबोर्ड की गिनती में शामिल नहीं होगा। नई फ़ोटो/PDF ड्राफ्ट में शामिल नहीं होतीं; केस सक्रिय करने के बाद जोड़ें।',
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: OutlinedButton.icon(
                  onPressed: _saving || _recoveringCameraData || _pendingAttachments.isNotEmpty ? null : _saveDraft,
                  icon: const Icon(Icons.save_as_outlined),
                  label: Text(widget.initialDraft == null ? 'ड्राफ्ट सुरक्षित करें' : 'ड्राफ्ट अपडेट करें'),
                ),
              ),
              const SizedBox(height: 8),
            ],
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _dateTile(String id, String label, TextEditingController ctrl) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ListTile(
            key: ValueKey('case.$id'),
            shape: RoundedRectangleBorder(side: BorderSide(color: Theme.of(context).colorScheme.outline), borderRadius: BorderRadius.circular(12)),
            title: Text(label),
            subtitle: Text(ctrl.text.isEmpty ? 'तारीख़ चुनें' : AppConstants.formatDisplayDate(ctrl.text)),
            trailing: const Icon(Icons.calendar_today),
            onTap: _saving || _scanning ? null : () => _pickProformaDate(ctrl),
          ),
          if (ctrl.text.isNotEmpty)
            Align(alignment: Alignment.centerRight, child: TextButton(
              key: ValueKey('case.$id.clear'),
              onPressed: _saving || _scanning ? null : () => setState(ctrl.clear),
              child: const Text('तारीख हटाएँ'),
            )),
        ]),
      );

  Widget _drop(
    String id,
    String label,
    String val,
    List<String> items,
    ValueChanged<String> onChanged, {
    bool enabled = true,
  }) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: AppChoiceField<String>(
          id: id, label: label,
          value: val,
          options: [for(final value in items) AppChoiceOption(value: value,
            label: AppFieldRegistry.optionLabel(id.split('.').last, value)),
            if(!items.contains('')) const AppChoiceOption(value:'',label:'अज्ञात / दर्ज नहीं')],
          onChanged: enabled && !_saving && !_scanning ? (v) { if (v != null) onChanged(v); } : null,
        ),
      );

  Widget _field(
    TextEditingController ctrl,
    String label, {
    bool required = false,
    TextInputType? keyboard,
    int maxLines = 1,
    bool enabled = true,
  }) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Keep long Hindi labels outside the floating border so they wrap
            // normally on narrow screens and cannot be clipped by the section.
            Text(label, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Semantics(label: label, child: TextFormField(
              key: ValueKey('case.${_ocrTextFields.entries.where((entry) => identical(entry.value, ctrl)).firstOrNull?.key ?? 'custom_court'}'),
              controller: ctrl,
              keyboardType: keyboard,
              textInputAction: maxLines == 1 ? TextInputAction.next : TextInputAction.newline,
              maxLines: maxLines,
              enabled: enabled && !_saving && !_scanning,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: false,
                constraints: BoxConstraints(minHeight: 48),
              ),
              validator: required ? (v) => (v == null || v.trim().isEmpty) ? 'अनिवार्य फ़ील्ड' : null : null,
            )),
          ],
        ),
      );
}
