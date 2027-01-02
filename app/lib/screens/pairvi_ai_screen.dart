import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/person_details.dart';
import '../services/pairvi_ai.dart';
import '../services/chatgpt_plan_service.dart';
import 'chatgpt_conversation_screen.dart';
import '../services/pairvi_ai_scan_upload.dart';
import '../services/pairvi_ai_fallback.dart';
import '../services/pairvi_ai_fusion.dart';
import 'pairvi_ai_policy_editor.dart';
import '../services/pairvi_ai_dispatch.dart';
import '../services/unified_ocr.dart';
import '../services/ocr_ai_evidence.dart';
import '../utils/printed_ocr_parser.dart';
import '../utils/case_extraction_identity.dart';
import 'ocr_session_access.dart';
import '../services/pairvi_ai_context.dart';
import '../services/universal_ai_catalog.dart';
import '../services/universal_ai_consensus.dart';
import '../services/universal_ai_gateway.dart';
import '../services/universal_ai_pairvi.dart';
import '../services/universal_ai_usage.dart';
import '../ui/app_actions.dart';
import '../utils/pdf_ocr_document.dart';
import '../utils/dak_page_selection.dart';
import 'ocr_photo_review.dart';
import 'pairvi_ai_settings_screen.dart';

export 'pairvi_ai_settings_screen.dart';

/// A reviewed subset, retaining the full proposal for case-identity checks.
class PairviAiSelection {
  const PairviAiSelection(
    this.original,
    this.selected, {
    required this.cloud,
    this.sourceLabels = const {},
  });
  final PairviAiCase original, selected;
  final bool cloud;

  /// Captured from the exact request attachment snapshot, never sent to AI.
  /// Global evidence page -> original document/page display label.
  final Map<int, String> sourceLabels;
}

class PairviAiScreenResult {
  const PairviAiScreenResult(
    this.plan, {
    this.selection,
    this.attachments = const [],
  });
  final PairviAiPlan plan;
  final PairviAiSelection? selection;
  final List<PairviAiAttachment> attachments;
}

enum _TurnStatus { waiting, complete, failed, stopped }

/// Retries and source review always use this snapshot, never the live composer.
class _AiRequest {
  _AiRequest({
    required this.instruction,
    required this.cloud,
    required this.segment,
    required List<PairviAiAttachment> attachments,
    required List<PairviAiHistoryTurn> history,
    this.localPlan,
    this.policy,
    this.ocrMode,
    this.ocrEvidence,
    this.universal = false,
  }) : attachments = List.unmodifiable(attachments),
       history = List.unmodifiable(history);
  final String instruction;
  final bool cloud;
  final int segment;
  final List<PairviAiAttachment> attachments;
  final List<PairviAiHistoryTurn> history;
  final PairviAiPlan? localPlan;
  final PairviAiPolicy? policy;
  final UnifiedOcrMode? ocrMode;
  final OcrAiEvidence? ocrEvidence;
  final bool universal;
}

class _AiTurn {
  _AiTurn(this.id, this.request);
  final int id;
  final _AiRequest request;
  PairviAiPlan? plan;
  _TurnStatus status = _TurnStatus.waiting;
  String message = '';
  String providerLabel = 'Gemini';
  final opened = <int>{};
  PairviAiPolicy? executionPolicy;
  OcrAiEvidence? evidence;
  bool modeLoaded = false;
  UnifiedOcrMode? selectedOcrMode;
  bool? usedCloud;
  bool get cloud => usedCloud ?? request.cloud;
  PairviFusionResult? fusion;
  List<PairviProviderResult> sourceResults = const [];
  List<String> providerNotes = const [];
  PairviProviderResult? recheck;
  List<UniversalAiRunResult<PairviAiPlan>> universalResults = const [];
}

class _UniversalSelection {
  const _UniversalSelection(this.entries, this.registry, this.mode,
      this.concurrencyLimit, this.replacementEntries, this.sendDocuments);
  final List<UniversalAiCatalogEntry> entries;
  final List<UniversalAiCatalogEntry> replacementEntries;
  final UniversalAiProviderRegistry registry;
  final UniversalAiExecutionMode mode;
  final int concurrencyLimit;
  final bool sendDocuments;
}

/// A session-only conversation. Form context stays on the phone; only explicit
/// operator messages and the displayed attachment set enter a cloud request.
class PairviAiScreen extends StatefulWidget {
  const PairviAiScreen({
    super.key,
    this.caseOnly = false,
    this.onOpenCase,
    this.allowedFields,
    this.personKind,
    this.initialInstruction = '',
    this.form = PairviAiForm.caseDraft,
    this.eventKind,
    this.aiContext,
    this.settingsStore,
    this.transport,
    this.universalStore,
    this.universalTransport,
    this.chatGptService,
    this.initialAttachments = const [],
    this.onDakRequest,
    this.onDakPlan,
    this.initialSourceAction,
    this.sendInitialInstruction = false,
    this.preferAiReview = false,
    this.initialOcrMode,
    this.initialOcrEvidence,
  });
  final bool caseOnly;
  final Future<bool> Function(PairviAiSelection selection)? onOpenCase;
  final Set<String>? allowedFields;
  final String? personKind;
  final String initialInstruction;
  final PairviAiForm form;
  final String? eventKind;
  final PairviAiContext? aiContext;
  final PairviAiSettingsStore? settingsStore;
  final PairviAiTransport? transport;
  final UniversalAiVaultStore? universalStore;
  final UniversalAiTransport? universalTransport;
  final ChatGptPlanService? chatGptService;
  final List<PairviAiAttachment> initialAttachments;

  /// Dak intake persists every source before sending and the entire plan
  /// before leaving this route. Other receiving forms keep their old contract.
  final Future<void> Function(String, List<PairviAiAttachment>)? onDakRequest;
  final Future<void> Function(PairviAiPlan, String, List<PairviAiAttachment>)?
  onDakPlan;
  final String? initialSourceAction;
  final bool sendInitialInstruction;
  final bool preferAiReview;
  final UnifiedOcrMode? initialOcrMode;
  final OcrAiEvidence? initialOcrEvidence;

  @override
  State<PairviAiScreen> createState() => _PairviAiScreenState();
}

class _PairviAiScreenState extends State<PairviAiScreen> {
  static const _voice = MethodChannel('court_pairvi/voice');
  static const _maxVisibleTurns = 12;
  late final TextEditingController _instruction;
  final _scroll = ScrollController();
  final _inputFocus = FocusNode();
  final _documents = <PairviAiAttachment>[];
  final _turns = <_AiTurn>[];
  bool _busy = false, _listening = false;
  int _voiceGeneration = 0, _requestGeneration = 0, _segment = 0, _nextId = 1;
  int _nextDocumentNumber = 1;
  String _notice = '', _language = 'hi-IN';
  PairviAiCancellation? _cancellation;
  _AiTurn? _activeTurn;
  PairviAiPolicy? _nextPolicy;
  bool _nextUniversal = false;
  late bool _explicitAiReview;

  bool get _disabled => _busy || _listening;
  PairviAiContext get _context =>
      widget.aiContext ??
      PairviAiContext(
        form: widget.form,
        allowedFields: widget.allowedFields,
        eventKind: widget.eventKind,
      );

  List<PairviAiHistoryTurn> get _history => [
    for (final turn in _turns)
      if (turn.request.segment == _segment &&
          turn.status == _TurnStatus.complete &&
          turn.plan?.action == PairviAiAction.caseDraft)
        PairviAiHistoryTurn(
          instruction: turn.request.instruction,
          plan: turn.plan!,
        ),
  ];

  @override
  void initState() {
    super.initState();
    _instruction = TextEditingController(text: widget.initialInstruction);
    _explicitAiReview = widget.preferAiReview;
    try {
      PairviAiClient.validateAttachments(widget.initialAttachments);
      _documents.addAll(widget.initialAttachments);
      _nextDocumentNumber = _documents.length + 1;
    } on PairviAiException catch (error) {
      _notice = error.message;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.initialSourceAction == 'pdf') {
        await _choosePdf();
      } else if (widget.initialSourceAction == 'camera') {
        await _choosePhoto(ImageSource.camera);
      } else if (widget.initialSourceAction == 'image') {
        await _choosePhoto(ImageSource.gallery);
      } else if (widget.sendInitialInstruction) {
        await _send();
      }
    });
  }

  @override
  void dispose() {
    _requestGeneration++;
    _cancellation?.cancel();
    if (_listening) {
      unawaited(_voice.invokeMethod<void>('cancel').catchError((Object _) {}));
    }
    _instruction.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  void _putPrompt(String prompt) {
    if (_disabled) return;
    setState(() {
      _instruction.text = prompt;
      _instruction.selection = TextSelection.collapsed(offset: prompt.length);
      _notice = 'ज़रूरी जानकारी लिखें या दस्तावेज़ जोड़ें, फिर भेजें।';
    });
    _inputFocus.requestFocus();
  }

  Future<void> _dictate() async {
    if (_disabled) return;
    final generation = ++_voiceGeneration;
    setState(() {
      _listening = true;
      _notice = '';
    });
    try {
      final text = await _voice.invokeMethod<String>('listen', {
        'language': _language,
      });
      if (!mounted ||
          generation != _voiceGeneration ||
          text == null ||
          text.trim().isEmpty)
        return;
      final next = [
        _instruction.text.trim(),
        text.trim(),
      ].where((v) => v.isNotEmpty).join('\n');
      if (next.length > PairviAiClient.maxInstructionChars) {
        throw const PairviAiException('निर्देश बहुत लंबा है।');
      }
      setState(() {
        _instruction.text = next;
        _instruction.selection = TextSelection.collapsed(offset: next.length);
      });
    } on PairviAiException catch (e) {
      if (mounted && generation == _voiceGeneration)
        setState(() => _notice = e.message);
    } catch (_) {
      if (mounted && generation == _voiceGeneration) {
        setState(
          () => _notice = 'फोन में speech recognition या भाषा उपलब्ध नहीं है, अथवा माइक्रोफोन अनुमति नहीं मिली। टेक्स्ट लिखें।',
        );
      }
    } finally {
      if (mounted && generation == _voiceGeneration)
        setState(() => _listening = false);
    }
  }

  Future<void> _stopDictation() async {
    if (_busy || !_listening) return;
    _voiceGeneration++;
    setState(() => _busy = true);
    try {
      await _voice
          .invokeMethod<void>('cancel')
          .timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _listening = false);
    } catch (_) {
      if (mounted)
        setState(
          () => _notice = 'आवाज़ रोकने की पुष्टि नहीं मिली। फिर रोकें या स्क्रीन से बाहर जाएँ।',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _personFieldLabel(String key) =>
      PersonDetails.labels[key] ??
      const {
        'phone': 'मोबाइल',
        'pno': 'PNO',
        'role': 'साक्षी की भूमिका',
      }[key] ??
      key;

  Future<void> _addDocument(PairviAiAttachment attachment) async {
    PairviAiClient.validateAttachments([..._documents, attachment]);
    await widget.onDakRequest?.call(_instruction.text, [
      ..._documents,
      attachment,
    ]);
    if (!mounted) return;
    // All old replies retain their own document order. Changed attachments
    // start a new history segment, avoiding cross-document page references.
    setState(() {
      _documents.add(attachment);
      _segment++;
      _notice =
          '${_documents.length} दस्तावेज़ जुड़े हैं। भेजने से पहले देख सकते हैं।';
    });
  }

  Future<void> _choosePhoto(ImageSource source) async {
    if (_disabled) return;
    setState(() => _busy = true);
    try {
      final picker = ImagePicker();
      final List<XFile> photos;
      if (source == ImageSource.gallery) {
        photos = await picker.pickMultiImage(imageQuality: 100);
      } else {
        final photo = await picker.pickImage(source: source, imageQuality: 100);
        photos = photo == null ? [] : [photo];
      }
      if (!mounted || photos.isEmpty) return;
      if (photos.length + _documents.length > PairviAiClient.maxAttachments) {
        throw const PairviAiException('एक साथ अधिकतम 6 फोटो या PDF जोड़ें।');
      }
      for (final photo in photos) {
        if (await photo.length() > 20000000)
          throw const PairviAiException('फोटो 20 MB से बड़ी है।');
        final bytes = await photo.readAsBytes();
        if (!mounted) return;
        final cropped = await reviewOcrPhoto(context, bytes);
        if (!mounted) return;
        if (cropped == null) continue;
        final attachment = await PairviAiScanUpload.photo(
          name: 'फोटो $_nextDocumentNumber',
          selectedPng: cropped,
          existing: _documents,
        );
        if (!mounted) return;
        await _addDocument(attachment);
        _nextDocumentNumber++;
      }
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } catch (_) {
      if (mounted) setState(() => _notice = 'फोटो नहीं पढ़ी जा सकी।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choosePdf() async {
    if (_disabled) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        allowMultiple: true,
        withData: false,
      );
      if (!mounted || picked == null || picked.files.isEmpty) return;
      if (picked.files.length + _documents.length >
          PairviAiClient.maxAttachments) {
        throw const PairviAiException('एक साथ अधिकतम 6 फोटो या PDF जोड़ें।');
      }
      for (final pickedFile in picked.files) {
        final path = pickedFile.path;
        if (path == null)
          throw const PairviAiException('चुनी PDF उपलब्ध नहीं है।');
        final file = File(path);
        if (widget.form == PairviAiForm.dak) {
          final pages = await _chooseDakPdfPages(file);
          if (!mounted) return;
          if (pages == null) continue;
          final attachment = await PairviAiScanUpload.pdfSubset(
            name: 'PDF $_nextDocumentNumber',
            file: file,
            selectedPages: pages,
            existing: _documents,
            isCancelled: () => !mounted,
          );
          if (!mounted) return;
          await _addDocument(attachment);
          _nextDocumentNumber++;
          continue;
        }
        final length = await file.length();
        if (length < 5 || length > PairviAiClient.maxFileBytes) {
          throw const PairviAiException(
            'सभी दस्तावेज़ मिलाकर अधिकतम 7 MB जोड़ें।',
          );
        }
        final bytes = await file.readAsBytes();
        if (bytes.length < 5 ||
            bytes.length > PairviAiClient.maxFileBytes ||
            String.fromCharCodes(bytes.take(5)) != '%PDF-') {
          throw const PairviAiException('मान्य PDF चुनें।');
        }
        if (!mounted) return;
        await pdfrxFlutterInitialize();
        PdfDocument? pdf;
        try {
          pdf = await PdfDocument.openData(bytes);
          if (pdf.isEncrypted ||
              pdf.pages.isEmpty ||
              pdf.pages.length > PairviAiClient.maxDocumentPages) {
            throw const PairviAiException(
              'बिना पासवर्ड वाली 1–20 पृष्ठ की PDF चुनें।',
            );
          }
          if (!mounted) return;
          await _addDocument(
            PairviAiAttachment(
              name: 'PDF ${_nextDocumentNumber++}',
              bytes: bytes,
              mimeType: 'application/pdf',
              pages: pdf.pages.length,
            ),
          );
        } finally {
          await pdf?.dispose();
        }
      }
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } catch (_) {
      if (mounted)
        setState(() => _notice = 'PDF नहीं खुली या पासवर्ड सुरक्षित है।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<int>?> _chooseDakPdfPages(File file) async {
    if (await file.length() > PdfOcrDocument.maxFileBytes) {
      throw const PairviAiException('स्रोत PDF का आकार 20 MB तक होना चाहिए।');
    }
    await pdfrxFlutterInitialize();
    PdfDocument? pdf;
    late final int count;
    try {
      pdf = await PdfDocument.openFile(file.path);
      if (pdf.isEncrypted || pdf.pages.isEmpty) {
        throw const PairviAiException('बिना पासवर्ड वाली PDF चुनें।');
      }
      count = pdf.pages.length;
    } finally {
      await pdf?.dispose();
    }
    if (!mounted) return null;
    final remaining =
        PairviAiClient.maxDocumentPages -
        _documents.fold<int>(0, (total, document) => total + document.pages);
    if (remaining < 1)
      throw const PairviAiException('AI पृष्ठ सीमा पूरी हो गई है।');
    final form = GlobalKey<FormState>();
    final controller = TextEditingController();
    try {
      return await showDialog<List<int>>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('AI के लिए PDF पृष्ठ चुनें'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'कुल $count पृष्ठ। अधिकतम $remaining पृष्ठ चुनें। केवल चुने पृष्ठों की स्थानीय प्रति बनेगी।',
                  ),
                  TextFormField(
                    controller: controller,
                    key: const ValueKey('pairvi-ai-dak-pages'),
                    decoration: const InputDecoration(
                      labelText: 'पृष्ठ, जैसे 1-2, 21',
                    ),
                    validator: (value) {
                      try {
                        final pages = parseDakPages(
                          value ?? '',
                          pageCount: count,
                        );
                        if (pages.length > remaining)
                          return 'अधिकतम $remaining पृष्ठ चुनें।';
                        return null;
                      } on FormatException catch (error) {
                        return error.message;
                      }
                    },
                  ),
                  const Text(
                    'इसके बाद प्रति देख सकते हैं। AI को भेजने की पुष्टि अलग से होगी।',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(
                    ctx,
                    parseDakPages(controller.text, pageCount: count),
                  );
                }
              },
              child: const Text('प्रति बनाएँ'),
            ),
          ],
        ),
      );
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
  }

  Future<void> _chooseAttachments() async {
    if (_disabled) return;
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text('अधिकतम 6 फाइल · कुल 7 MB · कुल 20 पृष्ठ'),
              ),
              ListTile(
                key: const ValueKey('ai.document.camera'),
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('फोटो लें'),
                onTap: () => Navigator.pop(ctx, 'camera'),
              ),
              ListTile(
                key: const ValueKey('ai.document.photo'),
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('फोटो चुनें'),
                subtitle: const Text('एक साथ कई फोटो चुन सकते हैं'),
                onTap: () => Navigator.pop(ctx, 'photo'),
              ),
              ListTile(
                key: const ValueKey('ai.document.pdf'),
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: const Text('PDF चुनें'),
                onTap: () => Navigator.pop(ctx, 'pdf'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || kind == null) return;
    if (kind == 'pdf') {
      await _choosePdf();
    } else {
      await _choosePhoto(
        kind == 'camera' ? ImageSource.camera : ImageSource.gallery,
      );
    }
  }

  static (PairviAiAttachment, int)? _source(
    List<PairviAiAttachment> documents,
    int globalPage,
  ) {
    var page = globalPage;
    for (final doc in documents) {
      if (page >= 1 && page <= doc.pages) return (doc, page);
      page -= doc.pages;
    }
    return null;
  }

  static String _sourceLabel(List<PairviAiAttachment> documents, int page) {
    final source = _source(documents, page);
    return source == null
        ? 'मूल पृष्ठ $page'
        : '${source.$1.name} · ${source.$1.sourcePages.isEmpty ? 'पृष्ठ' : 'मूल पृष्ठ'} ${source.$1.originalPage(source.$2)}';
  }

  Future<void> _previewSource(
    List<PairviAiAttachment> documents,
    int page,
  ) async {
    final source = _source(documents, page);
    if (source == null) return;
    await _previewDocument(source.$1, source.$2);
  }

  Future<void> _previewDocument(PairviAiAttachment doc, [int page = 1]) async {
    Uint8List? bytes;
    PdfDocument? pdf;
    try {
      if (doc.mimeType == 'application/pdf') {
        await pdfrxFlutterInitialize();
        pdf = await PdfDocument.openData(doc.bytes);
        bytes = await PdfOcrDocument.renderPage(
          pdf.pages[page - 1],
          maxSide: 1800,
        );
      } else {
        bytes = doc.bytes;
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            '${doc.name} · ${doc.sourcePages.isEmpty ? 'पृष्ठ' : 'मूल पृष्ठ'} ${doc.originalPage(page)}',
          ),
          content: SizedBox(
            width: 600,
            height: MediaQuery.sizeOf(ctx).height * .5,
            child: InteractiveViewer(maxScale: 6, child: Image.memory(bytes!)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('बंद करें'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _notice = 'स्रोत पृष्ठ नहीं खुला।');
    } finally {
      await pdf?.dispose();
    }
  }

  // One concise send confirmation for the entire selected cloud request.
  // Fallback and optional recheck use only the providers listed here.
  Future<bool> _confirmCloudSend(
    _AiRequest request,
    PairviAiPolicy policy,
    List<PairviAiProvider> providers,
    Map<PairviAiProvider, PairviCustomAiConfig> customConfigs,
    List<PairviAiProvider> textReviewers,
    ChatGptPlanSelection? chatGptSelection, {
    Set<PairviAiProvider> ocrTextProviders = const {},
  }) async {
    final hasPdf = request.attachments.any(
      (d) => d.mimeType == 'application/pdf',
    );
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const ValueKey('pairvi-ai-upload-consent'),
            title: const Text('AI को भेजें'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(policy.mode.label),
                  if (request.ocrEvidence?.hasText == true)
                    const Text('चुने दस्तावेज़ का OCR पाठ भी भेजा जाएगा।'),
                  if (policy.mode == PairviAiMode.combined)
                    Text(
                      policy.parallel
                          ? 'Parallel Combined (एक साथ अधिकतम 3)'
                          : 'Sequential Combined (क्रमवार)',
                    ),
                  for (final p in providers)
                    Text(
                      customConfigs.containsKey(p)
                          ? '${p.label}: ${customConfigs[p]!.name} · ${customConfigs[p]!.model}\n${customConfigs[p]!.endpoint}'
                          : p.labelFor(ocrTextProviders.contains(p) ? const [] : request.attachments),
                    ),
                  if (ocrTextProviders.isNotEmpty)
                    Text('केवल निकाला हुआ OCR पाठ (फोटो/PDF नहीं): ' +
                      ocrTextProviders.map((p) => p.label).join(', ')),
                  for (final p in textReviewers)
                    Text(
                      '${p.label}: ${customConfigs[p]!.name} · ${customConfigs[p]!.model}\n'
                      '${customConfigs[p]!.endpoint}\nसिर्फ निकाला गया टेक्स्ट और उद्धरण; मूल फोटो/PDF नहीं। स्वतंत्र OCR प्रमाण नहीं।',
                    ),
                  if (providers.contains(PairviAiProvider.chatgpt)) ...[
                    Text('ChatGPT मॉडल: ${chatGptSelection?.model ?? ""}'),
                    const Text(
                      'यह अनुरोध, चुने दस्तावेज़ और दिखाया गया संदर्भ OpenAI को भेजा जाएगा। उपयोग आपके चुने ChatGPT प्लान की सीमा में गिना जाएगा।',
                    ),
                  ],
                  if (request.history.isNotEmpty)
                    Text('संदर्भ: ${request.history.length} पिछले संदेश'),
                  for (final doc in request.attachments)
                    Text(
                      '${doc.name} · ${doc.pages} पृष्ठ${doc.sourcePages.isEmpty ? '' : ' · मूल पृष्ठ ${doc.sourcePages.join(', ')}'}',
                    ),
                  if (hasPdf && providers.contains(PairviAiProvider.gemini))
                    Text(
                      request.attachments.any(
                            (doc) => doc.sourcePages.isNotEmpty,
                          )
                          ? 'Gemini: चुने पृष्ठों की PDF प्रति'
                          : 'Gemini: मूल PDF',
                    ),
                  if (hasPdf && providers.contains(PairviAiProvider.groq))
                    const Text('Groq: PDF के पृष्ठों के चित्र'),
                  if (policy.mode == PairviAiMode.combined && policy.deepVerify)
                    const Text('अतिरिक्त जाँच: जरूरत पर 1 अनुरोध'),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('रद्द'),
              ),
              FilledButton(
                key: const ValueKey('pairvi-ai-upload-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('भेजें'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _send() async {
    if (_disabled) return;
    final instruction = _instruction.text.trim();
    if (instruction.isEmpty && _documents.isEmpty) {
      setState(() => _notice = 'निर्देश लिखें, बोलें या दस्तावेज चुनें।');
      return;
    }
    if (_turns.length >= _maxVisibleTurns) {
      setState(
        () =>
            _notice = 'इस बातचीत की सीमा पूरी हुई। ऊपर से नई बातचीत शुरू करें।',
      );
      return;
    }
    final local = PairviLocalCommands.interpret(
      instruction,
      caseOnly: widget.caseOnly,
      form: widget.form,
      eventKind: widget.eventKind,
    );
    final navigation =
        local != null &&
        local.action != PairviAiAction.caseDraft &&
        local.action != PairviAiAction.unsupported;
    // A fresh blank-form command is also independent of the previous draft.
    final blankDraft =
        _documents.isEmpty &&
        local?.action == PairviAiAction.caseDraft &&
        local!.cases.every((c) => c.fields.isEmpty && c.people.isEmpty);
    if (blankDraft) _segment++;
    final history = navigation || blankDraft
        ? <PairviAiHistoryTurn>[]
        : _history;
    final needsReasoning = RegExp(
      r'पिछल|इसमें|इसको|उसमें|बदल|सुधार|मिलाकर|जोड़कर|तुलना|previous|change|correct|replace|compare',
      caseSensitive: false,
    ).hasMatch(instruction);
    final cloud = PairviAiDispatch.useCloud(
      navigation: navigation, blankDraft: blankDraft,
      hasDocuments: _documents.isNotEmpty, hasLocalPlan: local != null,
      hasHistory: history.isNotEmpty, needsReasoning: needsReasoning,
      explicitAi: _explicitAiReview || _nextPolicy != null || _nextUniversal,
    );
    final sameInitialSources = _turns.isEmpty &&
        _documents.length == widget.initialAttachments.length &&
        List.generate(_documents.length, (i) => identical(_documents[i], widget.initialAttachments[i]))
            .every((same) => same);
    final request = _AiRequest(
      instruction: instruction,
      cloud: cloud,
      segment: _segment,
      attachments: cloud ? _documents : const [],
      history: history,
      localPlan: cloud ? null : local,
      policy: _nextPolicy,
      ocrMode: sameInitialSources ? widget.initialOcrMode : null,
      ocrEvidence: sameInitialSources ? widget.initialOcrEvidence : null,
      universal: _nextUniversal && cloud,
    );
    final turn = _AiTurn(_nextId++, request);
    setState(() {
      _turns.add(turn);
      if (cloud) _nextPolicy = null;
      if (cloud) _nextUniversal = false;
      _instruction.clear();
      _notice = '';
    });
    _inputFocus.unfocus();
    _scrollToLatest();
    await _run(turn);
  }

  Future<_UniversalSelection?> _chooseUniversalTargets({required bool usingOcr,
      required int historyCount, required List<PairviAiAttachment> attachments}) async {
    final registry = UniversalAiProviderRegistry();
    for (final provider in await UniversalAiCustomProviders(store: widget.universalStore).read()) {
      registry.add(provider);
    }
    final models = <UniversalAiCatalogEntry>[];
    for (final entry in await UniversalAiCatalog(store: widget.universalStore).read()) {
      final provider = registry[entry.providerId];
      if (!entry.enabled || !entry.capabilities.contains(UniversalAiCapability.text) || provider == null) continue;
      try { provider.endpoint(entry.modelId, accountId: entry.accountId); models.add(entry); }
        on FormatException { continue; }
    }
    models.sort((left, right) => left.priority.compareTo(right.priority));
    if (!mounted) return null;
    if (models.isEmpty) throw const PairviAiException('Universal AI में चालू text model नहीं मिला।');
    final chosen = <int>{};
    var mode = UniversalAiExecutionMode.single;
    var concurrencyLimit = 3;
    var allowReplacement = false;
    var sendDocuments = attachments.isNotEmpty && !usingOcr;
    var status = '';
    return showDialog<_UniversalSelection>(context: context, builder: (ctx) =>
      StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: const Text('पाठ भेजने के मॉडल चुनें'),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (attachments.isNotEmpty)
              CheckboxListTile(key: const ValueKey('universal-ai-send-documents'),
                value: sendDocuments,
                title: const Text('मूल फोटो/PDF सीधे चुने Vision मॉडल को भेजें'),
                subtitle: const Text('चुनी हुई फाइलें और पाठ नीचे दिखाए गए providers को भेजे जाएंगे।'),
                onChanged: usingOcr ? (value) => update(() => sendDocuments = value ?? false) : null),
            if (usingOcr && !sendDocuments) const Text('केवल निकाला हुआ OCR पाठ भेजा जाएगा; मूल फोटो/PDF नहीं।'),
            if (sendDocuments) for (final doc in attachments) Text('${doc.name} · ${doc.pages} पृष्ठ'),
            if (historyCount > 0) Text('पिछले $historyCount संदेश और संबंधित प्रस्ताव चुने मॉडल को भेजे जाएंगे।'),
            DropdownButton<UniversalAiExecutionMode>(key: const ValueKey('universal-ai-mode'),
              value: mode, isExpanded: true,
              items: const [
                DropdownMenuItem(value: UniversalAiExecutionMode.single, child: Text('Single')),
                DropdownMenuItem(value: UniversalAiExecutionMode.fallback, child: Text('Fallback')),
                DropdownMenuItem(value: UniversalAiExecutionMode.parallel, child: Text('Parallel')),
                DropdownMenuItem(value: UniversalAiExecutionMode.combined, child: Text('Combined')),
              ], onChanged: (value) => update(() => mode = value ?? mode)),
            if (mode == UniversalAiExecutionMode.parallel || mode == UniversalAiExecutionMode.combined)
              DropdownButtonFormField<int>(
                key: const ValueKey('universal-ai-concurrency'), value: concurrencyLimit,
                decoration: const InputDecoration(labelText: 'एक साथ network requests'),
                items: [for (final limit in const [1, 2, 3, 4, 6, 8])
                  DropdownMenuItem(value: limit, child: Text('$limit'))],
                onChanged: (value) => update(() => concurrencyLimit = value ?? concurrencyLimit)),
            if (mode == UniversalAiExecutionMode.parallel && chosen.length < models.length)
              CheckboxListTile(key: const ValueKey('universal-ai-parallel-replacements'),
                value: allowReplacement,
                title: const Text('विफल मॉडल के बदले बाकी दिखाए गए मॉडल आज़माने की सहमति'),
                subtitle: const Text('अतिरिक्त मॉडल तभी चलेंगे जब चुना मॉडल विफल हो। सभी दिखाए गए destination को अनुमति मिलेगी।'),
                onChanged: (value) => update(() => allowReplacement = value ?? false)),
            CheckboxListTile(key: const ValueKey('universal-ai-select-all'),
              value: chosen.length == models.length,
              title: const Text('सभी मॉडल चुनें'), onChanged: (value) => update(() {
                chosen.clear();
                if (value == true) chosen.addAll(List.generate(models.length, (index) => index));
              })),
            Text('चुने मॉडल: ${chosen.length} / ${models.length} · अधिकतम $concurrencyLimit साथ में'),
            SizedBox(height: 220, child: ListView.builder(shrinkWrap: true,
              itemCount: models.length, itemBuilder: (_, i) =>
                CheckboxListTile(key: ValueKey('universal-ai-target-$i'),
                  value: chosen.contains(i), onChanged: (value) => update(() {
                  if (value == true) { chosen.add(i); } else { chosen.remove(i); }
                }), title: Text('${registry[models[i].providerId]!.name} · ${models[i].modelId}'),
                  subtitle: Text('${registry[models[i].providerId]!.endpoint(models[i].modelId, accountId: models[i].accountId)}'
                    '${const {'openrouter', 'huggingface'}.contains(models[i].providerId) ? "\nयह सेवा मॉडल के संबद्ध provider को भी पाठ भेज सकती है।" : ""}')))),
            if (status.isNotEmpty) Text(status),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
          FilledButton(onPressed: () {
            final entries = [for (var i = 0; i < models.length; i++) if (chosen.contains(i)) models[i]];
            if (entries.isEmpty || (mode == UniversalAiExecutionMode.single && entries.length != 1)) {
              update(() => status = 'Single में एक मॉडल चुनें।');
              return;
            }
            final primary = entries.map((entry) => UniversalAiTarget(providerId: entry.providerId,
              modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key).toSet();
            bool supportsDocument(UniversalAiCatalogEntry entry) =>
              const {'openai', 'gemini', 'anthropic', 'openrouter'}.contains(entry.providerId) &&
              entry.capabilities.contains(UniversalAiCapability.vision) &&
              (!attachments.any((doc) => doc.mimeType == 'application/pdf') ||
                entry.capabilities.contains(UniversalAiCapability.pdf));
            if (sendDocuments && entries.any((entry) => !supportsDocument(entry))) {
              update(() => status = 'चुने मॉडल में फोटो/PDF क्षमता सेट करें या OCR पाठ चुनें।');
              return;
            }
            final replacements = mode == UniversalAiExecutionMode.parallel && allowReplacement
              ? [for (final entry in models)
                  if (!primary.contains(UniversalAiTarget(providerId: entry.providerId,
                    modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key) &&
                    (!sendDocuments || supportsDocument(entry))) entry]
              : const <UniversalAiCatalogEntry>[];
            Navigator.pop(ctx, _UniversalSelection(entries, registry, mode,
              concurrencyLimit, replacements, sendDocuments));
          }, child: Text(sendDocuments ? 'चुने मॉडल को दस्तावेज़ भेजें' : 'चुने मॉडल को पाठ भेजें')),
        ],
      )),
    );
  }

  Future<void> _run(_AiTurn turn) async {
    if (_disabled) return;
    // A provider result can succeed while the local draft write fails. Retry
    // that write using the captured result instead of charging another scan.
    final cachedDakPlan = widget.onDakPlan == null ? null : turn.plan;
    final generation = ++_requestGeneration;
    final token = PairviAiCancellation();
    _cancellation = token;
    setState(() {
      _busy = true;
      _activeTurn = turn;
      turn.status = _TurnStatus.waiting;
      turn.message = '';
      turn.plan = cachedDakPlan;
      turn.fusion = null;
      turn.sourceResults = const [];
      turn.providerNotes = const [];
      turn.usedCloud = null;
      turn.recheck = null;
    });
    bool current() =>
        mounted && generation == _requestGeneration && !token.isCancelled;
    try {
      var request = turn.request;
      await widget.onDakRequest?.call(request.instruction, request.attachments);
      if (!current()) return;
      PairviAiPlan? plan;
      if (!turn.modeLoaded && request.cloud &&
          (request.attachments.isNotEmpty || request.ocrEvidence != null)) {
        turn.selectedOcrMode = request.ocrMode ??
            await UnifiedOcrSettings.readSelected(store: widget.settingsStore);
        turn.modeLoaded = true;
      }
      if (!current()) return;
      final ocrMode = turn.selectedOcrMode;
      var evidence = turn.evidence ?? request.ocrEvidence;
      if (ocrMode != null && request.cloud && cachedDakPlan == null) {
        if (evidence == null && request.attachments.isNotEmpty) {
          final session = await OcrSessionAccess.authorize(context, useCloud: false,
            cancelled: () => !current(), mode: ocrMode,
            allowEmbeddedText: true, collectAiImages: false, forDak: widget.form == PairviAiForm.dak,
            sourceDescription: 'चुने फोटो / PDF पृष्ठ');
          if (!current()) return;
          evidence = await OcrAiEvidence.readAttachments(request.attachments, session,
            form: widget.form, eventKind: widget.eventKind, active: current);
        }
        if (!current()) return;
        turn.evidence = evidence;
        if (evidence != null) {
          final online = ocrMode.usesCloud &&
              (request.universal || ocrMode.allEngines || evidence.needsAi);
          final augmented = evidence.instruction(request.instruction,
              withAttachments: !request.universal && request.attachments.isNotEmpty);
          final send = request.universal
              ? online && ((evidence.hasText && augmented != null) || request.attachments.isNotEmpty)
              : online && (augmented != null || request.attachments.isNotEmpty);
          request = _AiRequest(instruction: augmented ?? request.instruction,
            cloud: send, segment: request.segment, attachments: request.attachments,
            history: const [],
            localPlan: evidence.localPlan(withAttachments: request.attachments.isNotEmpty),
            policy: request.policy, ocrMode: ocrMode, ocrEvidence: evidence,
            universal: request.universal);
          turn.usedCloud = false;
          turn.providerNotes = evidence.warnings.take(40).toList();
        }
      }
      if (request.cloud && cachedDakPlan == null && request.universal) {
        // Long OCR output may exist but be too large to send. In that case
        // never offer an OCR-only request that would silently omit the source.
        final usableOcr = evidence?.hasText == true &&
            evidence?.instruction(turn.request.instruction, withAttachments: false) != null;
        final selection = await _chooseUniversalTargets(usingOcr: usableOcr,
          historyCount: request.history.length, attachments: request.attachments);
        if (!current()) return;
        if (selection == null) {
          setState(() { turn.status = _TurnStatus.stopped; turn.message = 'भेजना रद्द किया गया।'; });
          return;
        }
        final approved = <String, String>{};
        for (final entry in [...selection.entries, ...selection.replacementEntries]) {
          final target = UniversalAiTarget(providerId: entry.providerId,
            modelId: entry.modelId, credentialSlotId: entry.credentialSlotId);
          approved[target.key] = selection.registry[entry.providerId]!
              .endpoint(entry.modelId, accountId: entry.accountId).toString();
        }
        final gatewayCancellation = UniversalAiRunCancellation();
        final unlisten = token.onCancel(gatewayCancellation.cancel);
        try {
          setState(() => turn.providerLabel = 'Universal AI · 0/${selection.entries.length}');
          final outcome = await const UniversalAiPairviBatch().run(
            entries: selection.entries, registry: selection.registry,
            replacementEntries: selection.replacementEntries,
            vault: widget.universalStore == null ? const UniversalAiCredentialVault()
              : UniversalAiCredentialVault(store: widget.universalStore!),
            approvedDestinations: approved, mode: selection.mode,
            instruction: selection.sendDocuments
              ? (evidence?.instruction(turn.request.instruction, withAttachments: true) ?? turn.request.instruction)
              : request.instruction, caseOnly: widget.caseOnly,
            form: widget.form, eventKind: widget.eventKind,
            transport: widget.universalTransport ?? const UniversalAiIoTransport(),
            store: widget.settingsStore,
            accountIds: {for (final entry in selection.entries)
              if (entry.accountId != null) entry.providerId: entry.accountId!},
            concurrencyLimit: selection.concurrencyLimit, history: request.history,
            attachments: selection.sendDocuments ? request.attachments : const [],
            cancellation: gatewayCancellation,
            onProgress: (completed, total, _) {
              if (current()) setState(() => turn.providerLabel = 'Universal AI · $completed/$total');
            });
          if (!current()) return;
          if (evidence != null) {
            final withAttachments = request.attachments.isNotEmpty;
            final mapped = [for (final result in outcome.results)
              if (result.value != null)
                if (selection.sendDocuments) result.value!
                else evidence.mapTextReview(result.value!, withAttachments: withAttachments)];
            if (mapped.isEmpty) {
              plan = evidence.localPlan(withAttachments: withAttachments);
            } else if (selection.mode == UniversalAiExecutionMode.combined) {
              plan = UniversalAiPairviConsensus.combine(mapped, form: widget.form);
            } else if (selection.mode == UniversalAiExecutionMode.parallel) {
              int score(PairviAiPlan item) => item.cases.fold<int>(0,
                (sum, record) => sum + record.fields.length + record.people.length);
              plan = mapped.reduce((left, right) => score(right) > score(left) ? right : left);
            } else {
              plan = mapped.first;
            }
            if (plan != null) plan = evidence.constrain(plan,
              withAttachments: withAttachments, providerPlans: mapped);
          } else {
            plan = outcome.selected ?? outcome.combined ?? outcome.offline ??
                PairviLocalCommands.interpret(request.instruction,
                  caseOnly: widget.caseOnly, form: widget.form, eventKind: widget.eventKind);
          }
          turn.usedCloud = outcome.successCount > 0;
          turn.universalResults = outcome.results;
          turn.providerLabel = outcome.successCount > 0 ? 'Universal AI' : 'स्थानीय परिणाम';
          String failureLabel(Object? error) {
            final code = error is UniversalAiException ? error.statusCode : null;
            return switch (code ?? 0) {
              400 => 'अनुरोध या मॉडल मान्य नहीं है।',
              401 => 'API Key स्वीकार नहीं हुई।',
              403 => 'मॉडल या सेवा की अनुमति नहीं है।',
              404 => 'मॉडल या endpoint नहीं मिला।',
              429 => 'सेवा की सीमा पूरी हुई; cooldown लागू है।',
              >= 500 => 'सेवा अस्थायी रूप से उपलब्ध नहीं है।',
              _ => 'अनुरोध पूरा नहीं हुआ।',
            };
          }
          turn.providerNotes = [
            for (final result in outcome.results)
              if (!result.succeeded) '${result.target.modelId}: ${failureLabel(result.error)}',
            ...?plan?.recognitionWarnings,
          ];
          if (plan == null) throw const PairviAiException('कोई चुना मॉडल या स्थानीय परिणाम उपलब्ध नहीं हुआ।');
        } finally {
          unlisten();
        }
      } else if (request.cloud && cachedDakPlan == null) {
        try {
        // Validate the bounded payload before prompting or reserving usage.
        PairviAiClient.requestBody(
          request.instruction,
          attachments: request.attachments,
          history: request.history,
          caseOnly: widget.caseOnly,
          form: widget.form,
          eventKind: widget.eventKind,
        );
        final savedPolicy = turn.executionPolicy ?? request.policy ??
            await PairviAiPolicySettings.read(store: widget.settingsStore);
        final policy = ocrMode?.aiPolicy(savedPolicy) ?? savedPolicy;
        if (!current()) return;
        turn.executionPolicy = policy;
        final results = <PairviProviderResult>[];
        final derivedResults = <PairviProviderResult>[];
        final ocrTextProviders = <PairviAiProvider>{};
        final textInput = evidence?.hasText == true
          ? evidence!.instruction(turn.request.instruction, withAttachments: false)
          : null;
        void recordResult(PairviAiProvider provider, PairviAiPlan plan) {
          (ocrTextProviders.contains(provider) ? derivedResults : results)
            .add(PairviProviderResult(provider, plan));
        }
        final notes = <String>[...?evidence?.warnings];
        PairviAiException? failure;
        final combined = policy.mode == PairviAiMode.combined;
        final customConfigs = <PairviAiProvider, PairviCustomAiConfig>{};
        final textReviewers = <PairviAiProvider>[];
        String labelFor(PairviAiProvider p) => customConfigs.containsKey(p)
            ? '${p.label} · ${customConfigs[p]!.name}'
            : p.labelFor(ocrTextProviders.contains(p) ? const [] : request.attachments);
        bool stopFurther = false;
        ChatGptPlanSelection? chatGptSelection;
        Future<String?> keyFor(PairviAiProvider provider) async {
          if (provider == PairviAiProvider.chatgpt) {
            chatGptSelection = await ChatGptPlanSelection.read(
              store: widget.settingsStore,
            );
            // Non-secret registration ID, not an API key or access token.
            return chatGptSelection?.id;
          }
          final alternate = provider.alternative;
          return alternate == null
              ? PairviAiSettings.readKey(store: widget.settingsStore)
              : PairviFallbackSettings.read(
                  alternate,
                  store: widget.settingsStore,
                );
        }

        Future<PairviAiPlan> invokeProvider(
          PairviAiProvider provider,
          String key, {
          required String instruction,
          required List<PairviAiAttachment> attachments,
          required List<PairviAiHistoryTurn> history,
        }) async {
          final alternate = provider.alternative;
          token.throwIfCancelled();
          if (provider == PairviAiProvider.chatgpt) {
            final selected = chatGptSelection;
            if (selected == null || selected.id != key) {
              throw const PairviAiException(
                'ChatGPT चयन बदल गया है।',
                code: PairviAiErrorCode.settingsChanged,
              );
            }
            return (widget.chatGptService ?? ChatGptPlanService.instance)
                .propose(
                  selection: selected,
                  instruction: instruction,
                  attachments: attachments,
                  history: history,
                  cancellation: token,
                  caseOnly: widget.caseOnly,
                  form: widget.form,
                  eventKind: widget.eventKind,
                  store: widget.settingsStore,
                );
          }
          if (alternate == null) {
            return PairviAiClient.propose(
              apiKey: key,
              instruction: instruction,
              attachments: attachments,
              history: history,
              cancellation: token,
              caseOnly: widget.caseOnly,
              form: widget.form,
              eventKind: widget.eventKind,
              store: widget.settingsStore,
              transport: widget.transport,
            );
          }
          return PairviFallbackClient.propose(
            provider: alternate,
            apiKey: key,
            instruction: instruction,
            attachments: attachments,
            history: history,
            cancellation: token,
            caseOnly: widget.caseOnly,
            form: widget.form,
            eventKind: widget.eventKind,
            store: widget.settingsStore,
            transport: widget.transport,
            expectedCustom: customConfigs[provider],
          );
        }

        Future<PairviAiPlan> invoke(PairviAiProvider provider, String key) async {
          final textOnly = ocrTextProviders.contains(provider);
          final result = await invokeProvider(provider, key,
            instruction: textOnly ? textInput! : request.instruction,
            attachments: textOnly ? const [] : request.attachments,
            history: textOnly || evidence != null ? const [] : request.history);
          return textOnly
            ? evidence!.mapTextReview(result, withAttachments: request.attachments.isNotEmpty)
            : result;
        }

        // Resolve the eligible configured destinations before sending. A
        // newly configured provider cannot be introduced during this request.
        final configured = <PairviAiProvider, String>{};
        for (final provider in policy.providers) {
          if (!current()) return;
          if (evidence != null && request.attachments.isEmpty) {
            if (textInput == null) continue;
            ocrTextProviders.add(provider);
          }
          if (provider.isCustom) {
            final config = await PairviFallbackSettings.readCustom(
              provider.alternative!,
              store: widget.settingsStore,
            );
            if (!current()) return;
            if (config == null) {
              notes.add('${provider.label}: सेटिंग नहीं है।');
              failure ??= const PairviAiException(
                'Custom AI की सेटिंग जोड़ें।',
                code: PairviAiErrorCode.missingKey,
              );
              continue;
            }
            customConfigs[provider] = config;
            if (!config.vision && request.attachments.isNotEmpty) {
              if (textInput != null) {
                ocrTextProviders.add(provider);
              } else {
                if (combined) {
                  textReviewers.add(provider);
                } else {
                  notes.add('${labelFor(provider)}: केवल टेक्स्ट समर्थित है।');
                  failure ??= const PairviAiException(
                    'चुना Custom AI केवल टेक्स्ट के लिए है।',
                    code: PairviAiErrorCode.requestRejected,
                  );
                }
                continue;
              }
            }
          }
          final label = labelFor(provider);
          if (!provider.supports(request.attachments)) {
            if (textInput != null) {
              ocrTextProviders.add(provider);
            } else {
              notes.add('$label: दस्तावेज़ की सीमा समर्थित नहीं।');
              failure ??= const PairviAiException(
                'चुना AI इस दस्तावेज़ को नहीं पढ़ सकता।',
                code: PairviAiErrorCode.requestRejected,
              );
              continue;
            }
          }
          final key = customConfigs[provider]?.apiKey ?? await keyFor(provider);
          if (!current()) return;
          if (key == null) {
            final message = provider == PairviAiProvider.chatgpt
                ? 'ChatGPT सेटिंग्स में अकाउंट और मॉडल जाँचकर सुरक्षित करें।'
                : 'चुने AI की API Key सुरक्षित करें।';
            notes.add('$label: $message');
            failure ??= PairviAiException(
              message,
              code: PairviAiErrorCode.missingKey,
            );
            continue;
          }
          configured[provider] = key;
        }
        ocrTextProviders.retainAll(configured.keys.toSet());
        if (configured.isEmpty) {
          throw failure ??
              const PairviAiException('कोई चुना AI उपलब्ध नहीं हुआ।');
        }
        if (!await _confirmCloudSend(
          request,
          policy,
          configured.keys.toList(),
          customConfigs,
          textReviewers,
          chatGptSelection,
          ocrTextProviders: ocrTextProviders,
        )) {
          if (evidence != null) throw const PairviAiException('ऑनलाइन AI की अनुमति नहीं मिली।');
          if (current())
            setState(() {
              turn.status = _TurnStatus.stopped;
              turn.message = 'भेजना रद्द किया गया।';
            });
          return;
        }
        if (!current()) return;
        turn.usedCloud = true;
        if (combined && policy.parallel) {
          setState(() => turn.providerLabel = 'Parallel Combined AI');
          final outcomes = await PairviAiParallel.run(
            configured.entries.toList(),
            (entry) => invoke(entry.key, entry.value),
            active: current,
          );
          if (!current()) return;
          for (final outcome in outcomes) {
            final provider = outcome.item.key;
            final value = outcome.plan;
            if (value != null) {
              recordResult(provider, value);
              notes.add('${labelFor(provider)}: ${ocrTextProviders.contains(provider) ? "OCR पाठ की समीक्षा (स्वतंत्र प्रमाण नहीं)" : "परिणाम"} प्राप्त।');
            } else if (outcome.error != null) {
              final e = outcome.error!;
              failure = e;
              notes.add('${labelFor(provider)}: ${e.message}');
              if (!PairviFallbackSettings.eligible(e.code)) stopFurther = true;
            }
          }
        } else {
          for (final entry in configured.entries) {
            if (!current()) return;
            final provider = entry.key;
            final key = entry.value;
            final label = labelFor(provider);
            setState(() => turn.providerLabel = label);
            try {
              final value = await invoke(provider, key);
              if (!current()) return;
              recordResult(provider, value);
              notes.add('$label: ${ocrTextProviders.contains(provider) ? "OCR पाठ की समीक्षा (स्वतंत्र प्रमाण नहीं)" : "परिणाम"} प्राप्त।');
              if (!combined) {
                plan = value;
                break;
              }
            } on PairviAiException catch (e) {
              if (!current()) return;
              failure = e;
              notes.add('$label: ${e.message}');
              if (e.code == PairviAiErrorCode.cancelled ||
                  e.code == PairviAiErrorCode.localLimit ||
                  e.code == PairviAiErrorCode.storage ||
                  e.code == PairviAiErrorCode.settingsChanged) {
                stopFurther = true;
                if (results.isEmpty && derivedResults.isEmpty) rethrow;
                break;
              }
              // A safety block or invalid/rejected payload must not trigger an
              // automatic reroute. Combined providers were explicitly chosen,
              // but stop the remaining calls on these failures as well.
              if (!PairviFallbackSettings.eligible(e.code)) {
                stopFurther = true;
                if (results.isEmpty && derivedResults.isEmpty) rethrow;
                break;
              }
              if (policy.mode == PairviAiMode.single) rethrow;
            }
          }
        }
        if (combined && results.isNotEmpty) {
          var fusion = PairviAiFusion.combine(results, form: widget.form);
          if (!stopFurther &&
              policy.deepVerify &&
              fusion.hasConflict &&
              current()) {
            // An independent second read of one already selected successful
            // source. Do not send previous proposals or add a second vote.
            final verifier = results.first.provider;
            final key = configured[verifier];
            if (!current()) return;
            if (key != null) {
              if (!current()) return;
              try {
                final verified = await invoke(verifier, key);
                if (!current()) return;
                final index = results.indexWhere((r) => r.provider == verifier);
                // Keep both passes visible if they differ. Rechecking cannot
                // silently erase an original conflicting field or give two votes.
                final comparison = PairviAiFusion.compareRecheck(
                  results[index].plan,
                  verified,
                  form: widget.form,
                );
                notes.add(
                  '${verifier.label}: अतिरिक्त जाँच — ${comparison ? "पहले परिणाम के समान" : "अलग परिणाम; मूल प्रस्तावों की पुष्टि जरूरी"}।',
                );
                turn.recheck = PairviProviderResult(verifier, verified);
              } on PairviAiException catch (e) {
                if (!current()) return;
                notes.add('अतिरिक्त जाँच: ${e.message}');
                if (!PairviFallbackSettings.eligible(e.code))
                  stopFurther = true;
              }
            } else {
              notes.add('अतिरिक्त जाँच नहीं भेजी गई।');
            }
          }
          // Text-only reviewers see only derivative extraction and quoted
          // evidence, not raw images. Their output never becomes a fusion vote.
          if (!stopFurther && textReviewers.isNotEmpty && current()) {
            final reviewText = PairviAiFusion.reviewInstruction(fusion.plan);
            if (reviewText == null) {
              notes.add(
                'टेक्स्ट समीक्षा: पर्याप्त या सीमा के भीतर जानकारी नहीं।',
              );
            } else {
              Future<PairviAiPlan> review(PairviAiProvider p) {
                final config = customConfigs[p]!;
                return PairviFallbackClient.propose(
                  provider: p.alternative!,
                  apiKey: config.apiKey,
                  expectedCustom: config,
                  instruction: reviewText,
                  caseOnly: true,
                  form: widget.form,
                  eventKind: widget.eventKind,
                  cancellation: token,
                  store: widget.settingsStore,
                  transport: widget.transport,
                );
              }

              void recordReview(PairviAiProvider p, PairviAiPlan checked) {
                final same = PairviAiFusion.agreesWithTextReview(
                  fusion.plan,
                  checked,
                );
                notes.add(
                  '${labelFor(p)}: टेक्स्ट समीक्षा — ${same ? "समान जानकारी" : "अंतर मिला; मूल दस्तावेज़ से पुष्टि करें"}। स्वतंत्र प्रमाण नहीं।',
                );
              }

              setState(() => turn.providerLabel = 'Text Verification');
              if (policy.parallel) {
                final reviewed = await PairviAiParallel.run(
                  textReviewers,
                  review,
                  active: current,
                );
                if (!current()) return;
                for (final outcome in reviewed) {
                  if (outcome.plan != null) {
                    recordReview(outcome.item, outcome.plan!);
                  } else if (outcome.error != null) {
                    notes.add(
                      '${labelFor(outcome.item)}: समीक्षा असफल — ${outcome.error!.message}',
                    );
                  }
                }
              } else {
                for (final p in textReviewers) {
                  if (!current()) return;
                  try {
                    final checked = await review(p);
                    if (!current()) return;
                    recordReview(p, checked);
                  } on PairviAiException catch (e) {
                    if (!current()) return;
                    notes.add('${labelFor(p)}: समीक्षा असफल — ${e.message}');
                    if (!PairviFallbackSettings.eligible(e.code)) break;
                  }
                }
              }
            }
          }
          fusion = PairviAiFusion.combine(results, form: widget.form);
          turn.fusion = fusion;
          plan = fusion.plan;
          turn.providerLabel =
              '${policy.parallel ? "Parallel" : "Sequential"} संयुक्त AI · ${results.length}/${configured.length}';
        }
        // Derivative text reviewers never receive an independent image vote.
        // If they are the only available providers, their source-mapped
        // proposal remains reviewable and is checked against every OCR reading.
        if (plan == null && derivedResults.isNotEmpty) {
          plan = derivedResults.first.plan;
          turn.providerLabel = 'OCR पाठ की AI समीक्षा';
        }
        if (derivedResults.isNotEmpty) {
          notes.addAll(derivedResults.expand((r) => r.plan.recognitionWarnings));
        }
        turn.providerNotes = List.unmodifiable(notes);
        turn.sourceResults = List.unmodifiable(results);
        if (plan == null) {
          throw failure ??
              const PairviAiException('कोई चुना AI उपलब्ध नहीं हुआ।');
        }
        if (evidence != null) {
          plan = evidence.constrain(plan, withAttachments: request.attachments.isNotEmpty,
            providerPlans: [...results, ...derivedResults].map((r) => r.plan).toList());
          turn.providerNotes = [...notes, ...plan.recognitionWarnings].toSet().take(80).toList();
        }
        } on PairviAiException catch (e) {
          if (evidence == null || e.code == PairviAiErrorCode.cancelled || !current()) rethrow;
          plan = evidence.localPlan(withAttachments: request.attachments.isNotEmpty);
          turn.usedCloud = false;
          turn.providerNotes = [...evidence.warnings, e.message, 'स्थानीय प्रस्ताव उपलब्ध है।'];
        }
      } else {
        plan = cachedDakPlan ?? request.localPlan;
      }
      if (!current()) return;
      if (widget.onDakPlan != null &&
          plan != null &&
          (plan.action == PairviAiAction.caseDraft ||
              plan.action == PairviAiAction.unsupported)) {
        if (plan.action == PairviAiAction.unsupported) {
          plan = const PairviAiPlan(PairviAiAction.caseDraft);
        }
        turn.plan = plan;
        await widget.onDakPlan!(plan, turn.request.instruction, request.attachments);
        if (!current()) return;
        Navigator.pop(
          context,
          PairviAiScreenResult(
            plan,
            attachments: List.unmodifiable(request.attachments),
          ),
        );
        return;
      }
      setState(() {
        turn.plan = plan;
        turn.status = _TurnStatus.complete;
        turn.message = plan == null || plan.action == PairviAiAction.unsupported
            ? 'यह निर्देश स्पष्ट नहीं हुआ। पूरा विवरण लिखें या फॉर्म खोलकर भरें।'
            : plan.action == PairviAiAction.caseDraft
            ? plan.cases.isEmpty
                  ? 'भरने योग्य स्पष्ट जानकारी नहीं मिली। साफ़ स्रोत या पूरा विवरण दें।'
                  : '${plan.cases.length} प्रस्ताव मिले। सही जानकारी पर टिक लगाकर फॉर्म में भरें।'
            : 'प्रस्तावित कार्य की पुष्टि करें।';
      });
    } on OcrScanCancelled {
      if (current()) setState(() { turn.status = _TurnStatus.stopped; turn.message = 'OCR रोक दिया गया।'; });
    } on PairviAiException catch (e) {
      if (current())
        setState(() {
          turn.status = e.code == PairviAiErrorCode.cancelled
              ? _TurnStatus.stopped
              : _TurnStatus.failed;
          turn.message = e.message;
        });
    } on StateError catch (error) {
      if (current())
        setState(() {
          turn.status = _TurnStatus.failed;
          turn.message =
              '${error.message} ड्राफ्ट सुरक्षित करने के लिए फिर प्रयास करें।';
        });
    } on FormatException catch (error) {
      if (current())
        setState(() {
          turn.status = _TurnStatus.failed;
          turn.message = error.message;
        });
    } catch (_) {
      if (current())
        setState(() {
          turn.status = _TurnStatus.failed;
          turn.message =
              'AI अनुरोध पूरा नहीं हुआ। नेटवर्क जाँचकर फिर कोशिश करें।';
        });
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _busy = false;
          _activeTurn = null;
          _cancellation = null;
        });
        _scrollToLatest();
      }
    }
  }

  void _stopRequest() {
    final turn = _activeTurn;
    if (turn == null) return;
    _requestGeneration++;
    _cancellation?.cancel();
    setState(() {
      turn.status = _TurnStatus.stopped;
      turn.message = 'अनुरोध रोक दिया गया। भेजा जा चुका अनुरोध दैनिक सीमा में गिना जा सकता है।';
      _busy = false;
      _activeTurn = null;
      _cancellation = null;
    });
  }

  void _quickAction(String id) {
    if (_disabled) return;
    final action = PairviAiRegistry.actionIds.entries
        .where((e) => e.value == id)
        .firstOrNull
        ?.key;
    if (action == null) return;
    // A labelled quick-action tap is explicit navigation. It never saves data.
    if (action == PairviAiAction.caseDraft) {
      const empty = PairviAiCase([], []);
      Navigator.pop(
        context,
        const PairviAiScreenResult(
          PairviAiPlan(PairviAiAction.caseDraft, cases: [empty]),
          selection: PairviAiSelection(empty, empty, cloud: false),
        ),
      );
    } else {
      Navigator.pop(context, PairviAiScreenResult(PairviAiPlan(action)));
    }
  }

  Future<void> _newConversation() async {
    if (_disabled) return;
    if (_turns.isNotEmpty ||
        _documents.isNotEmpty ||
        _instruction.text.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('नई बातचीत शुरू करें?'),
          content: const Text(
            'इस स्क्रीन के संदेश और चुने दस्तावेज़ हट जाएँगे। सुरक्षित केस और फॉर्म की जानकारी बनी रहेगी।',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('वापस'),
            ),
            FilledButton(
              key: const ValueKey('pairvi-ai-new-chat-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('नई बातचीत'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _turns.clear();
      _documents.clear();
      _instruction.clear();
      _segment++;
      _explicitAiReview = widget.preferAiReview;
      _nextPolicy = null;
      _nextUniversal = false;
      _notice = '';
    });
  }

  bool _allowsField(String key) =>
      widget.allowedFields == null || widget.allowedFields!.contains(key);

  bool _allowsPerson(PairviAiPerson person) => widget.personKind == null
      ? widget.allowedFields == null
      : person.kind == widget.personKind;

  bool _hasSourceAlternatives(PairviCaseComparison comparison) =>
      comparison.sources.length > 1 &&
      (comparison.fields.entries.any(
            (entry) => _allowsField(entry.key) && entry.value.length > 1,
          ) ||
          (comparison.peopleDiffer &&
              comparison.sources.any((s) => s.item.people.any(_allowsPerson))));

  Widget _sourceAlternatives(
    _AiTurn turn,
    PairviCaseComparison comparison, {
    required int comparisonIndex,
    int? planIndex,
  }) {
    final canReview = planIndex != null && widget.onDakPlan == null;
    final disputed = {
      for (final entry in comparison.fields.entries)
        if (_allowsField(entry.key) && entry.value.length > 1) entry.key,
    };
    final showPeople =
        comparison.peopleDiffer &&
        comparison.sources.any((s) => s.item.people.any(_allowsPerson));
    String pageLabel(PairviAiValue value) => value.page > 0
        ? ' · ${_sourceLabel(turn.request.attachments, value.page)}'
        : '';
    String describe(PairviAiValue value, String label) =>
        '$label: ${PairviAiRegistry.display(value.key, value.value)}${pageLabel(value)}';
    return ExpansionTile(
      key: ValueKey('pairvi-ai-alternatives-${turn.id}-$comparisonIndex'),
      leading: const Icon(Icons.compare_arrows),
      title: Text(
        canReview
            ? 'AI स्रोतों में मतभेद'
            : 'AI स्रोतों में मतभेद · केवल देखें',
      ),
      subtitle: !canReview && comparison.item.label.isNotEmpty
          ? Text(comparison.item.label)
          : null,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          canReview
              ? 'नीचे हर AI का अलग प्रस्ताव है। किसी एक स्रोत की समीक्षा चुनें।'
              : 'इन प्रस्तावों को फॉर्म में नहीं भेजा जाएगा। मूल दस्तावेज़ देखकर पुष्टि करें।',
        ),
        for (var i = 0; i < comparison.sources.length; i++) ...[
          const Divider(),
          Text(
            comparison.sources[i].provider.labelFor(turn.request.attachments),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final key in disputed)
            if (comparison.sources[i].item.value(key).isEmpty)
              Text('${PairviAiRegistry.label(key)}: इस स्रोत में नहीं मिला')
            else
              for (final value in comparison.sources[i].item.fields)
                if (value.key == key)
                  Text(describe(value, PairviAiRegistry.label(value.key))),
          if (showPeople) ...[
            if (!comparison.sources[i].item.people.any(_allowsPerson))
              const Text('इस स्रोत में कोई व्यक्ति नहीं मिला।'),
            for (final person in comparison.sources[i].item.people.where(
              _allowsPerson,
            ))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  [
                    describe(
                      person.name,
                      person.kind == 'accused' ? 'अभियुक्त' : 'साक्षी',
                    ),
                    for (final detail in person.details)
                      describe(detail, _personFieldLabel(detail.key)),
                  ].join('\n'),
                ),
              ),
          ],
          if (canReview)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: ValueKey(
                  'pairvi-ai-review-source-${turn.id}-$comparisonIndex-$i',
                ),
                onPressed: _disabled || turn.opened.contains(planIndex)
                    ? null
                    : () => _review(
                        turn,
                        planIndex,
                        comparison.sources[i].item,
                        provider: comparison.sources[i].provider,
                      ),
                child: const Text('इस स्रोत की समीक्षा'),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _review(
    _AiTurn turn,
    int index,
    PairviAiCase item, {
    PairviAiProvider? provider,
  }) async {
    if (widget.onDakPlan != null) {
      // A failed durable collection still owns the whole plan. Never fall
      // back to the legacy single-selection pop and lose its siblings.
      await _run(turn);
      return;
    }
    final fields = item.fields.where((v) => _allowsField(v.key)).toList();
    final people = item.people.where(_allowsPerson).toList();
    final selectedFields = <int>{}, selectedPeople = <int>{};
    final empty = fields.isEmpty && people.isEmpty;
    final reviewed = await showDialog<PairviAiSelection>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            item.label.isEmpty
                ? '${PairviAiRegistry.formLabels[widget.form]} ${index + 1}'
                : item.label,
          ),
          content: SizedBox(
            width: 600,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  if (widget.form == PairviAiForm.witness)
                    const Text(
                      'इस फॉर्म में एक साक्षी चुनें। अन्य साक्षियों के लिए अलग फॉर्म खोलें।',
                    ),
                  if (widget.form == PairviAiForm.dak)
                    const Text(
                      'एक पृष्ठ की एक डाक चुनें। मूल स्रोत, श्रेणी और व्यक्ति की भूमिका मिलाएँ। एक पृष्ठ में कई पत्र हों तो फोटो काटकर एक पत्र चुनें। अगले पृष्ठ की जानकारी अलग जाँचें।',
                    ),
                  if (item.value('event_witness_name').isNotEmpty)
                    Text('संबंधित साक्षी: ${item.value('event_witness_name')}'),
                  if (provider != null)
                    Text(
                      'AI स्रोत: ${provider.labelFor(turn.request.attachments)}',
                    ),
                  if (item.value('event_kind').isNotEmpty)
                    Text(
                      'विवरण का प्रकार: ${PairviAiRegistry.display('event_kind', item.value('event_kind'))}',
                    ),
                  if (empty) const Text('भरने योग्य फ़ील्ड नहीं हैं।'),
                  for (var i = 0; i < fields.length; i++) ...[
                    CheckboxListTile(
                      key: ValueKey('pairvi-ai-review-field-$i'),
                      value: selectedFields.contains(i),
                      title: Text(
                        '${PairviAiRegistry.label(fields[i].key)}: ${PairviAiRegistry.display(fields[i].key, fields[i].value)}',
                      ),
                      subtitle: Text('${fields[i].confidence > 0 ? 'प्रमाण बल ${fields[i].confidence}/100 · ' : ''}स्रोत ${fields[i].page == 0 ? 'पाठ' : 'पृष्ठ ${fields[i].page}'}\n${fields[i].evidence}'),
                      onChanged: (checked) => update(() {
                        if (checked == true) {
                          selectedFields.add(i);
                        } else {
                          selectedFields.remove(i);
                        }
                      }),
                    ),
                    if (fields[i].page > 0)
                      TextButton(
                        key: ValueKey('pairvi-ai-source-field-$i'),
                        onPressed: () => _previewSource(
                          turn.request.attachments,
                          fields[i].page,
                        ),
                        child: Text(
                          _sourceLabel(
                            turn.request.attachments,
                            fields[i].page,
                          ),
                        ),
                      ),
                  ],
                  for (var i = 0; i < people.length; i++) ...[
                    CheckboxListTile(
                      key: ValueKey('pairvi-ai-review-person-$i'),
                      value: selectedPeople.contains(i),
                      title: Text(
                        '${people[i].kind == 'accused' ? 'अभियुक्त' : 'साक्षी'}: ${people[i].name.value}',
                      ),
                      subtitle: Text(
                        [
                          people[i].name.evidence,
                          for (final v in people[i].details)
                            '${_personFieldLabel(v.key)}: ${v.value} — ${v.evidence}',
                        ].join('\n'),
                      ),
                      onChanged: (checked) => update(() {
                        if (checked == true) {
                          if (widget.form == PairviAiForm.witness)
                            selectedPeople.clear();
                          selectedPeople.add(i);
                        } else {
                          selectedPeople.remove(i);
                        }
                      }),
                    ),
                    for (final page in {
                      people[i].name.page,
                      ...people[i].details.map((v) => v.page),
                    })
                      if (page > 0)
                        TextButton(
                          onPressed: () =>
                              _previewSource(turn.request.attachments, page),
                          child: Text(
                            _sourceLabel(turn.request.attachments, page),
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द'),
            ),
            FilledButton(
              key: const ValueKey('pairvi-ai-review-confirm'),
              onPressed:
                  (selectedFields.isNotEmpty ||
                      selectedPeople.isNotEmpty ||
                      (empty && !turn.cloud && !widget.caseOnly))
                  ? () => Navigator.pop(
                      ctx,
                      PairviAiSelection(
                        item,
                        PairviAiCase(
                          [for (final i in selectedFields) fields[i]],
                          [for (final i in selectedPeople) people[i]],
                        ),
                        cloud: turn.cloud,
                        sourceLabels: Map.unmodifiable({
                          for (final value in [
                            for (final i in selectedFields) fields[i],
                            for (final i in selectedPeople) ...[
                              people[i].name,
                              ...people[i].details,
                            ],
                          ])
                            if (value.page > 0)
                              value.page: _sourceLabel(
                                turn.request.attachments,
                                value.page,
                              ),
                        }),
                      ),
                    )
                  : null,
              child: const Text('चुनी जानकारी फॉर्म में भेजें'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || reviewed == null) return;
    final callback = widget.onOpenCase;
    if (callback != null) {
      setState(() => _busy = true);
      try {
        if (await callback(reviewed)) {
          await _recordUniversalReview(turn, reviewed);
          if (mounted)
          setState(() => turn.opened.add(index));
        }
      } catch (_) {
        if (mounted) setState(() => _notice = 'केस फॉर्म नहीं खुल सका।');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } else {
      await _recordUniversalReview(turn, reviewed);
      Navigator.pop(
        context,
        PairviAiScreenResult(turn.plan!, selection: reviewed),
      );
    }
  }

  Future<void> _recordUniversalReview(_AiTurn turn, PairviAiSelection selection) async {
    if (!turn.request.universal || turn.universalResults.isEmpty) return;
    String fieldKey(PairviAiValue value) => jsonEncode([
      value.key, PairviAiCase.compact(value.value),
    ]);
    bool sameIdentity(PairviAiCase left, PairviAiCase right) {
      if (widget.form != PairviAiForm.dak && widget.form != PairviAiForm.witness) {
        if (CaseExtractionIdentity.matches(left.value, right.value)) return true;
        const identityKeys = ['cnr', 'case_no', 'court', 'crime_no', 'year', 'thana'];
        final conflicts = identityKeys.any((key) => left.value(key).isNotEmpty &&
            right.value(key).isNotEmpty && PairviAiCase.compact(left.value(key)) !=
              PairviAiCase.compact(right.value(key)));
        // A single-record response can be linked by an exact docket number
        // when that is the only identity present; multi-record ambiguity stays unscored.
        return !conflicts && turn.plan?.cases.length == 1 &&
            left.value('case_no').isNotEmpty && right.value('case_no').isNotEmpty &&
            PairviAiCase.compact(left.value('case_no')) ==
              PairviAiCase.compact(right.value('case_no'));
      }
      if (widget.form == PairviAiForm.dak) {
        final originalPages = selection.original.fields.map((field) => field.page).toSet();
        final candidatePages = left.fields.map((field) => field.page).toSet();
        return originalPages.length == 1 && candidatePages.length == 1 &&
            originalPages.single == candidatePages.single;
      }
      if (widget.form == PairviAiForm.witness) {
        final names = {for (final person in right.people) PairviAiCase.compact(person.name.value)};
        return left.people.where((person) => names.contains(PairviAiCase.compact(person.name.value))).length == 1;
      }
      return false;
    }

    final selectedFields = selection.selected.fields.map(fieldKey).toSet();
    for (final result in turn.universalResults) {
      final plan = result.value;
      if (!result.succeeded || plan == null) continue;
      final matches = plan.cases.where((candidate) => sameIdentity(candidate, selection.original)).toList();
      // Ambiguous or unidentifiable records do not influence quality history.
      if (matches.length != 1) continue;
      final candidate = matches.single;
      var reviewed = candidate.fields.length;
      var accepted = candidate.fields.where((field) => selectedFields.contains(fieldKey(field))).length;
      final selectedPeople = selection.selected.people.map((person) => jsonEncode([
        person.kind, PairviAiCase.compact(person.name.value),
      ])).toSet();
      for (final person in candidate.people) {
        reviewed++;
        final identity = jsonEncode([person.kind, PairviAiCase.compact(person.name.value)]);
        if (selectedPeople.contains(identity)) accepted++;
      }
      try {
        await UniversalAiUsage(store: widget.universalStore).recordReview(result.target,
          reviewed: reviewed, accepted: accepted).timeout(const Duration(seconds: 2));
      } catch (_) { /* Review submission must not fail when local telemetry is unavailable. */ }
    }
  }

  Widget _quickChip(String id) => ActionChip(
    key: ValueKey('ai.command.$id'),
    avatar: const Icon(Icons.arrow_forward, size: 18),
    label: Text(AppActionRegistry.label(id)),
    onPressed: _disabled ? null : () => _quickAction(id),
  );

  Widget _welcome() {
    final contextInfo = _context;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_turns.isEmpty) ...[
          Text(
            widget.caseOnly
                ? '${PairviAiRegistry.formLabels[widget.form]} की जानकारी भरने में मदद'
                : 'आप क्या करना चाहते हैं?',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text('लिखें, बोलें या फोटो / PDF जोड़ें।'),
          const SizedBox(height: 8),
        ],
        if (widget.aiContext != null || widget.caseOnly)
          ExpansionTile(
            key: const ValueKey('pairvi-ai-context'),
            tilePadding: EdgeInsets.zero,
            title: Text('खुला फॉर्म: ${contextInfo.title}'),
            subtitle: Text(
              [
                if (contextInfo.summaryLines.isNotEmpty)
                  contextInfo.summaryLines.first,
                if (contextInfo.missingLabels.isNotEmpty)
                  'खाली: ${contextInfo.missingLabels.join(', ')}',
              ].join('\n'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            childrenPadding: const EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in contextInfo.summaryLines) Text(line),
              const Text('स्थानीय फॉर्म संदर्भ'),
            ],
          ),
        if (widget.caseOnly && _turns.isEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (var i = 0; i < contextInfo.suggestions.length; i++)
                ActionChip(
                  key: ValueKey('pairvi-ai-suggestion-$i'),
                  label: Text(contextInfo.suggestions[i].label),
                  onPressed: _disabled
                      ? null
                      : () =>
                            _putPrompt(contextInfo.suggestions[i].instruction),
                ),
            ],
          ),
        if (!widget.caseOnly && _turns.isEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final id in [
                'case.create',
                'hearing.today',
                'case.incomplete',
                'witness.add',
              ])
                _quickChip(id),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('सभी काम'),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final id in [
                      'register.open',
                      'calendar.open',
                      'report.open',
                      'statistics.open',
                      'witness.list',
                      'witness.missing_phone',
                      'summons.pending',
                      'hearing.add',
                    ])
                      _quickChip(id),
                  ],
                ),
              ),
            ],
          ),
        ],
        if (_turns.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 4, bottom: 12),
            child: Text(
              'AI की जानकारी जाँचकर टिक लगाएँ। फॉर्म में “सुरक्षित करें” दबाने पर ही रिकॉर्ड सुरक्षित होगा।',
            ),
          ),
      ],
    );
  }

  Widget _turnView(_AiTurn turn) {
    final plan = turn.plan;
    final comparisons = turn.fusion?.cases ?? const <PairviCaseComparison>[];
    // OCR constraints can rebuild, discard, and add records. Object identity
    // proves the proposal still belongs to this comparison without guessing
    // from order or borrowing a provider's evidence across records.
    final finalCases = plan?.cases ?? const <PairviAiCase>[];
    final alternatives = <int, int>{};
    final unattachedAlternatives = <int>[];
    for (var i = 0; i < comparisons.length; i++) {
      if (!_hasSourceAlternatives(comparisons[i])) continue;
      final index = finalCases.indexWhere(
        (c) => identical(c, comparisons[i].item),
      );
      if (index >= 0) {
        alternatives[index] = i;
      } else {
        unattachedAlternatives.add(i);
      }
    }
    final isLatest = identical(turn, _turns.last);
    return Padding(
      key: ValueKey('pairvi-ai-turn-${turn.id}'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (turn.request.instruction.isNotEmpty)
                        SelectableText(turn.request.instruction),
                      if (turn.request.attachments.isNotEmpty) ...[
                        if (turn.request.instruction.isNotEmpty)
                          const SizedBox(height: 4),
                        Text(
                          '${turn.request.attachments.length} दस्तावेज़ · ${turn.request.attachments.fold<int>(0, (n, d) => n + d.pages)} पृष्ठ',
                        ),
                        Wrap(
                          spacing: 4,
                          children: [
                            for (
                              var i = 0;
                              i < turn.request.attachments.length;
                              i++
                            )
                              TextButton.icon(
                                key: ValueKey(
                                  'pairvi-ai-turn-${turn.id}-attachment-$i',
                                ),
                                onPressed: _disabled
                                    ? null
                                    : () => _previewDocument(
                                        turn.request.attachments[i],
                                      ),
                                icon: Icon(
                                  turn.request.attachments[i].mimeType ==
                                          'application/pdf'
                                      ? Icons.picture_as_pdf_outlined
                                      : Icons.image_outlined,
                                  size: 18,
                                ),
                                label: Text(turn.request.attachments[i].name),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                turn.cloud
                    ? Icons.auto_awesome_outlined
                    : Icons.phone_android,
                size: 18,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  turn.cloud ? turn.providerLabel : 'फोन पर',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (turn.request.history.isNotEmpty) ...[
                const SizedBox(width: 8),
                const Flexible(child: Text('पिछले संदर्भ के साथ')),
              ],
            ],
          ),
          const SizedBox(height: 4),
          if (turn.status == _TurnStatus.waiting) ...[
            const LinearProgressIndicator(),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('जानकारी समझ रहे हैं…'),
            ),
          ] else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: SelectableText(turn.message),
                ),
                if (turn.providerNotes.isNotEmpty)
                  ExpansionTile(
                    title: const Text('AI परिणाम और जाँच'),
                    children: [
                      for (final note in turn.providerNotes)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(note),
                        ),
                    ],
                  ),
                if (turn.message.trim().isNotEmpty)
                  TextButton.icon(
                    key: ValueKey('pairvi-ai-copy-${turn.id}'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: turn.message),
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('उत्तर कॉपी हो गया')),
                      );
                    },
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('उत्तर कॉपी करें'),
                  ),
              ],
            ),
          if (plan?.action == PairviAiAction.caseDraft)
            for (var i = 0; i < plan!.cases.length; i++)
              Card(
                margin: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
    ListTile(
                      key: ValueKey('pairvi-ai-proposal-${turn.id}-$i'),
                      title: Text(
                        plan.cases[i].label.isEmpty
                            ? '${PairviAiRegistry.formLabels[widget.form]} ${i + 1}'
                            : plan.cases[i].label,
                      ),
                      subtitle: Text(
                        '${plan.cases[i].fields.length} फ़ील्ड · ${plan.cases[i].people.length} व्यक्ति · जाँचें और चुनें',
                      ),
                      trailing: Icon(
                        turn.opened.contains(i)
                            ? Icons.check_circle
                            : Icons.chevron_right,
                      ),
                      enabled: !_disabled && !turn.opened.contains(i),
                      onTap: _disabled || turn.opened.contains(i)
                          ? null
                          : () => _review(turn, i, plan.cases[i]),
                    ),
                    if (alternatives.containsKey(i))
                      _sourceAlternatives(
                        turn,
                        comparisons[alternatives[i]!],
                        comparisonIndex: alternatives[i]!,
                        planIndex: i,
                      ),
                  ],
                ),
              ),
          // Preserve the provider disagreement for manual inspection without
          // making an OCR-excluded identity or field selectable.
          for (final i in unattachedAlternatives)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: _sourceAlternatives(turn, comparisons[i], comparisonIndex: i),
            ),
          if (plan != null &&
              plan.action != PairviAiAction.caseDraft &&
              plan.action != PairviAiAction.unsupported)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton(
                key: ValueKey(
                  isLatest
                      ? 'pairvi-ai-confirm-action'
                      : 'pairvi-ai-confirm-action-${turn.id}',
                ),
                onPressed: _disabled
                    ? null
                    : () => Navigator.pop(context, PairviAiScreenResult(plan)),
                child: Text(
                  '${PairviAiRegistry.actions[plan.action]} ${plan.query}'
                      .trim(),
                ),
              ),
            ),
          if ((turn.request.cloud || widget.onDakPlan != null) &&
              (turn.status == _TurnStatus.failed ||
                  turn.status == _TurnStatus.stopped))
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: ValueKey('pairvi-ai-retry-${turn.id}'),
                onPressed: _disabled ? null : () => _run(turn),
                icon: const Icon(Icons.refresh),
                label: const Text('फिर कोशिश करें'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _chooseRequestPolicy() async {
    if (_disabled) return;
    try {
      final initial =
          _nextPolicy ??
          await PairviAiPolicySettings.read(store: widget.settingsStore);
      if (!mounted || _disabled) return;
      final selected = await Navigator.of(context).push<PairviAiPolicy>(
        MaterialPageRoute(
          builder: (_) => PairviPolicyEditor(
            initial: initial,
            persist: false,
            store: widget.settingsStore,
          ),
        ),
      );
      if (mounted && selected != null) setState(() { _nextPolicy = selected; _nextUniversal = false; });
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    }
  }

  Widget _composer() {
    return Material(
      elevation: 3,
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(spacing: 8, runSpacing: 0,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    key: const ValueKey('pairvi-ai-explicit-review'),
                    label: const Text('AI से जाँचें'),
                    selected: _explicitAiReview,
                    onSelected: _disabled ? null : (value) =>
                      setState(() => _explicitAiReview = value),
                  ),
                  if (_nextUniversal)
                    Text('अगला AI अनुरोध: Universal AI', style: Theme.of(context).textTheme.bodySmall)
                  else if (_nextPolicy != null)
                    Text('अगला AI अनुरोध: ${_nextPolicy!.mode.label}',
                      style: Theme.of(context).textTheme.bodySmall)
                  else
                    Text(_explicitAiReview ? 'सुरक्षित AI मोड' : 'स्थानीय काम पहले',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
              if (_documents.isNotEmpty)
                SizedBox(
                  height: 56,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _documents.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, i) => InputChip(
                      label: Text(
                        '${_documents[i].name} · ${_documents[i].pages} पृ.',
                      ),
                      tooltip: 'दस्तावेज़ देखें',
                      onPressed: _disabled
                          ? null
                          : () => _previewDocument(_documents[i]),
                      onDeleted: _disabled
                          ? null
                          : () => setState(() {
                              _documents.removeAt(i);
                              _segment++;
                              _notice = 'दस्तावेज़ बदले गए। अगले संदेश में पुराने दस्तावेज़ों का संदर्भ नहीं जुड़ेगा।';
                            }),
                      deleteIcon: Icon(
                        Icons.close,
                        key: ValueKey('pairvi-ai-remove-attachment-$i'),
                      ),
                      deleteButtonTooltipMessage: 'दस्तावेज़ हटाएँ',
                    ),
                  ),
                ),
              TextField(
                key: const ValueKey('pairvi-ai-input'),
                controller: _instruction,
                focusNode: _inputFocus,
                enabled: !_disabled,
                minLines: 1,
                maxLines: 3,
                maxLength: PairviAiClient.maxInstructionChars,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'संदेश लिखें…',
                  labelText: 'क्या करना है?',
                  counterText: '',
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('pairvi-ai-attach'),
                    tooltip: 'फोटो या PDF जोड़ें',
                    icon: const Icon(Icons.attach_file),
                    onPressed: _disabled ? null : _chooseAttachments,
                  ),
                  IconButton(
                    key: const ValueKey('pairvi-ai-voice'),
                    tooltip: _listening ? 'सुनना बंद करें' : 'बोलकर लिखें',
                    icon: Icon(
                      _listening ? Icons.stop_circle_outlined : Icons.mic_none,
                    ),
                    onPressed: _busy
                        ? null
                        : _listening
                        ? _stopDictation
                        : _dictate,
                  ),
                  PopupMenuButton<String>(
                    key: const ValueKey('pairvi-ai-voice-language'),
                    tooltip: 'बोलने की भाषा',
                    enabled: !_disabled,
                    icon: const Icon(Icons.translate),
                    onSelected: (value) => setState(() => _language = value),
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(
                        value: 'hi-IN',
                        checked: _language == 'hi-IN',
                        child: const Text('हिंदी'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'en-IN',
                        checked: _language == 'en-IN',
                        child: const Text('English'),
                      ),
                    ],
                  ),
                  const Spacer(),
                  if (_activeTurn != null)
                    FilledButton.icon(
                      key: const ValueKey('pairvi-ai-stop'),
                      onPressed: _stopRequest,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(88, 48),
                      ),
                      icon: const Icon(Icons.stop, size: 20),
                      label: const Text('रोकें'),
                    )
                  else
                    FilledButton.icon(
                      key: const ValueKey('pairvi-ai-send'),
                      onPressed: _disabled ? null : _send,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(88, 48),
                      ),
                      icon: const Icon(Icons.send_outlined, size: 20),
                      label: const Text('भेजें'),
                    ),
                ],
              ),
              if (_listening) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pairvi AI'),
        actions: [
          IconButton(
            key: const ValueKey('pairvi-ai-universal-review'),
            tooltip: 'Universal AI चुनें',
            icon: Icon(_nextUniversal ? Icons.hub : Icons.hub_outlined),
            onPressed: _disabled ? null : () => setState(() {
              _nextUniversal = !_nextUniversal;
              if (_nextUniversal) _nextPolicy = null;
            }),
          ),
          IconButton(
            key: const ValueKey('pairvi-ai-request-mode'),
            tooltip: _nextPolicy == null
                ? 'अगले अनुरोध का AI मोड'
                : _nextPolicy!.mode.label,
            icon: const Icon(Icons.tune),
            onPressed: _disabled ? null : _chooseRequestPolicy,
          ),
          IconButton(
            key: const ValueKey('pairvi-ai-new-chat'),
            tooltip: 'नई बातचीत',
            icon: const Icon(Icons.edit_square),
            onPressed: _disabled ? null : _newConversation,
          ),
          IconButton(
            key: const ValueKey('pairvi-ai-settings'),
            tooltip: 'AI और fallback सेटिंग्स',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _disabled
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => PairviAiSettingsScreen(
                        store: widget.settingsStore,
                        transport: widget.transport,
                        universalStore: widget.universalStore,
                        universalTransport: widget.universalTransport,
                      ),
                    ),
                  ),
          ),
          if (!widget.caseOnly)
            PopupMenuButton<String>(
              tooltip: 'अन्य विकल्प',
              enabled: !_disabled,
              onSelected: (value) {
                if (value == 'chatgpt.conversation') {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const ChatGptConversationScreen(),
                    ),
                  );
                } else {
                  _quickAction(value);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'chatgpt.conversation',
                  child: Text('ChatGPT से बातचीत'),
                ),
                const PopupMenuItem(
                  value: 'backup.open',
                  child: Text('बैकअप खोलें'),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              key: const ValueKey('pairvi-ai-messages'),
              controller: _scroll,
              padding: const EdgeInsets.all(12),
              children: [
                _welcome(),
                for (final turn in _turns) _turnView(turn),
                if (_notice.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Semantics(liveRegion: true, child: Text(_notice)),
                  ),
              ],
            ),
          ),
          _composer(),
        ],
      ),
    );
  }
}
