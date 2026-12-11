import 'package:court_pairvi_register/utils/ocr_document_crop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const width = 100, height = 160;

  void fill(
    List<int> pixels,
    int left,
    int top,
    int right,
    int bottom,
    int value,
  ) {
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        pixels[y * width + x] = value;
      }
    }
  }

  OcrDocumentCrop? suggest(List<int> pixels) =>
      OcrDocumentCrop.suggest(luminance: pixels, width: width, height: height);

  test(
    'suggests whole paper between dark phone chrome, keeping all columns',
    () {
      final pixels = List<int>.filled(width * height, 18);
      fill(pixels, 0, 50, width, 112, 245);
      // Synthetic witness table, including thin grid lines and text fragments.
      for (var y = 57; y < 108; y += 10) {
        fill(pixels, 0, y, width, y + 1, 30);
        fill(pixels, 8, y + 3, 20, y + 4, 35);
        fill(pixels, 30, y + 3, 45, y + 4, 35);
        fill(pixels, 60, y + 3, 85, y + 4, 35);
      }
      fill(pixels, 24, 50, 25, 112, 30);
      fill(pixels, 52, 50, 53, 112, 30);
      fill(pixels, 5, 5, 15, 8, 240); // phone clock
      fill(pixels, 8, 143, 22, 148, 240); // toolbar controls
      fill(pixels, 72, 143, 88, 148, 240);

      final crop = suggest(pixels)!;
      expect(crop.left, 0);
      expect(crop.right, 1);
      expect(crop.top, lessThanOrEqualTo(50 / height));
      expect(crop.top, greaterThan(45 / height));
      expect(crop.bottom, greaterThanOrEqualTo(112 / height));
      expect(crop.bottom, lessThan(117 / height));
    },
  );

  test('does not trim ordinary bright pages or low contrast photos', () {
    expect(suggest(List<int>.filled(width * height, 245)), isNull);
    final grayPhoto = List<int>.filled(width * height, 150);
    fill(grayPhoto, 15, 35, 85, 125, 225);
    expect(suggest(grayPhoto), isNull);
  });

  test('does not suggest phone controls or unreadable dark images', () {
    final controls = List<int>.filled(width * height, 20);
    fill(controls, 0, 10, width, 20, 245);
    fill(controls, 0, 140, width, 150, 245);
    expect(suggest(controls), isNull);
    expect(suggest(List<int>.filled(width * height, 20)), isNull);
  });

  test('does not choose between two equally plausible pages', () {
    final pages = List<int>.filled(width * height, 20);
    fill(pages, 10, 15, 90, 65, 245);
    fill(pages, 10, 90, 90, 140, 245);
    expect(suggest(pages), isNull);
  });

  test('invalid or oversized samples receive no suggestion', () {
    expect(
      OcrDocumentCrop.suggest(
        luminance: const [],
        width: width,
        height: height,
      ),
      isNull,
    );
    expect(
      OcrDocumentCrop.suggest(
        luminance: List<int>.filled(100, 255),
        width: 10,
        height: 10,
      ),
      isNull,
    );
    expect(
      OcrDocumentCrop.suggest(luminance: const [], width: 257, height: 257),
      isNull,
    );
    expect(
      OcrDocumentCrop.suggest(
        luminance: List<int>.filled(width * height, -1),
        width: width,
        height: height,
      ),
      isNull,
    );
  });
}
