import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdfrx/pdfrx.dart';
import '../utils/pdf_ocr_document.dart';
import '../services/attachment_vault_service.dart';
import '../services/local_ocr.dart';
import '../services/unified_ocr.dart';
import '../services/ocr_ai_evidence.dart';
import '../utils/ocr_helper.dart';

import 'package:flutter/material.dart';

import '../database/dak_intake_repository.dart';
import '../database/dak_repository.dart';
import '../models/dak_intake.dart';
import '../models/dak_record.dart';
import '../services/dak_intake_service.dart';
import '../utils/dak_learning.dart';
import '../utils/dak_person_identity.dart';
import '../utils/dak_auto_learning.dart';
import '../utils/secure_settings.dart';
import '../utils/printed_ocr_parser.dart';
import '../services/dak_reminder_service.dart';
import '../services/pairvi_ai.dart';
import 'dak_form_screen.dart';
import 'dak_smart_preview.dart';
import 'dak_widgets.dart';
import 'dak_detail_screen.dart';
import 'cloud_ocr_settings_screen.dart';
import 'pairvi_ai_screen.dart';
import 'ocr_session_access.dart';

/// Review queue, independent of the AI conversation route. Going back from a
/// record/editor never disposes the other proposals or their source files.
class DakIntakeScreen extends StatefulWidget {
  const DakIntakeScreen({
    super.key,
    required this.onDataChanged,
    this.initialText = '',
    this.initialAttachments = const [],
    this.initialSourceAction,
    this.store,
    this.findDuplicates,
    this.reconcileReminders,
    this.parseInitialText = false,
    this.learningStore,
  });
  final VoidCallback onDataChanged;
  final String initialText;
  final List<PairviAiAttachment> initialAttachments;
  final String? initialSourceAction;
  final bool parseInitialText;
  final DakIntakeStore? store;
  final SecureValueStore? learningStore;
  final Future<List<DakRecord>> Function(DakRecord)? findDuplicates;
  final Future<void> Function()? reconcileReminders;
  @override
  State<DakIntakeScreen> createState() => _DakIntakeScreenState();
}

class _DakIntakeScreenState extends State<DakIntakeScreen> {
  final _text = TextEditingController();
  final _selected = <int>{};
  final _aiSourceSelections = <int, Set<int>>{};
  late final DakIntakeStore _store;
  List<DakIntakeBatch> _batches = [];
  DakIntakeBatch? _batch;
  bool _busy = true, _allowPop = false, _changed = false;
  String _message = '', _inputError = '';
  Timer? _debounce;
  Future<void> _pendingWrite = Future.value();

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? DakIntakeRepository.instance;
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      _batches = await _store.list();
      final fresh =
          widget.initialText.isNotEmpty ||
          widget.initialAttachments.isNotEmpty ||
          widget.initialSourceAction != null;
      final id = fresh || _batches.isEmpty
          ? await _store.createBatch(widget.initialText)
          : _batches.first.id;
      if (widget.initialAttachments.isNotEmpty)
        await _store.retainSources(id, widget.initialAttachments);
      await _reload(id, replaceText: true);
      if (mounted) setState(() => _busy = false);
      if (widget.initialSourceAction == 'pdf' && mounted) {
        await _localPdf();
      } else if (const {'image','camera'}.contains(widget.initialSourceAction) && mounted) {
        await _localPhoto(camera: widget.initialSourceAction == 'camera');
      } else if (widget.initialSourceAction != null && mounted) {
        await _ai(
          sourceAction: widget.initialSourceAction,
          chooseSources: false,
        );
      } else if (widget.initialAttachments.isNotEmpty && mounted) {
        await _ai(send: true, chooseSources: false);
      } else if (widget.parseInitialText &&
          widget.initialText.trim().isNotEmpty &&
          mounted) {
        await _readText();
      }
    } catch (error) {
      if (mounted) setState(() => _message = _error(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _error(Object error) {
    if (error is FormatException) return error.message;
    if (error is PairviAiException) return error.message;
    if (error is LocalOcrException) return error.message;
    if (error is StateError) return '${error.message}';
    return 'काम पूरा नहीं हुआ। आपके ड्राफ्ट यहीं हैं; फिर प्रयास करें।';
  }

  Future<void> _reload(int id, {bool replaceText = false}) async {
    final batch = await _store.get(id);
    final batches = await _store.list();
    if (!mounted) return;
    setState(() {
      _batch = batch;
      _batches = batches;
      _selected.removeWhere(
        (id) => !batch.drafts.any((d) => d.id == id && !d.saved),
      );
      if (replaceText) _text.text = batch.text;
    });
  }

  Future<void> _persistInput() async {
    _debounce?.cancel();
    final id = _batch?.id;
    if (id == null) return;
    final value = _text.text;
    final write = _pendingWrite
        .catchError((Object _) {})
        .then((_) => _store.updateInput(id, value));
    _pendingWrite = write;
    try {
      await write;
      if (mounted && _inputError.isNotEmpty) setState(() => _inputError = '');
    } catch (error) {
      if (mounted)
        setState(
          () => _inputError =
              'पाठ का ड्राफ्ट सुरक्षित नहीं हुआ। ${_error(error)}',
        );
      rethrow;
    }
  }

  Future<void> _guard(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await work();
    } catch (error) {
      if (mounted) setState(() => _message = _error(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Retain a camera/gallery original before any network OCR. A manual
  /// proposal always remains usable, even if the provider is unavailable.
  Future<void> _localPhoto({bool camera = false}) => _guard(() async {
    await _persistInput();
    final picker = ImagePicker();
    final List<XFile> photos;
    if (camera) {
      final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 100);
      photos = photo == null ? [] : [photo];
    } else {
      photos = await picker.pickMultiImage(imageQuality: 100);
    }
    if (!mounted || photos.isEmpty) return;
    if (photos.length > PairviAiClient.maxAttachments) {
      throw const FormatException('एक बार में अधिकतम 6 फोटो चुनें।');
    }
    final batchId = _batch!.id;
    var added = 0, failed = 0;
    for (final photo in photos) {
      if (!mounted) return;
      try {
        final size = await photo.length();
        if (size < 12 || size > PairviAiClient.maxFileBytes) {
          throw const FormatException('ड्राफ्ट फोटो 7 MB तक होनी चाहिए।');
        }
        final bytes = await photo.readAsBytes();
        final jpeg = bytes.length >= 3 && bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255;
        final png = bytes.length >= 8 &&
            bytes.take(8).join(',') == '137,80,78,71,13,10,26,10';
        if (!jpeg && !png) throw const FormatException('JPG या PNG फोटो चुनें।');
        final attachment = PairviAiAttachment(name: photo.name, bytes: bytes,
          mimeType: jpeg ? 'image/jpeg' : 'image/png', pages: 1);
        final source = (await _store.retainSources(batchId, [attachment])).single;
        added += await _readLocalPhotoSource(source);
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    await _reload(batchId);
    if (mounted) setState(() => _message =
      '$added मूल फोटो के OCR ड्राफ्ट तैयार।'
      '${failed == 0 ? '' : ' $failed फोटो नहीं जुड़ीं। JPG/PNG और 7 MB सीमा जाँचें; बड़ी फोटो मुख्य डाक फॉर्म में जोड़ें।'}');
  });

  Future<int> _readLocalPhotoSource(DakIntakeSource source) async {
    if (source.fileType == 'pdf') return 0;
    final batch = await _store.get(source.batchId);
    if (!mounted || batch.drafts.any((d) => d.sourcePages.containsKey(source.id))) return 0;
    var candidates = [DakIntakeService.fromLocalPhoto(source.name)];
    final mode = await UnifiedOcrSettings.read(preferenceStore: widget.learningStore);
    if (!mounted) return 0;
    if ((mode.usesCloud || await LocalOcrService.isReady()) && mounted) {
      try {
        final preview = await AttachmentVaultService.instance.createPreview(
          vaultPath: source.filePath, originalFileName: source.name);
        try {
          final session = await OcrSessionAccess.authorize(context, useCloud: false,
            cancelled: () => !mounted, allowEmbeddedText: true, mode: mode,
            collectAiImages: false, forDak: true, sourceDescription: source.name);
          final draft = await OcrHelper.scanFile(preview.file, cloud: session);
          if (!mounted) return 0;
          if (draft.hasRecognizedText) {
            candidates = [DakIntakeService.fromLocalPhotoScan(draft, source.name,
              learning: await DakLearning.load(store: widget.learningStore))];
          }
          if (mounted) candidates = await _reviewUnifiedSource(source, draft, candidates,
            selectedOriginalPages: source.originalPages);
        } finally { await preview.dispose(); }
      } on OcrScanCancelled {
        return 0;
      } catch (_) {
        // The original has already been retained; keep a manual draft.
      }
    }
    if (!mounted) return 0;
    await _store.addCandidates(source.batchId, candidates, requestSources: [source]);
    return candidates.length;
  }

  Future<void> _retryLocalSource(DakIntakeSource source) => _guard(() async {
    final count = source.fileType == 'pdf'
      ? await _readLocalSourcePages(source) : await _readLocalPhotoSource(source);
    if (!mounted) return;
    await _reload(source.batchId);
    if (mounted) setState(() => _message = count == 0
      ? 'मौजूदा ड्राफ्ट खोलकर ऑफलाइन OCR से फिर पढ़ें। आपके सुधार नहीं बदले गए।'
      : '$count स्थानीय ड्राफ्ट तैयार।');
  });

  /// PDF text intake never calls a provider. Preserve exact source bytes first,
  /// then process each file independently; already reviewed pages are skipped.
  Future<void> _localPdf() => _guard(() async {
    await _persistInput();
    final selected = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['pdf'],
      allowMultiple: true, withData: false,
    );
    if (!mounted || selected == null || selected.files.isEmpty) return;
    if (selected.files.length > PairviAiClient.maxAttachments) {
      throw const FormatException('एक बार में अधिकतम 6 PDF चुनें।');
    }
    final batchId = _batch!.id;
    var added = 0, failed = 0;
    for (final entry in selected.files) {
      if (!mounted) return;
      try {
        final path = entry.path;
        if (path == null) throw const FormatException('PDF फ़ाइल का पथ उपलब्ध नहीं है।');
        final file = File(path);
        final size = await file.length();
        if (size < 5 || size > PairviAiClient.maxFileBytes) {
          throw const FormatException('इस ड्राफ्ट समूह में हर PDF की सीमा 7 MB है।');
        }
        await pdfrxFlutterInitialize();
        final document = await PdfDocument.openFile(path);
        final int count;
        try {
          count = document.pages.length;
          if (document.isEncrypted || count < 1 ||
              count > PairviAiClient.maxDocumentPages) {
            throw const FormatException('बिना पासवर्ड की 1 से 20 पृष्ठ वाली PDF चुनें।');
          }
        } finally { await document.dispose(); }
        final attachment = PairviAiAttachment(name: entry.name,
          bytes: await file.readAsBytes(), mimeType: 'application/pdf', pages: count);
        final sources = await _store.retainSources(batchId, [attachment]);
        final source = sources.single;
        if (mounted) await _reload(batchId);
        added += await _readLocalSourcePages(source);
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    await _reload(batchId);
    if (mounted) setState(() => _message =
      'PDF से $added पृष्ठों के OCR ड्राफ्ट तैयार।'
      '${failed == 0 ? '' : ' $failed PDF पूरी नहीं पढ़ी गईं। 7 MB/20 पृष्ठ सीमा या फ़ाइल जाँचें; जुड़ी PDF फिर पढ़ सकते हैं।'}');
  });

  Future<int> _readLocalSourcePages(DakIntakeSource source) async {
    if (source.fileType != 'pdf') return 0;
    final batch = await _store.get(source.batchId);
    final handled = <int>{
      for (final draft in batch.drafts)
        ...?draft.sourcePages[source.id],
    };
    final remaining = [
      for (var i = 0; i < source.originalPages.length; i++)
        if (!handled.contains(source.originalPages[i])) i + 1,
    ];
    if (remaining.isEmpty || !mounted) return 0;
    final preview = await AttachmentVaultService.instance.createPreview(
      vaultPath: source.filePath, originalFileName: source.name);
    try {
      Future<OcrDraft> textOnly() => PdfOcrDocument.read(preview.file,
        selectedPages: remaining, recognizePage: (_) async => '',
        onProgress: (_, __) {
          if (!mounted) throw const OcrScanCancelled();
        });
      OcrDraft draft;
      final mode = await UnifiedOcrSettings.read(preferenceStore: widget.learningStore);
      if (!mounted) return 0;
      if ((mode.usesCloud || await LocalOcrService.isReady()) && mounted) {
        try {
          final session = await OcrSessionAccess.authorize(context, useCloud: false,
            cancelled: () => !mounted, allowEmbeddedText: true, mode: mode,
            collectAiImages: false, forDak: true, sourceDescription: 'PDF के चुने पृष्ठ');
          draft = await OcrHelper.scanFile(preview.file,
            cloud: session,
            selectedPages: remaining, preferEmbeddedText: true,
            keepUnreadableLocalPages: true,
            onProgress: (_, __) {
              if (!mounted) throw const OcrScanCancelled();
            });
        } on OcrScanCancelled {
          rethrow;
        } catch (_) {
          // Even when raster recognition fails, preserve embedded text and
          // all selected source page identities. No cloud call is made.
          draft = await textOnly();
        }
      } else {
        draft = await textOnly();
      }
      // An embedded-text fallback must not silently discard the chosen
      // online mode. The retained original is still eligible for AI review.
      if (mode.usesCloud && draft.recognitionMode == 'offline') {
        draft = draft.withRecognition(mode.name,
          ['स्थानीय स्कैन अधूरा; PDF का उपलब्ध पाठ सुरक्षित है।'], const {});
      }
      if (!mounted) return 0;
      var candidates = DakIntakeService.fromLocalPdf(draft, name: source.name,
        originalPages: source.originalPages, learning: await DakLearning.load(store: widget.learningStore));
      if (!mounted) return 0;
      candidates = await _reviewUnifiedSource(source, draft, candidates,
        selectedOriginalPages: [for (final local in remaining) source.originalPages[local - 1]]);
      if (!mounted) return 0;
      await _store.addCandidates(source.batchId, candidates, requestSources: [source]);
      return candidates.length;
    } finally { await preview.dispose(); }
  }

  /// Original is retained before recognition; the returned plan is still
  /// an unreviewed draft, not a saved Dak.
  Future<List<DakIntakeCandidate>> _reviewUnifiedSource(
      DakIntakeSource source, OcrDraft draft, List<DakIntakeCandidate> local, {
      required List<int> selectedOriginalPages,
  }) async {
    final mode = UnifiedOcrMode.parse(draft.recognitionMode);
    if (!mounted || !mode.usesCloud ||
        (!mode.allEngines && !UnifiedOcrSession.needsFurtherReview(draft, forDak: true))) return local;
    try {
      final files = await _store.loadSources([source],
        sourcePages: {source.id: selectedOriginalPages});
      if (!mounted) return local;
      if (files.length != 1 || files.single.pages != draft.pageCount) return local;
      final evidence = OcrAiEvidence.fromDraft(draft, form: PairviAiForm.dak);
      List<DakIntakeCandidate>? proposals;
      await Navigator.of(context).push<PairviAiScreenResult>(MaterialPageRoute(
        builder: (_) => PairviAiScreen(
          caseOnly: true, form: PairviAiForm.dak,
          allowedFields: {...DakRecord.fieldLabels.keys, 'dak_category'},
          initialInstruction: 'चुने पृष्ठों से अलग-अलग डाक की जानकारी निकालें और मूल से मिलाएँ।',
          initialAttachments: files, initialOcrMode: mode, initialOcrEvidence: evidence,
          sendInitialInstruction: true, preferAiReview: true,
          onDakPlan: (plan, instruction, attachments) async {
            proposals = DakIntakeService.fromPlan(plan, attachments: attachments,
              learning: await DakLearning.load(store: widget.learningStore));
          },
        ),
      ));
      return proposals == null ? local : DakIntakeService.reconcileLocalAndAi(local, proposals!);
    } catch (_) {
      return local;
    }
  }

  Future<void> _readText() => _guard(() async {
    await _persistInput();
    final candidates = DakIntakeService.fromText(_text.text, learning: await DakLearning.load(store: widget.learningStore));
    final before = _batch!.drafts.length;
    await _store.addCandidates(_batch!.id, candidates);
    await _reload(_batch!.id);
    final added = (_batch?.drafts.length ?? before) - before;
    final review = candidates.where((c) => c.warnings.isNotEmpty || c.fields.isEmpty).length;
    if (mounted)
      setState(
        () => _message =
            '${candidates.length} डाक पहचानी गईं। नीचे जानकारी जाँचें।'
            '${added < candidates.length ? " ${candidates.length - added} पहले से मौजूद।" : ""}'
            '${review > 0 ? " $review डाक की विशेष समीक्षा आवश्यक।" : ""}',
      );
  });

  Future<List<DakIntakeSource>?> _chooseAiSources(DakIntakeBatch batch) async {
    final sources = List<DakIntakeSource>.unmodifiable(batch.sources);
    final allPages = sources.fold<int>(
      0,
      (total, source) => total + source.originalPages.length,
    );
    final remembered = _aiSourceSelections[batch.id];
    final selected = <int>{
      for (final source in sources)
        if (remembered != null
            ? remembered.contains(source.id)
            : sources.length <= PairviAiClient.maxAttachments &&
                  allPages <= PairviAiClient.maxDocumentPages)
          source.id,
    };
    final result = await showDialog<List<DakIntakeSource>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          final pages = sources
              .where((source) => selected.contains(source.id))
              .fold<int>(
                0,
                (total, source) => total + source.originalPages.length,
              );
          final valid =
              selected.length <= PairviAiClient.maxAttachments &&
              pages <= PairviAiClient.maxDocumentPages;
          return AlertDialog(
            key: const ValueKey('dak-ai-source-picker'),
            scrollable: true,
            title: const Text('इस बार कौन से दस्तावेज़ पढ़ें?'),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'एक बार में 6 दस्तावेज़, 20 पृष्ठ और कुल 7 MB तक चुनें। केवल पाठ पढ़ने या नए दस्तावेज़ जोड़ने के लिए चयन खाली रख सकते हैं।',
                  ),
                  const SizedBox(height: 8),
                  Text('${selected.length} दस्तावेज़ • $pages पृष्ठ चुने हैं'),
                  if (!valid)
                    const Text('दस्तावेज़ या पृष्ठ कम करके फिर आगे बढ़ें।'),
                  TextButton(
                    key: const ValueKey('dak-ai-clear-sources'),
                    onPressed: () => update(selected.clear),
                    child: const Text('चयन हटाएँ'),
                  ),
                  for (var index = 0; index < sources.length; index++)
                    CheckboxListTile(
                      key: ValueKey('dak-ai-source-${sources[index].id}'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: selected.contains(sources[index].id),
                      title: Text('${index + 1}. ${sources[index].name}'),
                      subtitle: Text(
                        '${sources[index].originalPages.length} पृष्ठ • मूल पृष्ठ ${sources[index].originalPages.join(", ")}',
                      ),
                      onChanged: (value) => update(() {
                        if (value == true) {
                          selected.add(sources[index].id);
                        } else {
                          selected.remove(sources[index].id);
                        }
                      }),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                key: const ValueKey('dak-ai-cancel-sources'),
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('रद्द'),
              ),
              FilledButton(
                key: const ValueKey('dak-ai-use-sources'),
                onPressed: valid
                    ? () => Navigator.pop(dialogContext, [
                        for (final source in sources)
                          if (selected.contains(source.id)) source,
                      ])
                    : null,
                child: const Text('आगे बढ़ें'),
              ),
            ],
          );
        },
      ),
    );
    if (result != null) {
      _aiSourceSelections[batch.id] = result.map((source) => source.id).toSet();
    }
    return result;
  }

  Future<void> _ai({
    String? sourceAction,
    bool send = false,
    bool chooseSources = true,
    DakIntakeDraft? retryDraft,
  }) => _guard(() async {
    if (retryDraft?.hasReviewWork == true) {
      throw StateError('सुधारी डाक की जानकारी सुरक्षित है। कॉलम / श्रेणी सुधारें में मूल दस्तावेज़ से AI/OCR की नई जानकारी जाँचें।');
    }
    if (retryDraft != null &&
        !await confirmDakAction(context, title: 'इस ड्राफ्ट की फिर पहचान करें?',
          message: 'सफल नई पहचान पुराने असुधारे प्रस्ताव को बदल सकती है। असफल होने पर पुराना ड्राफ्ट सुरक्षित रहेगा।',
          action: 'फिर पहचानें')) return;
    if (!mounted) return;
    await _persistInput();
    final id = _batch!.id;
    // Each attempt uses an immutable source snapshot. A failed/cancelled AI
    // request leaves both text and files in this encrypted group for retry.
    final choosingSources =
        chooseSources && retryDraft == null && _batch!.sources.isNotEmpty;
    final retrySources = choosingSources
        ? await _chooseAiSources(_batch!)
        : retryDraft == null
        ? _batch!.sources
        : _batch!.sources
              .where((s) => retryDraft.sourcePages.containsKey(s.id))
              .toList();
    if (!mounted || retrySources == null) return;
    final attachments = await _store.loadSources(
      retrySources,
      sourcePages: retryDraft?.sourcePages,
    );
    if (!mounted) return;
    await Navigator.of(context).push<PairviAiScreenResult>(
      MaterialPageRoute(
        builder: (_) => PairviAiScreen(
          caseOnly: true,
          form: PairviAiForm.dak,
          allowedFields: {...DakRecord.fieldLabels.keys, 'dak_category'},
          initialInstruction: retryDraft == null
              ? _text.text
              : retryDraft.candidate.originalText,
          initialAttachments: attachments,
          initialSourceAction: sourceAction,
          sendInitialInstruction: send && !choosingSources,
          preferAiReview: true,
          onDakRequest: (instruction, files) async {
            if (retryDraft == null && instruction.trim().isNotEmpty)
              await _store.updateInput(id, instruction);
            final retained = await _store.retainSources(id, files);
            if (retryDraft == null) {
              _aiSourceSelections[id] = retained
                  .map((source) => source.id)
                  .toSet();
            }
          },
          onDakPlan: (plan, instruction, files) async {
            final sources = await _store.retainSources(id, files);
            final candidates = DakIntakeService.fromPlan(
              plan,
              originalText: instruction,
              attachments: files,
              learning: await DakLearning.load(store: widget.learningStore),
            );
            await _store.addCandidates(
              id,
              candidates,
              requestSources: sources,
              replacingDraft: retryDraft,
            );
          },
        ),
      ),
    );
    await _reload(id, replaceText: true);
  });

  Future<void> _edit(DakIntakeDraft draft) => _guard(() async {
    var activeDraft = draft;
    Future<void> retain(DakRecord record, {bool reviewed = false}) async {
      await _store.updateDraft(activeDraft, record, reviewed: reviewed);
      activeDraft = (await _store.get(draft.batchId)).drafts
          .firstWhere((d) => d.id == draft.id);
    }

    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DakFormScreen(
          record: draft.record,
          onDataChanged: () {},
          draftReview: true,
          learningStore: widget.learningStore,
          originalSourceText: draft.candidate.originalText,
          originalIsTypedPaste: draft.candidate.isTypedPaste,
          originalSourcePages: draft.sourcePages,
          originalSources: [for (final source in _batch!.sources)
            if (draft.sourcePages.containsKey(source.id)) source],
          onRetainDraft: (record) => retain(record),
          persistence: DakFormPersistence(
            attachments: (_) async => [],
            findDuplicates: (_) async => [],
            save: (record, files) async {
              await retain(record, reviewed: true);
              return draft.id;
            },
            reconcileReminders: () async {},
          ),
        ),
      ),
    );
    await _reload(draft.batchId);
  });

  Future<void> _reviewed(DakIntakeDraft draft, bool value) => _guard(() async {
    if (value && draft.candidate.requiresDocumentSplit && !draft.reviewed) {
      throw const FormatException('मूल पृष्ठ में कई डाक या अस्पष्ट सीमा है। फॉर्म खोलकर एक डाक का विवरण स्वयं जाँचें।');
    }
    if (value && draft.candidate.requiresSource && draft.sourcePages.isEmpty) {
      throw const FormatException('पहले इस डाक के स्रोत पृष्ठ चुनें।');
    }
    await _store.updateDraft(draft, draft.record, reviewed: value);
    if (value)
      _selected.add(draft.id);
    else
      _selected.remove(draft.id);
    await _reload(draft.batchId);
  });

  Future<void> _chooseSources(DakIntakeDraft draft) => _guard(() async {
    final controllers = {
      for (final source in _batch!.sources)
        source.id: TextEditingController(
          text: draft.sourcePages[source.id]?.join(', ') ?? '',
        ),
    };
    final form = GlobalKey<FormState>();
    try {
      final pages = await showDialog<Map<int, List<int>>>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('इस डाक के स्रोत पृष्ठ'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'जिस दस्तावेज़ का हिस्सा यह डाक है, उसके मूल पृष्ठ लिखें। बाकी खाली रखें।',
                    ),
                    for (final source in _batch!.sources)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextFormField(
                          controller: controllers[source.id],
                          decoration: InputDecoration(
                            labelText: source.name,
                            helperText:
                                'उपलब्ध: ${source.originalPages.join(", ")}',
                            helperMaxLines: 4,
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty)
                              return null;
                            try {
                              final pages = parseDakPages(
                                value,
                                pageCount: source.originalPages.reduce(
                                  (a, b) => a > b ? a : b,
                                ),
                              );
                              if (pages.any(
                                (p) => !source.originalPages.contains(p),
                              ))
                                return 'केवल उपलब्ध मूल पृष्ठ चुनें।';
                              return null;
                            } on FormatException catch (e) {
                              return e.message;
                            }
                          },
                        ),
                      ),
                  ],
                ),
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
                if (!form.currentState!.validate()) return;
                Navigator.pop(ctx, {
                  for (final source in _batch!.sources)
                    if (controllers[source.id]!.text.trim().isNotEmpty)
                      source.id: parseDakPages(
                        controllers[source.id]!.text,
                        pageCount: source.originalPages.reduce(
                          (a, b) => a > b ? a : b,
                        ),
                      ),
                });
              },
              child: const Text('पृष्ठ रखें'),
            ),
          ],
        ),
      );
      if (pages != null) {
        await _store.updateDraft(draft, draft.record, sourcePages: pages);
        await _reload(draft.batchId);
      }
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final c in controllers.values) {
          c.dispose();
        }
      });
    }
  });

  Future<void> _save(List<DakIntakeDraft> chosen) => _guard(() async {
    if (chosen.isEmpty) return;
    if (chosen.any((d) => !d.reviewed))
      throw const FormatException('पहले चुनी हुई सभी डाक की जानकारी जाँचें।');
    var saved = 0, failed = 0, skipped = 0;
    for (final draft in chosen) {
      try {
        final duplicates =
            await (widget.findDuplicates ??
                DakRepository.instance.findDuplicates)(draft.record);
        if (!mounted) return;
        if (duplicates.isNotEmpty) {
          final choice = await reviewDakDuplicates(context, duplicates,
            newLabel: 'अलग डाक सुरक्षित करें');
          if (!mounted) return;
          if (choice.existingId != null) {
            await Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (_) => DakDetailScreen(dakId: choice.existingId!,
                onDataChanged: widget.onDataChanged)));
            skipped++;
            continue;
          }
          if (!choice.saveNew) { skipped++; continue; }
        }
        await _store.commit(draft);
        saved++;
        if (draft.candidate.isTypedPaste) {
          await DakAutoLearning.afterTypedSave(
            draft.record,
            source: draft.candidate.originalText,
            reviewedKeys: {
              for (final key in draft.record.activeFieldKeys)
                if (draft.record.value(key) != (draft.candidate.fields[key] ?? '')) key,
            },
            store: widget.learningStore,
          );
        } else {
          await DakAutoLearning.afterSave(draft.record,
            source: draft.candidate.originalText, store: widget.learningStore);
        }
        _changed = true;
        _selected.remove(draft.id);
      } catch (error) {
        failed++;
        await _store.setError(draft.id, _error(error));
      }
    }
    if (saved > 0) {
      try {
        widget.onDataChanged();
      } catch (_) {}
      try {
        await (widget.reconcileReminders ?? DakReminderService.reconcile)();
      } catch (_) {
        // Save is already committed; a reminder failure cannot turn it into a
        // failed record or invite another insert.
      }
    }
    await _reload(_batch!.id);
    if (mounted)
      setState(
        () => _message =
            '$saved डाक सुरक्षित हुईं। $failed असफल, $skipped छोड़ी गईं। बाकी ड्राफ्ट यहीं हैं।',
      );
  });

  Future<void> _merge() => _guard(() async {
    final chosen = _batch!.drafts
        .where((d) => _selected.contains(d.id) && !d.saved)
        .toList();
    await _store.merge(chosen);
    _selected.clear();
    await _reload(_batch!.id);
    if (mounted)
      setState(
        () => _message =
            'चुने पृष्ठों का एक ड्राफ्ट बना। संयुक्त जानकारी फिर जाँचें।',
      );
  });

  Future<void> _newBatch() => _guard(() async {
    await _persistInput();
    final id = await _store.createBatch();
    _selected.clear();
    await _reload(id, replaceText: true);
  });

  Future<void> _leave() async {
    if (_busy) return;
    try {
      await _persistInput();
      if (!mounted) return;
      setState(() => _allowPop = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, _changed);
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _allowPop,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _leave();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('डाक पहचान और ड्राफ्ट')),
      body: ListView(
        key: const ValueKey('dak-intake'),
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_message, key: const ValueKey('dak-intake-message')),
            ),
          if (_batch == null && !_busy)
            OutlinedButton(
              onPressed: _initialize,
              child: const Text('ड्राफ्ट फिर खोलें'),
            ),
          if (_batch != null) ...[
            DropdownButtonFormField<int>(
              key: ValueKey('dak-batch-${_batch!.id}'),
              value: _batch!.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'सुरक्षित ड्राफ्ट समूह',
              ),
              items: [
                for (final batch in _batches)
                  DropdownMenuItem(
                    value: batch.id,
                    child: Text(
                      'समूह ${batch.id} • ${batch.pendingCount} बाकी',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (id) {
                      if (id != null)
                        _guard(() async {
                          await _persistInput();
                          _selected.clear();
                          await _reload(id, replaceText: true);
                        });
                    },
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : _newBatch,
                icon: const Icon(Icons.add),
                label: const Text('नया समूह'),
              ),
            ),
            TextField(
              key: const ValueKey('dak-intake-text'),
              controller: _text,
              enabled: !_busy,
              minLines: 4,
              maxLines: 12,
              maxLength: 30000,
              decoration: const InputDecoration(
                labelText: 'एक या कई डाक लिखें / चिपकाएँ',
                hintText: 'हर डाक अलग अनुच्छेद में लिखें। PDF या फोटो भी जोड़ सकते हैं।',
                alignLabelWithHint: true,
              ),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), () {
                  unawaited(_persistInput().catchError((Object _) {}));
                });
              },
            ),
            if (_inputError.isNotEmpty) Text(_inputError),
            DakSmartPreview(controller: _text, learningStore: widget.learningStore),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('dak-intake-read'),
                  onPressed: _busy ? null : _readText,
                  icon: const Icon(Icons.text_snippet_outlined),
                  label: const Text('पाठ से कॉलम भरें'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _ai(send: true),
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('AI से पहचानें / फिर जाँचें'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _localPdf,
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('PDF जोड़ें / OCR'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _localPhoto,
                  icon: const Icon(Icons.photo),
                  label: const Text('फोटो जोड़ें / OCR'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _localPhoto(camera: true),
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('कैमरा'),
                ),
              ],
            ),
            TextButton.icon(
              key: const ValueKey('dak-local-ocr-settings'),
              onPressed: _busy ? null : () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const CloudOcrSettingsScreen())),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('ऑफलाइन OCR मॉडल / सेटिंग'),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'फोटो और PDF पहले सुरक्षित होते हैं। ऐप का ऑफलाइन मॉडल फोन पर पहचान करता है; AI केवल अलग से चुनने पर चलेगा। जाँची हुई डाक ही रजिस्टर में जाएगी।',
              ),
            ),
            for (final source in _batch!.sources)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  source.fileType == 'pdf' ? Icons.picture_as_pdf : Icons.image,
                ),
                title: Text(source.name),
                subtitle: Text('मूल पृष्ठ: ${source.originalPages.join(", ")}'),
                trailing: IconButton(
                  tooltip: 'मूल स्रोत का स्थानीय OCR फिर जाँचें',
                  icon: const Icon(Icons.text_snippet_outlined),
                  onPressed: _busy ? null : () => _retryLocalSource(source),
                ),
                onTap: () => showDakAttachment(
                  context,
                  filePath: source.filePath,
                  fileName: source.name,
                  fileType: source.fileType,
                ),
              ),
            if (_batch!.drafts.isNotEmpty) ...[
              const Divider(),
              Text(
                '${_batch!.pendingCount} डाक बाकी • ${_batch!.drafts.where((d) => d.saved).length} सुरक्षित',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(
                            () => _selected.addAll(
                              _batch!.drafts
                                  .where((d) => !d.saved)
                                  .map((d) => d.id),
                            ),
                          ),
                    child: const Text('सभी बाकी डाक चुनें'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _selected.clear()),
                    child: const Text('चयन हटाएँ'),
                  ),
                  OutlinedButton(
                    onPressed: _busy || _selected.length < 2 ? null : _merge,
                    child: const Text('चुने पृष्ठ एक डाक में जोड़ें'),
                  ),
                ],
              ),
              if (_batch!.pendingCount > 0)
                FilledButton.tonalIcon(
                  key: const ValueKey('dak-intake-next-pending'),
                  onPressed: _busy
                      ? null
                      : () => _edit(_batch!.drafts.firstWhere(
                            (draft) => !draft.saved && !draft.reviewed,
                            orElse: () => _batch!.drafts.firstWhere(
                              (draft) => !draft.saved,
                            ),
                          )),
                  icon: const Icon(Icons.navigate_next),
                  label: const Text('अगली लंबित डाक जाँचें'),
                ),
              for (final draft in _batch!.drafts) _draftCard(draft),
              FilledButton.icon(
                key: const ValueKey('dak-intake-save-selected'),
                onPressed: _busy || _selected.isEmpty
                    ? null
                    : () => _save(
                        _batch!.drafts
                            .where((d) => _selected.contains(d.id) && !d.saved)
                            .toList(),
                      ),
                icon: const Icon(Icons.save),
                label: Text('चुनी हुई ${_selected.length} डाक सुरक्षित करें'),
              ),
            ],
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _guard(() async {
                      if (!await confirmDakAction(
                        context,
                        title: 'यह ड्राफ्ट समूह हटाएँ?',
                        message: 'अधूरे ड्राफ्ट और उनके स्रोत हटेंगे। रजिस्टर में सुरक्षित डाक और उसके दस्तावेज़ बने रहेंगे।',
                        action: 'ड्राफ्ट समूह हटाएँ',
                      ))
                        return;
                      await _store.deleteBatch(_batch!.id);
                      _batches = await _store.list();
                      final id = _batches.isEmpty
                          ? await _store.createBatch()
                          : _batches.first.id;
                      _selected.clear();
                      await _reload(id, replaceText: true);
                    }),
              child: const Text('यह ड्राफ्ट समूह हटाएँ'),
            ),
          ],
          TextButton(
            onPressed: _busy ? null : _leave,
            child: const Text('डाक सूची पर वापस जाएँ'),
          ),
        ],
      ),
    ),
  );

  Widget _draftCard(DakIntakeDraft draft) => Card(
    key: ValueKey('dak-intake-draft-${draft.id}'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (draft.saved)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_circle),
              title: Text(draft.record.title),
              subtitle: Text('सुरक्षित • डाक #${draft.savedDakId}'),
            )
          else
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _selected.contains(draft.id),
              title: Text(draft.record.title),
              subtitle: Text('${draft.record.mainCategoryLabel} • ${draft.record.letterTypeLabel}'),
              onChanged: _busy
                  ? null
                  : (selected) => setState(() {
                      if (selected == true)
                        _selected.add(draft.id);
                      else
                        _selected.remove(draft.id);
                    }),
            ),
          for (final entry in draft.record.category
              .personIdentityLabels(draft.record.value('subject')).entries)
            if (draft.record.personIdentity(entry.key).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('${entry.value}: ${draft.record.personIdentity(entry.key)}'),
              ),
          for (final entry in draft.record.fields.entries.where((entry) {
            final record = draft.record;
            final subject = record.value('subject');
            final owner = record.category.personLegacyOwner(entry.key, subject);
            return record.activeFieldKeys.contains(entry.key) &&
                !record.category.personIdentityLabels(subject).containsKey(entry.key) &&
                (owner == null || !DakPersonIdentity.containsPart(
                  record.personIdentity(owner), entry.value,
                ));
          }))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${DakRecord.fieldLabels[entry.key]}: ${entry.value}',
              ),
            ),
          for (final warning in draft.candidate.warnings) Text(warning),
          if (draft.error.isNotEmpty)
            Text(
              'Save नहीं हुआ: ${draft.error}',
              key: ValueKey('dak-intake-error-${draft.id}'),
            ),
          if (draft.sourcePages.isNotEmpty)
            Text(
              'स्रोत: ${draft.sourcePages.entries.map((e) => "${_batch!.sources.where((s) => s.id == e.key).firstOrNull?.name ?? e.key} पृष्ठ ${e.value.join(', ')}").join(' • ')}',
            ),
          ExpansionTile(
            title: const Text('मूल पाठ और अतिरिक्त जानकारी'),
            tilePadding: EdgeInsets.zero,
            children: [
              SelectableText(draft.candidate.originalText),
              for (final entry in draft.candidate.unmappedFields.entries)
                Text(
                  '${DakRecord.fieldLabels[entry.key] ?? entry.key}: ${entry.value}',
                ),
            ],
          ),
          if (!draft.saved) ...[
            CheckboxListTile(
              key: ValueKey('dak-intake-reviewed-${draft.id}'),
              contentPadding: EdgeInsets.zero,
              value: draft.reviewed,
              title: const Text('मूल से जानकारी जाँच ली'),
              onChanged: _busy ? null : (v) => _reviewed(draft, v == true),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy ? null : () => _edit(draft),
                  child: const Text('कॉलम / श्रेणी सुधारें'),
                ),
                if (_batch!.sources.isNotEmpty)
                  TextButton(
                    onPressed: _busy ? null : () => _chooseSources(draft),
                    child: const Text('स्रोत पृष्ठ चुनें'),
                  ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _ai(send: true, retryDraft: draft),
                  child: const Text('इस डाक की पहचान फिर करें'),
                ),
                FilledButton(
                  key: ValueKey('dak-intake-save-${draft.id}'),
                  onPressed: _busy || !draft.reviewed
                      ? null
                      : () => _save([draft]),
                  child: const Text('यह डाक सुरक्षित करें'),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
