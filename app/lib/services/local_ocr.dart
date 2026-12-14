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

/// The Devanagari/Latin model is bundled into the Android APK.
/// No separate download or automatic cloud fallback is performed.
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
        'UNAVAILABLE' => 'ऐप का ऑफलाइन OCR शुरू नहीं हुआ। ऐप फिर खोलें या सही अपडेट जाँचें।',
        'LOW_MEMORY' => 'फोन में पर्याप्त मेमोरी नहीं है। अन्य ऐप बंद करें या छोटा पृष्ठ चुनें।',
        'SELF_TEST_FAILED' => 'स्थानीय OCR का नमूना परीक्षण पूरा नहीं हुआ। फिर जाँचें।',
        'RECOGNITION_FAILED' => 'स्थानीय पहचान विफल रही। साफ फोटो या छोटा हिस्सा चुनें।',
        'BUSY' => 'पहचान पहले से चल रही है। फिर प्रयास करें।',
        'INVALID_IMAGE' => 'फोटो की गुणवत्ता या आकार जाँचें। जरूरत हो तो क्रॉप करें।',
        'TEXT_LIMIT' => 'पृष्ठ का पाठ बहुत बड़ा है। छोटा हिस्सा चुनें।',
        _ => 'स्थानीय OCR पूरा नहीं हुआ। ऐप फिर खोलें या फोटो जाँचें।',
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

  /// Real on-device recognition of a synthetic mixed-script sample.
  /// Status alone does not establish recognition quality.
  static Future<({String recognized, bool passed})> selfTest() async {
    final result = decode(await _invoke('selfTest'));
    final text = result.rawText;
    final normalized = text.toUpperCase()
      .replaceAllMapped(RegExp(r'[०-९]'),
        (match) => (match[0]!.codeUnitAt(0) - 0x0966).toString())
      .replaceAll(RegExp(r'\s+'), '');
    return (recognized: text,
      passed: normalized.contains('अपराधसंख्या') &&
        normalized.contains('125/2026') && normalized.contains('CJM-18'));
  }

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
