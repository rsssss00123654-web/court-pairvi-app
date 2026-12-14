import 'dart:typed_data';
import '../utils/dak_ocr_parser.dart';
import '../utils/ocr_page_layout.dart';
import '../utils/printed_ocr_parser.dart';
import '../utils/scan_compression.dart';
import '../utils/secure_settings.dart';
import 'cloud_vision_ocr.dart';
import 'pairvi_ai.dart';
import 'pairvi_ai_fusion.dart';

enum UnifiedOcrMode {
  offline, smart, combined, parallel;

  String get label => switch (this) {
    offline => 'ऑफलाइन', smart => 'Smart Auto',
    combined => 'Combined', parallel => 'Parallel',
  };
  String get description => switch (this) {
    offline => 'केवल फोन पर; कोई OCR/AI अपलोड नहीं।',
    smart => 'पहले फोन पर; अधूरी या विरोधी जानकारी में ऑनलाइन जाँच।',
    combined => 'स्थानीय और Vision OCR, फिर चुने AI की संयुक्त जाँच।',
    parallel => 'स्थानीय और Vision साथ; चुने AI भी सीमित समानांतर रूप में।',
  };
  bool get usesCloud => this != offline;
  bool get allEngines => this == combined || this == parallel;
  static UnifiedOcrMode parse(String? value) =>
      values.where((mode) => mode.name == value).firstOrNull ?? offline;
  // Preserve the user's selected combined list and all provider credentials.
  PairviAiPolicy aiPolicy(PairviAiPolicy saved) => switch (this) {
    offline => saved, // no remote calls in offline mode
    smart => saved.copyWith(mode: PairviAiMode.fallback, parallel: false,
      order: saved.order.where(saved.combined.contains).toList()),
    combined || parallel => saved.copyWith(
      mode: PairviAiMode.combined, parallel: this == parallel),
  };
}

class UnifiedOcrSettings {
  static const key = 'unified_ocr_mode_v1';
  static Future<UnifiedOcrMode?> readSelected({PairviAiSettingsStore? store,
      SecureValueStore? preferenceStore}) async {
    try {
      final raw = await (store != null ? store.read(key) :
        (preferenceStore ?? SecureSettings.valueStore).read(key))
          .timeout(const Duration(seconds: 2));
      return raw == null ? null : UnifiedOcrMode.parse(raw);
    } catch (_) {
      return UnifiedOcrMode.offline;
    }
  }
  static Future<UnifiedOcrMode> read({PairviAiSettingsStore? store,
      SecureValueStore? preferenceStore}) async =>
      await readSelected(store: store, preferenceStore: preferenceStore)
        ?? UnifiedOcrMode.offline;
  static Future<void> save(UnifiedOcrMode mode, {PairviAiSettingsStore? store}) =>
      store == null ? SecureSettings.write(key, mode.name) : store.write(key, mode.name);
}

/// Distinct OCR readings, shared parser and consent. Online failure preserves
/// valid local evidence. Cancellation is never turned into a fallback call.
class UnifiedOcrSession implements OcrRecognitionSession {
  UnifiedOcrSession({
    required this.mode,
    required OcrRecognitionSession local,
    required Future<OcrRecognitionSession?> Function() authorizeCloud,
    required bool Function() cancelled,
    this.collectAiImages = true,
  }) : _local = local, _authorizeCloud = authorizeCloud, _cancelled = cancelled;
  final UnifiedOcrMode mode;
  final bool collectAiImages;
  final OcrRecognitionSession _local;
  final Future<OcrRecognitionSession?> Function() _authorizeCloud;
  final bool Function() _cancelled;
  Future<OcrRecognitionSession?>? _cloud;
  bool _remoteFailed = false;
  @override
  bool get isLocal => true;

  void _check() {
    if (_cancelled()) throw const OcrScanCancelled();
  }

  static List<String> readings(CloudVisionResult result) =>
      [result.layout.text, result.rawText, ...result.alternativeTexts]
          .where((text) => text.trim().isNotEmpty).toSet().toList();

  /// A completeness heuristic, not a confidence probability.
  static bool needsFurtherReview(OcrDraft draft) {
    if (!draft.hasRecognizedText || draft.unresolvedPersonRows != 0 ||
        draft.candidates.any((c) => !c.isPerson && draft.hasConflict(c.key))) return true;
    try {
      final pages = DakOcrParser.parseDraft(draft);
      if (pages.length == draft.pageCount &&
          pages.every((p) => p.category != null && !p.requiresDocumentSplit &&
              p.conflictedFields.isEmpty && p.fields.length >= 4 &&
              (p.fields.containsKey('crime_no') || p.fields.containsKey('next_date') ||
               p.fields.containsKey('case_no')))) return false;
    } catch (_) { /* unknown category is not evidence of completeness */ }
    final fields = draft.candidates.where((c) => !c.isPerson && !c.superseded)
        .map((c) => c.key).toSet();
    return !(draft.pageCount == 1 && fields.length >= 5 &&
        fields.contains('court') && fields.contains('next_date') &&
        (fields.contains('cnr') ||
         (fields.contains('crime_no') && fields.contains('year') && fields.contains('thana'))));
  }

  Future<({CloudVisionResult? result, String note})> _readLocal(Uint8List bytes) async {
    _check();
    try {
      final result = await _local.recognize(bytes);
      _check();
      return (result: result, note: readings(result).isEmpty
          ? 'ML Kit: स्पष्ट पाठ नहीं मिला।' : 'ML Kit: स्थानीय पाठ प्राप्त।');
    } on OcrScanCancelled {
      rethrow;
    } catch (_) {
      _check();
      return (result: null, note: 'ML Kit: स्थानीय पहचान पूरी नहीं हुई।');
    }
  }

  Future<({CloudVisionResult? result, String note})> _readCloud(Uint8List bytes) async {
    _check();
    if (_remoteFailed) return (result: null, note: 'Cloud Vision: इस स्कैन में आगे अनुरोध नहीं भेजे गए।');
    try {
      final cloud = await (_cloud ??= _authorizeCloud());
      _check();
      if (cloud == null) return (result: null, note: 'Cloud Vision: Key या अनुमति उपलब्ध नहीं।');
      final input = bytes.length <= CloudVisionOcr.maxImageBytes
          ? bytes : (await ScanCompression.optimize(bytes,
              maxBytes: CloudVisionOcr.maxImageBytes)).bytes;
      _check();
      final result = await cloud.recognize(input);
      _check();
      return (result: result, note: readings(result).isEmpty
          ? 'Cloud Vision: स्पष्ट पाठ नहीं मिला।' : 'Cloud Vision: पाठ प्राप्त।');
    } on OcrScanCancelled {
      rethrow;
    } catch (_) {
      _check();
      _remoteFailed = true;
      return (result: null, note: 'Cloud Vision: पहचान पूरी नहीं हुई; स्थानीय पाठ सुरक्षित है।');
    }
  }

  bool _weak(CloudVisionResult? value) {
    if (value == null) return true;
    final texts = readings(value);
    if (texts.isEmpty) return true;
    try {
      return needsFurtherReview(PrintedOcrParser.parseAlternatives([texts]));
    } catch (_) { return true; }
  }

  @override
  Future<CloudVisionResult> recognize(Uint8List bytes) async {
    _check();
    if (mode == UnifiedOcrMode.offline) return _local.recognize(bytes);
    final List<({CloudVisionResult? result, String note})> outcomes;
    if (mode == UnifiedOcrMode.parallel) {
      outcomes = await Future.wait([_readLocal(bytes), _readCloud(bytes)]);
    } else {
      final local = await _readLocal(bytes);
      outcomes = [local];
      if (mode.allEngines || _weak(local.result)) {
        outcomes.add(await _readCloud(bytes));
      } else {
        outcomes.add((result: null, note: 'Smart Auto: स्पष्ट स्थानीय फ़ील्ड; Cloud Vision नहीं चलाया।'));
      }
    }
    _check();
    final results = [for (final item in outcomes) if (item.result != null) item.result!];
    final primary = results.where((r) => readings(r).isNotEmpty).firstOrNull
        ?? const CloudVisionResult('', OcrPageLayout('', {}), 0, 0);
    final alternatives = <String>{for (final r in results) ...readings(r)}
      ..remove(primary.rawText)..remove(primary.layout.text);
    return CloudVisionResult(primary.rawText, primary.layout, primary.width, primary.height,
      alternativeTexts: List.unmodifiable(alternatives),
      engineNotes: List.unmodifiable(outcomes.map((o) => o.note)));
  }
}
