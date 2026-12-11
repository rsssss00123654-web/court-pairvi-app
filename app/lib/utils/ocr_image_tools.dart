import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

class OcrImageTools {
  static Future<ui.Image> decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<bool> hasLowContrast(ui.Image image) async {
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
        final bytes = (await sample.toByteData())!.buffer.asUint8List();
        final levels = List<int>.filled(256, 0);
        for (var index = 0; index < bytes.length; index += 4) {
          final level =
              (bytes[index] * 77 +
                  bytes[index + 1] * 150 +
                  bytes[index + 2] * 29) >>
              8;
          levels[level]++;
        }
        int percentile(int rank) {
          var count = 0;
          for (var level = 0; level < levels.length; level++) {
            count += levels[level];
            if (count >= rank) return level;
          }
          return 255;
        }

        return percentile(side * side * 99 ~/ 100) -
                percentile(side * side ~/ 100) <
            28;
      } finally {
        sample.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  static Future<Uint8List> crop(
    ui.Image image,
    ui.Rect area, {
    int turns = 0,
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
    final odd = turns.isOdd;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.translate((odd ? height : width) / 2, (odd ? width : height) / 2);
    canvas.rotate(turns * math.pi / 2);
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
      final output = await picture.toImage(
        odd ? height : width,
        odd ? width : height,
      );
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
