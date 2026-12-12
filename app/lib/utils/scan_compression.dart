import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A temporary transport copy, never a replacement for the source file.
class ScanUploadCopy {
  const ScanUploadCopy(this.bytes, this.mimeType, {required this.lossless});
  final Uint8List bytes;
  final String mimeType;
  final bool lossless;
}

class ScanCompressionException implements Exception {
  const ScanCompressionException(this.message);
  final String message;
}

/// Operates on the opaque, metadata-free PNG from the crop/raster pipeline.
/// Never changes dimensions, removes color, thresholds ink, or sharpens text.
/// JPEG is optional and accepted only after a conservative pixel/edge check;
/// that check is not a guarantee of identical OCR recognition.
class ScanCompression {
  static const maxSide = 4096;
  static const targetBytes = 850000;

  static Future<ScanUploadCopy> optimize(Uint8List png, {
    required int maxBytes,
    int preferredBytes = targetBytes,
    bool allowLossy = true,
  }) => compute(_optimize, (png: png, maxBytes: maxBytes,
      preferredBytes: preferredBytes, allowLossy: allowLossy));

  static bool isJpeg(Uint8List bytes) => bytes.length >= 3 &&
      bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff;

  static ScanUploadCopy _optimize(
    ({Uint8List png, int maxBytes, int preferredBytes, bool allowLossy}) input,
  ) {
    final png = input.png;
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (input.maxBytes <= 0 || input.preferredBytes <= 0 ||
        png.length < 33 || !listEquals(png.sublist(0, 8), signature)) {
      throw const ScanCompressionException('मान्य स्कैन चित्र नहीं मिला।');
    }
    final header = ByteData.sublistView(png);
    final width = header.getUint32(16), height = header.getUint32(20);
    if (width < 1 || height < 1 || width > maxSide || height > maxSide) {
      throw const ScanCompressionException('स्कैन का आकार सुरक्षित सीमा से अधिक है।');
    }
    final goal = input.preferredBytes < input.maxBytes
        ? input.preferredBytes : input.maxBytes;
    // The crop/raster source is already a locally generated PNG.
    if (png.length <= goal) return ScanUploadCopy(png, 'image/png', lossless: true);
    final source = img.decodePng(png);
    if (source == null || source.width != width || source.height != height ||
        source.numFrames != 1) {
      throw const ScanCompressionException('स्कैन चित्र नहीं पढ़ा जा सका।');
    }
    var best = ScanUploadCopy(png, 'image/png', lossless: true);
    final rgba = source.getBytes(order: img.ChannelOrder.rgba);
    // A second lossless encode may be smaller; verify every decoded pixel.
    final packed = img.encodePng(source, level: 9, singleFrame: true);
    if (packed.length < best.bytes.length) {
      final decoded = img.decodePng(packed);
      if (decoded != null && decoded.width == width && decoded.height == height &&
          listEquals(rgba, decoded.getBytes(order: img.ChannelOrder.rgba))) {
        best = ScanUploadCopy(packed, 'image/png', lossless: true);
      }
    }
    if (best.bytes.length <= goal) return best;
    // Preserve transparency rather than flattening a transparent image.
    var opaque = rgba.length == width * height * 4;
    for (var i = 3; opaque && i < rgba.length; i += 4) {
      if (rgba[i] != 255) opaque = false;
    }
    if (input.allowLossy && opaque) {
      for (final quality in [98, 95]) {
        final jpeg = img.encodeJpg(source, quality: quality, chroma: img.JpegChroma.yuv444);
        // Do not sacrifice any quality for a negligible size reduction.
        if (jpeg.length >= best.bytes.length * 0.85) continue;
        final decoded = img.decodeJpg(jpeg);
        if (decoded == null || decoded.width != width || decoded.height != height) continue;
        final rgb = decoded.getBytes(order: img.ChannelOrder.rgb);
        if (!preservesDetail(rgba, rgb, width, height)) continue;
        best = ScanUploadCopy(jpeg, 'image/jpeg', lossless: false);
        // Prefer the first accepted, higher quality JPEG, if it fits.
        if (jpeg.length <= goal) return best;
      }
    }
    if (best.bytes.length > input.maxBytes) {
      throw const ScanCompressionException(
        'स्पष्टता बचाते हुए चित्र आकार सीमा में नहीं आया। केवल जरूरी हिस्सा चुनें या कम पृष्ठ एक साथ जोड़ें।');
    }
    return best;
  }

  /// Scan all pixels (not only sampled patches), including colored marks and
  /// thin strokes. Bound absolute RGB/luma errors and local edge weakening.
  static bool preservesDetail(Uint8List original, Uint8List candidate, int width, int height) {
    final pixels = width * height;
    if (width < 1 || height < 1 ||
        original.length != pixels * 4 || candidate.length != pixels * 3) return false;
    int luma(Uint8List bytes, int i) =>
        (77 * bytes[i] + 150 * bytes[i + 1] + 29 * bytes[i + 2]) >> 8;
    var totalError = 0;
    for (var p = 0; p < pixels; p++) {
      final a = p * 4, b = p * 3;
      if (original[a + 3] != 255) return false;
      for (var c = 0; c < 3; c++) {
        if ((original[a + c] - candidate[b + c]).abs() > 18) return false;
      }
      final from = luma(original, a), to = luma(candidate, b);
      final error = (from - to).abs();
      if (error > 10) return false;
      totalError += error;
      bool edgeOk(int neighbor) {
        final sourceEdge = from - luma(original, neighbor * 4);
        if (sourceEdge.abs() < 12) return true;
        final encodedEdge = to - luma(candidate, neighbor * 3);
        // Keep the direction of the stroke and most of its contrast.
        return (sourceEdge > 0) == (encodedEdge > 0) &&
            encodedEdge.abs() >= sourceEdge.abs() * 0.8;
      }
      if (p % width != 0 && !edgeOk(p - 1)) return false;
      if (p >= width && !edgeOk(p - width)) return false;
    }
    return totalError <= pixels * 2;
  }
}
