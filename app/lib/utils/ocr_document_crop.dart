import 'dart:math' as math;

/// A suggested paper area in normalized image coordinates. The operator must
/// still inspect and accept it; this never changes the original image.
class OcrDocumentCrop {
  const OcrDocumentCrop(this.left, this.top, this.right, this.bottom);

  final double left, top, right, bottom;

  /// Finds a large light rectangle between dark screenshot margins. General
  /// photos, small controls, and multiple plausible pages receive no suggestion.
  /// Input is a bounded grayscale thumbnail (0 = black, 255 = white).
  static OcrDocumentCrop? suggest({
    required List<int> luminance,
    required int width,
    required int height,
  }) {
    if (width < 32 ||
        height < 32 ||
        width * height > 65536 ||
        luminance.length != width * height ||
        luminance.any((v) => v < 0 || v > 255))
      return null;

    final dark = luminance.where((v) => v < 72).length;
    final light = luminance.where((v) => v >= 208).length;
    if (dark < luminance.length * .18 ||
        light < luminance.length * .12 ||
        light > luminance.length * .8)
      return null;

    double brightInRow(int y, int left, int right) {
      var count = 0;
      for (var x = left; x < right; x++) {
        if (luminance[y * width + x] >= 208) count++;
      }
      return count / (right - left);
    }

    List<(int, int)> spans(List<bool> active, {int gap = 0}) {
      final result = <(int, int)>[];
      int? start;
      var last = -1;
      for (var i = 0; i < active.length; i++) {
        if (active[i]) {
          start ??= i;
          last = i;
        } else if (start != null && i - last > gap) {
          result.add((start, last + 1));
          start = null;
        }
      }
      if (start != null) result.add((start, last + 1));
      return result;
    }

    double darkFraction(int left, int top, int right, int bottom) {
      if (right <= left || bottom <= top) return 0;
      var count = 0;
      for (var y = top; y < bottom; y++) {
        for (var x = left; x < right; x++) {
          if (luminance[y * width + x] < 72) count++;
        }
      }
      return count / ((right - left) * (bottom - top));
    }

    final bands = spans(
      List.generate(height, (y) => brightInRow(y, 0, width) >= .35),
      gap: 2,
    );
    final candidates =
        <({int left, int top, int right, int bottom, int area})>[];
    for (final band in bands) {
      if (band.$2 - band.$1 < height * .15) continue;
      final columns = List.generate(width, (x) {
        var count = 0;
        for (var y = band.$1; y < band.$2; y++) {
          if (luminance[y * width + x] >= 208) count++;
        }
        return count / (band.$2 - band.$1) >= .6;
      });
      for (final horizontal in spans(columns, gap: 2)) {
        final left = horizontal.$1, right = horizontal.$2;
        if (right - left < width * .55) continue;
        final rows = spans(
          List.generate(
            band.$2 - band.$1,
            (y) => brightInRow(y + band.$1, left, right) >= .6,
          ),
          gap: 2,
        );
        if (rows.length != 1) continue;
        final top = rows.single.$1 + band.$1;
        final bottom = rows.single.$2 + band.$1;
        if (bottom - top < height * .15) continue;
        final area = (right - left) * (bottom - top);
        if (area < width * height * .12 || area > width * height * .8) continue;
        var paperLight = 0;
        for (var y = top; y < bottom; y++) {
          for (var x = left; x < right; x++) {
            if (luminance[y * width + x] >= 208) paperLight++;
          }
        }
        if (paperLight < area * .7) continue;

        // Require visibly dark strips on two opposing edges. A bright area
        // inside an ordinary page must not be mistaken for the whole paper.
        final marginY = math.max(4, height ~/ 30);
        final marginX = math.max(4, width ~/ 30);
        final verticalMargin =
            top >= marginY &&
            bottom <= height - marginY &&
            darkFraction(left, top - marginY, right, top) >= .85 &&
            darkFraction(left, bottom, right, bottom + marginY) >= .85;
        final horizontalMargin =
            left >= marginX &&
            right <= width - marginX &&
            darkFraction(left - marginX, top, left, bottom) >= .85 &&
            darkFraction(right, top, right + marginX, bottom) >= .85;
        if (!verticalMargin && !horizontalMargin) continue;
        candidates.add((
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          area: area,
        ));
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.area.compareTo(a.area));
    if (candidates.length > 1 &&
        candidates[1].area >= candidates.first.area * .7) {
      return null;
    }
    final best = candidates.first;
    // A small outside margin protects the paper edge from sampling error.
    return OcrDocumentCrop(
      math.max(0, best.left - 2) / width,
      math.max(0, best.top - 2) / height,
      math.min(width, best.right + 2) / width,
      math.min(height, best.bottom + 2) / height,
    );
  }
}
