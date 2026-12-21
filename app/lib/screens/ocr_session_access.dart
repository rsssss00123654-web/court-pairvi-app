import 'package:flutter/material.dart';
import '../services/cloud_vision_ocr.dart';
import '../services/local_ocr.dart';
import '../services/unified_ocr.dart';
import '../utils/printed_ocr_parser.dart';

/// A mode is a preference, not consent. Declining Cloud keeps local OCR.
class OcrSessionAccess {
  static Future<OcrRecognitionSession> authorize(
    BuildContext context, {
    required bool useCloud,
    required bool Function() cancelled,
    bool allowEmbeddedText = false,
    String sourceDescription = 'चुना दस्तावेज़',
    UnifiedOcrMode? mode,
    bool collectAiImages = true,
    bool forDak = false,
  }) async {
    bool inactive() => !context.mounted || cancelled();
    if (inactive()) throw const OcrScanCancelled();
    Future<OcrRecognitionSession?> cloud({required bool explicit}) async {
      final key = await CloudVisionSettings.readKey().timeout(const Duration(seconds: 2));
      if (inactive()) throw const OcrScanCancelled();
      if (key == null) {
        if (explicit) throw const CloudOcrException('Cloud OCR के लिए स्कैन सेटिंग्स में API Key सुरक्षित करें।');
        return null;
      }
      final allowed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Google Vision OCR की अनुमति'),
          content: Text('$sourceDescription Google के सर्वर पर भेजा जाएगा। शुल्क लग सकता है। केवल विभागीय अनुमति वाले दस्तावेज़ भेजें।'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: Text(explicit ? 'रद्द' : 'केवल फोन पर')),
            FilledButton(key: const ValueKey('shared-cloud-ocr-confirm'),
              onPressed: () => Navigator.pop(ctx, true), child: const Text('अनुमति दें')),
          ],
        ),
      );
      if (inactive()) throw const OcrScanCancelled();
      if (allowed != true) {
        if (explicit) throw const OcrScanCancelled();
        return null;
      }
      return CloudOcrSession(apiKey: key, isCancelled: inactive);
    }
    if (useCloud) return (await cloud(explicit: true))!;
    final selected = mode ?? await UnifiedOcrSettings.read();
    if (inactive()) throw const OcrScanCancelled();
    if (!selected.usesCloud && !allowEmbeddedText && !await LocalOcrService.isReady()) {
      if (inactive()) throw const OcrScanCancelled();
      throw const LocalOcrException('ऑफलाइन OCR शुरू नहीं हुआ। स्कैन सेटिंग में स्थानीय परीक्षण करें।');
    }
    if (inactive()) throw const OcrScanCancelled();
    return UnifiedOcrSession(mode: selected, local: LocalOcrSession(isCancelled: inactive),
      authorizeCloud: () => cloud(explicit: false), cancelled: inactive,
      collectAiImages: collectAiImages, forDak: forDak);
  }
}
