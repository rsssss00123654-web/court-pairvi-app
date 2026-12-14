import 'package:flutter/material.dart';
import '../services/cloud_vision_ocr.dart';
import '../services/local_ocr.dart';
import '../utils/printed_ocr_parser.dart';

/// The same local/cloud OCR authorization in every receiving form.
/// Failure or model unavailability never authorizes an external upload.
class OcrSessionAccess {
  static Future<OcrRecognitionSession> authorize(
    BuildContext context, {
    required bool useCloud,
    required bool Function() cancelled,
    bool allowEmbeddedText = false,
    String sourceDescription = 'चुना दस्तावेज़',
  }) async {
    bool inactive() => !context.mounted || cancelled();
    if (inactive()) throw const OcrScanCancelled();
    if (!useCloud) {
      if (!allowEmbeddedText && !await LocalOcrService.isReady()) {
        if (inactive()) throw const OcrScanCancelled();
        throw const LocalOcrException('ऑफलाइन OCR शुरू नहीं हुआ। स्कैन सेटिंग में स्थानीय परीक्षण करें या अलग से Cloud OCR / AI चुनें।');
      }
      if (inactive()) throw const OcrScanCancelled();
      return LocalOcrSession(isCancelled: inactive);
    }
    final key = await CloudVisionSettings.readKey();
    if (inactive()) throw const OcrScanCancelled();
    if (key == null) {
      throw const CloudOcrException('Cloud OCR के लिए स्कैन सेटिंग्स में API Key सुरक्षित करें।');
    }
    final allowed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Google Vision OCR की अनुमति'),
        content: Text('$sourceDescription Google के सर्वर पर भेजा जाएगा। शुल्क लग सकता है। केवल विभागीय अनुमति वाले दस्तावेज़ भेजें।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द')),
          FilledButton(
            key: const ValueKey('shared-cloud-ocr-confirm'),
            onPressed: () => Navigator.pop(ctx, true), child: const Text('अनुमति दें')),
        ],
      ),
    );
    if (allowed != true || inactive()) throw const OcrScanCancelled();
    return CloudOcrSession(apiKey: key, isCancelled: inactive);
  }
}
