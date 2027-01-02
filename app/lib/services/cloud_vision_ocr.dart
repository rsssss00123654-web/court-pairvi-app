import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../utils/ocr_page_layout.dart';
import '../utils/printed_ocr_parser.dart';
import '../utils/secure_settings.dart';

class CloudOcrException implements Exception {
  const CloudOcrException(this.message);
  final String message;
}

class CloudVisionSettings {
  static const _key = 'cloud_vision_personal_api_key_v1';
  static bool validKey(String value) =>
      RegExp(r'^[A-Za-z0-9_-]{20,128}$').hasMatch(value);
  static Future<String?> readKey() async {
    final value = await SecureSettings.read(_key).timeout(const Duration(seconds: 2));
    return value != null && validKey(value) ? value : null;
  }

  static Future<void> saveKey(String value) async {
    final key = value.trim();
    if (!validKey(key)) {
      throw const CloudOcrException('Google Cloud API Key का प्रारूप अमान्य है।');
    }
    await SecureSettings.write(_key, key);
  }

  static Future<void> removeKey() => SecureSettings.delete(_key);
}

class CloudVisionResult {
  const CloudVisionResult(this.rawText, this.layout, this.width, this.height, {
    this.alternativeTexts = const [], this.engineNotes = const [],
  });
  final String rawText;
  final OcrPageLayout layout;
  final double width, height;
  final List<String> alternativeTexts;
  final List<String> engineNotes;
}

/// Common bounded recognition result; the existing layout/parser works with
/// either on-device or explicitly authorized Cloud OCR.
abstract interface class OcrRecognitionSession {
  bool get isLocal;
  Future<CloudVisionResult> recognize(Uint8List bytes);
}

/// One explicitly authorized scan. No persistence, retry or implicit upload.
class CloudOcrSession implements OcrRecognitionSession {
  @override
  bool get isLocal => false;
  CloudOcrSession({
    required String apiKey,
    required bool Function() isCancelled,
  }) : _apiKey = apiKey, _isCancelled = isCancelled {
    if (!CloudVisionSettings.validKey(apiKey)) {
      throw const CloudOcrException('Cloud OCR की सेटिंग अमान्य है।');
    }
  }
  final String _apiKey;
  final bool Function() _isCancelled;
  int _requests = 0;

  @override
  Future<CloudVisionResult> recognize(Uint8List bytes) async {
    if (_isCancelled()) throw const OcrScanCancelled();
    if (_requests >= PrintedOcrParser.maxPages) {
      throw const CloudOcrException('Cloud OCR में अधिकतम 20 पृष्ठ प्रति स्कैन हैं।');
    }
    _requests++;
    final result = await CloudVisionOcr.recognize(bytes, apiKey: _apiKey,
      isCancelled: _isCancelled);
    if (_isCancelled()) throw const OcrScanCancelled();
    return result;
  }
}

/// Fixed Google endpoint, TLS, no redirects, no logging or document retention
/// in the app's cloud client. Google processes the selected image remotely.
class CloudVisionOcr {
  static const maxImageBytes = 7000000; // base64 fits 10 MB JSON request limit
  static const _maxResponseBytes = 12000000;
  static final endpoint =
      Uri.https('vision.googleapis.com', '/v1/images:annotate');

  static Map<String, Object> requestBody(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxImageBytes) {
      throw const CloudOcrException('Cloud OCR चित्र 7 MB से बड़ा या खाली है।');
    }
    return {
      'requests': [
        {
          'image': {'content': base64Encode(bytes)},
          'features': [
            {'type': 'DOCUMENT_TEXT_DETECTION'},
          ],
        },
      ],
    };
  }

  static Future<CloudVisionResult> recognize(
    Uint8List bytes, {
    required String apiKey,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true) throw const OcrScanCancelled();
    if (!CloudVisionSettings.validKey(apiKey)) {
      throw const CloudOcrException('पहले मान्य Google Cloud API Key सुरक्षित करें।');
    }
    final body = utf8.encode(jsonEncode(requestBody(bytes)));
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      return await _post(client, apiKey, body, isCancelled).timeout(const Duration(seconds: 60));
    } on OcrScanCancelled {
      rethrow;
    } on CloudOcrException {
      rethrow;
    } on TimeoutException {
      throw const CloudOcrException('Cloud OCR का समय पूरा हुआ। फिर से प्रयास करें।');
    } catch (_) {
      // Never expose the request, API key, server body, or image in errors.
      throw const CloudOcrException('Cloud OCR कनेक्शन या उत्तर अमान्य है। इंटरनेट जाँचें।');
    } finally {
      client.close(force: true);
    }
  }

  static Future<CloudVisionResult> _post(
    HttpClient client, String apiKey, List<int> body,
    bool Function()? isCancelled,
  ) async {
    void check() {
      if (isCancelled?.call() == true) throw const OcrScanCancelled();
    }
    check();
    final request = await client.postUrl(endpoint);
    check();
    request.followRedirects = false;
    request.headers.set('x-goog-api-key', apiKey);
    request.headers.contentType = ContentType.json;
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    check();
    if (response.statusCode != HttpStatus.ok) {
      throw _statusError(response.statusCode);
    }
    if (response.contentLength > _maxResponseBytes) {
      throw const CloudOcrException('Cloud OCR का उत्तर निर्धारित सीमा से बड़ा है।');
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in response) {
      check();
      if (data.length + chunk.length > _maxResponseBytes) {
        throw const CloudOcrException('Cloud OCR का उत्तर निर्धारित सीमा से बड़ा है।');
      }
      data.add(chunk);
    }
    check();
    return decodeResponse(jsonDecode(utf8.decode(data.takeBytes())));
  }

  static CloudOcrException _statusError(int status) => switch (status) {
    400 => const CloudOcrException('Cloud OCR अनुरोध या API Key अमान्य है।'),
    401 || 403 => const CloudOcrException(
        'Google ने अनुमति नहीं दी। API Key, Vision API, billing और restrictions जाँचें।'),
    429 => const CloudOcrException('Cloud OCR की quota सीमा पूरी हो गई है।'),
    _ => const CloudOcrException('Google Cloud OCR अभी उपलब्ध नहीं है।'),
  };

  // JSON objects have string keys. Accept an empty or generically typed
  // map from a caller too, but do not interpret scalars as valid objects.
  static bool _isObject(Object? value) =>
      value is Map && value.keys.every((key) => key is String);

  static Map<String, dynamic> _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map && _isObject(value)) {
      return Map<String, dynamic>.from(value);
    }
    return const {};
  }
  static List<dynamic> _list(Object? value) => value is List ? value : const [];

  static CloudVisionResult decodeResponse(Object? payload) {
    final root = _map(payload);
    final responses = _list(root['responses']);
    if (root.containsKey('error') || responses.length != 1 ||
        !_isObject(responses.single)) {
      throw const CloudOcrException('Cloud OCR का उत्तर अमान्य है।');
    }
    final item = _map(responses.single);
    if (item.containsKey('error')) {
      final code = _map(item['error'])['code'];
      throw switch (code) {
        3 => _statusError(400),
        7 || 16 => _statusError(403),
        8 => _statusError(429),
        _ => _statusError(500),
      };
    }
    if (item.containsKey('fullTextAnnotation') &&
        !_isObject(item['fullTextAnnotation'])) {
      throw const CloudOcrException('Cloud OCR का उत्तर अमान्य है।');
    }
    final annotation = _map(item['fullTextAnnotation']);
    final raw = annotation['text'];
    if (raw != null && raw is! String) {
      throw const CloudOcrException('Cloud OCR का पाठ अमान्य है।');
    }
    final text = raw as String? ?? '';
    if (text.length > PrintedOcrParser.maxTextChars) {
      throw const CloudOcrException('Cloud OCR का पाठ निर्धारित सीमा से बड़ा है।');
    }
    final pages = _list(annotation['pages']);
    // One request contains exactly one raster image. Do not invent coordinates
    // if Google supplies no page metadata or an unexpected page count.
    if (pages.length != 1) {
      return CloudVisionResult(text, OcrPageLayout(text, const {}), 0, 0);
    }
    final page = _map(pages.single);
    final rawWidth = page['width'], rawHeight = page['height'];
    final width = rawWidth is num ? rawWidth.toDouble() : 0.0;
    final height = rawHeight is num ? rawHeight.toDouble() : 0.0;
    if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
      return CloudVisionResult(text, OcrPageLayout(text, const {}), 0, 0);
    }
    final boxes = <OcrTextBox>[];
    var geometryChars = 0;
    for (final block in _list(page['blocks'])) {
      for (final paragraph in _list(_map(block)['paragraphs'])) {
        for (final value in _list(_map(paragraph)['words'])) {
          if (boxes.length >= 20000) {
            return CloudVisionResult(text, OcrPageLayout(text, const {}), width, height);
          }
          final word = _map(value);
          final symbols = _list(word['symbols']);
          final valueText = symbols.map((s) {
            final char = _map(s)['text'];
            return char is String ? char : '';
          }).join();
          if (valueText.trim().isEmpty) continue;
          geometryChars += valueText.length;
          if (geometryChars > PrintedOcrParser.maxTextChars) {
            return CloudVisionResult(text, OcrPageLayout(text, const {}), width, height);
          }
          final polygon = _map(word['boundingBox']);
          final vertices = _list(polygon['vertices']);
          final normalized = vertices.isEmpty;
          final points = normalized ? _list(polygon['normalizedVertices']) : vertices;
          if (points.length != 4 || points.any((v) => !_isObject(v))) continue;
          final xs = <double>[], ys = <double>[];
          var valid = true;
          for (final vertex in points) {
            final p = _map(vertex);
            final x = p['x'] ?? 0, y = p['y'] ?? 0;
            if (x is! num || y is! num) { valid = false; break; }
            xs.add(x.toDouble() * (normalized ? width : 1));
            ys.add(y.toDouble() * (normalized ? height : 1));
          }
          if (!valid || xs.any((x) => !x.isFinite || x < 0 || x > width) ||
              ys.any((y) => !y.isFinite || y < 0 || y > height)) continue;
          final box = OcrTextBox(valueText, xs.reduce(math.min), ys.reduce(math.min),
              xs.reduce(math.max), ys.reduce(math.max));
          if (box.valid) boxes.add(box);
        }
      }
    }
    return CloudVisionResult(
      text, OcrPageLayout.reconstruct(boxes, fallback: text), width, height,
    );
  }
}
