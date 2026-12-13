import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../utils/ocr_page_layout.dart';
import '../utils/printed_ocr_parser.dart';
import 'cloud_vision_ocr.dart';

class LocalOcrException implements Exception {
  const LocalOcrException(this.message);
  final String message;
}

/// Android Play services downloads the recognition model separately. Only a
/// prepared model can process images; this service has no Cloud OCR fallback.
class LocalOcrService {
  static const channel = MethodChannel('com.pairvi.register/local_ocr');
  static const maxImageBytes = 20 * 1024 * 1024;
  static const maxSide = 3200;
  static const _maxBoxes = 16000;

  static Future<Object?> _invoke(String method, [Object? args]) async {
    try {
      return await channel.invokeMethod<Object?>(method, args)
          .timeout(const Duration(seconds: 60));
    } on MissingPluginException {
      throw const LocalOcrException('इस डिवाइस पर स्थानीय OCR उपलब्ध नहीं है।');
    } on TimeoutException {
      throw const LocalOcrException('स्थानीय OCR का समय पूरा हुआ। फिर प्रयास करें।');
    } on PlatformException catch (e) {
      throw LocalOcrException(switch (e.code) {
        'MODEL_NOT_READY' => 'पहले OCR सेटिंग में हिन्दी मॉडल तैयार करें।',
        'DOWNLOAD_FAILED' => 'मॉडल डाउनलोड नहीं हुआ। इंटरनेट और Google Play Services जाँचें।',
        'BUSY' => 'पहचान पहले से चल रही है। फिर प्रयास करें।',
        'INVALID_IMAGE' => 'फोटो की गुणवत्ता या आकार जाँचें। जरूरत हो तो क्रॉप करें।',
        'TEXT_LIMIT' => 'पृष्ठ का पाठ बहुत बड़ा है। छोटा हिस्सा चुनें।',
        _ => 'स्थानीय OCR पूरा नहीं हुआ। मॉडल, फोटो या Google Play Services जाँचें।',
      });
    }
  }

  static Future<bool> _flag(String method) async {
    final value = await _invoke(method);
    if (value is! bool) throw const LocalOcrException('स्थानीय OCR की स्थिति उपलब्ध नहीं है।');
    return value;
  }

  static Future<bool> status() => _flag('status');

  static Future<bool> isReady() async {
    try { return await status(); }
    on LocalOcrException { return false; }
  }

  /// Returns true only when Play services reports that the model is installed;
  /// false means the request was accepted, not that the download finished.
  static Future<bool> requestDownload() => _flag('download');

  static Future<CloudVisionResult> recognize(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxImageBytes) {
      throw const LocalOcrException('चित्र का आकार स्थानीय OCR की सीमा से अधिक है।');
    }
    return decode(await _invoke('recognize', {'bytes': bytes}));
  }

  /// Strictly validate the platform payload. An empty recognition is valid,
  /// but never invent fields from missing or out-of-bounds geometry.
  static CloudVisionResult decode(Object? result) {
    const invalid = LocalOcrException('स्थानीय OCR का उत्तर अमान्य है।');
    if (result is! Map) throw invalid;
    final raw = result['text'], w = result['width'], h = result['height'];
    final boxes = result['boxes'];
    if (raw is! String || raw.length > PrintedOcrParser.maxTextChars ||
        w is! num || h is! num || !w.isFinite || !h.isFinite ||
        w < 1 || h < 1 || w > maxSide || h > maxSide ||
        boxes is! List || boxes.length > _maxBoxes) throw invalid;
    final width = w.toDouble(), height = h.toDouble();
    final input = <OcrTextBox>[];
    var chars = 0;
    for (final item in boxes) {
      if (item is! Map || item['text'] is! String) throw invalid;
      final value = item['text'] as String;
      final left = item['left'], top = item['top'], right = item['right'], bottom = item['bottom'];
      if (left is! num || top is! num || right is! num || bottom is! num ||
          !left.isFinite || !top.isFinite || !right.isFinite || !bottom.isFinite ||
          left < 0 || top < 0 || right > width || bottom > height ||
          right <= left || bottom <= top) continue;
      chars += value.length;
      if (chars > PrintedOcrParser.maxTextChars) throw invalid;
      input.add(OcrTextBox(value, left.toDouble(), top.toDouble(),
        right.toDouble(), bottom.toDouble()));
    }
    final layout = OcrPageLayout.reconstruct(input, fallback: raw);
    return CloudVisionResult(raw, layout, width, height);
  }
}

class LocalOcrSession implements OcrRecognitionSession {
  LocalOcrSession({required bool Function() isCancelled}) : _cancelled = isCancelled;
  final bool Function() _cancelled;
  int _requests = 0;

  @override
  bool get isLocal => true;

  @override
  Future<CloudVisionResult> recognize(Uint8List bytes) async {
    if (_cancelled()) throw const OcrScanCancelled();
    if (_requests >= PrintedOcrParser.maxPages) {
      throw const LocalOcrException('एक स्कैन में अधिकतम 20 पृष्ठ पढ़ें।');
    }
    _requests++;
    final result = await LocalOcrService.recognize(bytes);
    if (_cancelled()) throw const OcrScanCancelled();
    return result;
  }
}
