import 'dart:typed_data';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_scan_upload.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fallback.dart';
import 'package:court_pairvi_register/utils/scan_compression.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List document() {
  final image = img.Image(width: 128, height: 96, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  for (var y = 8; y < 80; y += 8) {
    for (var x = 8; x < 100; x++) {
      image.setPixelRgb(x, y, 15, 15, 15);
      if (x % 4 == 0) image.setPixelRgb(x, y + 1, 15, 15, 15);
    }
  }
  image.setPixelRgb(10, 90, 190, 20, 40);
  image.setPixelRgb(11, 90, 30, 60, 190);
  return img.encodePng(image, level: 0);
}

void main() {
  test('lossless compression preserves every pixel and original bytes', () async {
    final original = document();
    final before = Uint8List.fromList(original);
    final result = await ScanCompression.optimize(original,
      maxBytes: original.length, preferredBytes: 1000, allowLossy: false);
    expect(result.lossless, isTrue);
    expect(result.mimeType, 'image/png');
    expect(result.bytes.length, lessThan(original.length));
    final decoded = img.decodePng(result.bytes)!;
    final source = img.decodePng(original)!;
    expect(decoded.width, source.width);
    expect(decoded.height, source.height);
    expect(decoded.getBytes(order: img.ChannelOrder.rgba),
      orderedEquals(source.getBytes(order: img.ChannelOrder.rgba)));
    expect(original, orderedEquals(before));
  });

  test('small PNG is retained and impossible limit is rejected', () async {
    final original = document();
    final copy = await ScanCompression.optimize(original,
      maxBytes: original.length, preferredBytes: original.length);
    expect(copy.bytes, orderedEquals(original));
    await expectLater(ScanCompression.optimize(original,
      maxBytes: 8, allowLossy: false), throwsA(isA<ScanCompressionException>()));
    await expectLater(ScanCompression.optimize(Uint8List(10),
      maxBytes: 1000), throwsA(isA<ScanCompressionException>()));
  });

  test('edge guard rejects missing strokes, altered color and transparency', () {
    final rgba = Uint8List.fromList([255,255,255,255, 0,0,0,255, 180,20,40,255]);
    final rgb = Uint8List.fromList([255,255,255, 0,0,0, 180,20,40]);
    expect(ScanCompression.preservesDetail(rgba, rgb, 3, 1), isTrue);
    final blurred = Uint8List.fromList(rgb)..[3] = 90..[4] = 90..[5] = 90;
    expect(ScanCompression.preservesDetail(rgba, blurred, 3, 1), isFalse);
    final changed = Uint8List.fromList(rgb)..[6] = 140;
    expect(ScanCompression.preservesDetail(rgba, changed, 3, 1), isFalse);
    final transparent = Uint8List.fromList(rgba)..[3] = 0;
    expect(ScanCompression.preservesDetail(transparent, rgb, 3, 1), isFalse);
  });

  test('AI upload retains format, dimensions, page count and shared byte budget', () async {
    final original = document();
    final attachment = await PairviAiScanUpload.photo(name: 'test.png',
      selectedPng: original);
    expect(attachment.pages, 1);
    final image = img.decodeImage(attachment.bytes)!;
    expect(image.width, 128);
    expect(image.height, 96);
    expect(attachment.mimeType, ScanCompression.isJpeg(attachment.bytes)
      ? 'image/jpeg' : 'image/png');
    PairviAiClient.validateAttachments([attachment]);
    final full = PairviAiAttachment(name: 'other.pdf', pages: 1,
      bytes: Uint8List(PairviAiClient.maxFileBytes), mimeType: 'application/pdf');
    await expectLater(PairviAiScanUpload.photo(name: 'test.png',
      selectedPng: original, existing: [full]), throwsA(isA<PairviAiException>()));
  });

  test('rasterized PDF page uses real JPEG MIME and preserves ordering', () async {
    final pdf = PairviAiAttachment(name: 'test.pdf', bytes: Uint8List.fromList([37,80,68,70,45]),
      mimeType: 'application/pdf', pages: 2);
    final png = document();
    final jpeg = img.encodeJpg(img.decodePng(png)!);
    final images = await PairviFallbackClient.prepareAttachments(
      PairviFallbackProvider.groq, [pdf], rasterizePdf: (_, _) async => [jpeg, png]);
    expect(images.map((a) => a.mimeType), ['image/jpeg', 'image/png']);
    expect(images.map((a) => a.pages), [1,1]);
    expect(images.first.bytes, orderedEquals(jpeg));
    expect(images.last.bytes, orderedEquals(png));
  });
}
