import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

class OcrImageTools {
  static Future<ui.Image> decode(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final width = descriptor.width, height = descriptor.height;
        // Cap decoded memory, including highly compressed oversized photos.
        final scale = math.min(1.0, math.min(6000 / math.max(width,height),
          math.sqrt(20000000 / (width * height))));
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1,(width*scale).round()),
          targetHeight: math.max(1,(height*scale).round()));
        try { return (await codec.getNextFrame()).image; }
        finally { codec.dispose(); }
      } finally { descriptor.dispose(); }
    } finally { buffer.dispose(); }
  }

  static Future<({bool lowContrast, bool soft, int skew})> assess(
    ui.Image image,
  ) async {
    const side = 96;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const ui.Rect.fromLTWH(0, 0, 96, 96),
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    final picture = recorder.endRecording();
    try {
      final sample = await picture.toImage(side, side);
      try {
        final data = (await sample.toByteData())!;
        final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final levels = List<int>.filled(256, 0);
        final luminance = <int>[];
        for (var index = 0; index < bytes.length; index += 4) {
          final level =
              (bytes[index] * 77 +
                  bytes[index + 1] * 150 +
                  bytes[index + 2] * 29) >>
              8;
          levels[level]++;
          luminance.add(level);
        }
        int percentile(int rank) {
          var count = 0;
          for (var level = 0; level < levels.length; level++) {
            count += levels[level];
            if (count >= rank) return level;
          }
          return 255;
        }

        final dark = percentile(side * side ~/ 100);
        final light = percentile(side * side * 99 ~/ 100);
        final lowContrast = light - dark < 28;
        var edges = 0;
        var strength = 0;
        final ink = <({int x, int y})>[];
        for (var y = 4; y < side - 4; y++) {
          for (var x = 4; x < side - 4; x++) {
            final i = y * side + x;
            final delta = math.max(
              (luminance[i + 1] - luminance[i]).abs(),
              (luminance[i + side] - luminance[i]).abs(),
            );
            if (delta >= 8) {
              edges++;
              strength += delta;
            }
            if (luminance[i] < (light + dark) ~/ 2) ink.add((x: x, y: y));
          }
        }
        double score(int angle) {
          final shift = math.tan(angle * math.pi / 180);
          final rows = List<int>.filled(side + 24, 0);
          for (final point in ink) {
            rows[point.y + 12 + ((point.x - side / 2) * shift).round()]++;
          }
          return rows.fold<double>(0, (sum, count) => sum + count * count);
        }

        var skew = 0;
        if (!lowContrast && ink.length >= 90 && ink.length < side * side ~/ 3) {
          final baseline = score(0);
          var best = baseline * 1.12;
          for (var angle = -10; angle <= 10; angle++) {
            final value = score(angle);
            if (value > best) {
              best = value;
              skew = angle;
            }
          }
        }
        return (
          lowContrast: lowContrast,
          soft: !lowContrast && (edges < 40 || strength < edges * 19),
          skew: skew,
        );
      } finally {
        sample.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  /// Local illumination normalization. Keep original scan available.
  static Future<Uint8List> enhance(Uint8List bytes) async {
    final image = await decode(bytes);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final pixels = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final w = image.width, h = image.height;
      const tile = 64;
      final nx = (w + tile - 1) ~/ tile, ny = (h + tile - 1) ~/ tile;
      final backgrounds = List<int>.filled(nx * ny, 255);
      for (var ty = 0; ty < ny; ty++) {
        for (var tx = 0; tx < nx; tx++) {
          final hist = List<int>.filled(256, 0);
          var count = 0;
          for (var y = ty * tile; y < math.min(h, (ty + 1) * tile); y += 3) {
            for (var x = tx * tile; x < math.min(w, (tx + 1) * tile); x += 3) {
              final i = (y * w + x) * 4;
              hist[(pixels[i] * 77 + pixels[i + 1] * 150 + pixels[i + 2] * 29) >> 8]++;
              count++;
            }
          }
          var sum = 0;
          for (var v = 0; v < 256; v++) {
            sum += hist[v];
            if (sum >= count * 0.85) {
              backgrounds[ty * nx + tx] = math.max(90, v);
              break;
            }
          }
        }
      }
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final gx = (x / tile - 0.5).clamp(0.0, nx - 1.0);
          final gy = (y / tile - 0.5).clamp(0.0, ny - 1.0);
          final x0 = gx.floor(), y0 = gy.floor();
          final x1 = math.min(nx - 1, x0 + 1), y1 = math.min(ny - 1, y0 + 1);
          final fx = gx - x0, fy = gy - y0;
          final bg = (backgrounds[y0 * nx + x0] * (1 - fx) + backgrounds[y0 * nx + x1] * fx) * (1 - fy)
              + (backgrounds[y1 * nx + x0] * (1 - fx) + backgrounds[y1 * nx + x1] * fx) * fy;
          final i = (y * w + x) * 4;
          for (var c = 0; c < 3; c++) {
            pixels[i + c] = ((pixels[i + c] * 245 / bg - 245) * 1.15 + 245).round().clamp(0, 255).toInt();
          }
        }
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
      try {
        final descriptor = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
        try {
          final codec = await descriptor.instantiateCodec();
          try {
            final output = (await codec.getNextFrame()).image;
            try {
              final png = (await output.toByteData(format: ui.ImageByteFormat.png))!;
              return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
            } finally { output.dispose(); }
          } finally { codec.dispose(); }
        } finally { descriptor.dispose(); }
      } finally { buffer.dispose(); }
    } finally { image.dispose(); }
  }

  static Future<Uint8List> crop(
    ui.Image image,
    ui.Rect area, {
    int turns = 0,
    double fineDegrees = 0,
    int maxSide = 2400,
  }) async {
    final source = area.intersect(
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    );
    if (source.isEmpty) throw ArgumentError('Empty OCR crop');
    final scale = math.min(
      1.0,
      maxSide / math.max(source.width, source.height),
    );
    final width = math.max(1, (source.width * scale).round());
    final height = math.max(1, (source.height * scale).round());
    final angle = (turns * 90 + fineDegrees) * math.pi / 180;
    final sine = math.sin(angle).abs();
    final cosine = math.cos(angle).abs();
    final outputWidth = (width * cosine + height * sine - 1e-8).ceil();
    final outputHeight = (width * sine + height * cosine - 1e-8).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    canvas.translate(outputWidth / 2, outputHeight / 2);
    canvas.rotate(angle);
    canvas.drawImageRect(
      image,
      source,
      ui.Rect.fromLTWH(
        -width / 2,
        -height / 2,
        width.toDouble(),
        height.toDouble(),
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      final output = await picture.toImage(outputWidth, outputHeight);
      try {
        final data = (await output.toByteData(format: ui.ImageByteFormat.png))!;
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        output.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}
