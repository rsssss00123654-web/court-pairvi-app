import 'dart:typed_data';

import '../utils/scan_compression.dart';
import 'pairvi_ai.dart';

/// Produce a separate, validated attachment after the operator reviews a scan.
/// The original image/PDF file and the existing consent flow are unchanged.
class PairviAiScanUpload {
  static Future<PairviAiAttachment> photo({
    required String name,
    required Uint8List selectedPng,
    List<PairviAiAttachment> existing = const [],
  }) async {
    PairviAiClient.validateAttachments(existing);
    final remaining = PairviAiClient.maxFileBytes -
        existing.fold<int>(0, (total, file) => total + file.bytes.length);
    if (remaining <= 0 || existing.length >= PairviAiClient.maxAttachments) {
      throw const PairviAiException('AI दस्तावेज़ की सीमा पूरी हुई।',
        code: PairviAiErrorCode.requestRejected);
    }
    try {
      final copy = await ScanCompression.optimize(selectedPng, maxBytes: remaining);
      final attachment = PairviAiAttachment(name: name, bytes: copy.bytes,
        mimeType: copy.mimeType, pages: 1);
      PairviAiClient.validateAttachments([...existing, attachment]);
      return attachment;
    } on ScanCompressionException catch (e) {
      throw PairviAiException(e.message, code: PairviAiErrorCode.requestRejected);
    }
  }
}
