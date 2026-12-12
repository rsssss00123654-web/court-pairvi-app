import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../utils/ocr_document_crop.dart';
import '../utils/ocr_image_tools.dart';

Future<OcrDocumentCrop?> _suggestDocumentCrop(ui.Image image) async {
  const side = 160;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    const ui.Rect.fromLTWH(0, 0, 160, 160),
    ui.Paint()..filterQuality = ui.FilterQuality.low,
  );
  final picture = recorder.endRecording();
  try {
    final sample = await picture.toImage(side, side);
    try {
      final data = await sample.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final pixels = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      return OcrDocumentCrop.suggest(
        width: side,
        height: side,
        luminance: List.generate(
          side * side,
          (i) =>
              (pixels[i * 4] * 77 +
                  pixels[i * 4 + 1] * 150 +
                  pixels[i * 4 + 2] * 29) >>
              8,
        ),
      );
    } finally {
      sample.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<Uint8List?> reviewOcrPhoto(BuildContext context, Uint8List bytes) async {
  final image = await OcrImageTools.decode(bytes);
  try {
    final quality = await OcrImageTools.assess(image);
    final suggestion = await _suggestDocumentCrop(image);
    if (!context.mounted) return null;
    var horizontal = const RangeValues(0, 1);
    var vertical = const RangeValues(0, 1);
    var turns = 0;
    var fine = 0.0;
    ui.Offset? dragOrigin;
    final selected = await showDialog<(ui.Rect, int, double)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final crop = ui.Rect.fromLTRB(
            horizontal.start,
            vertical.start,
            horizontal.end,
            vertical.end,
          );
          final width = image.width * crop.width;
          final height = image.height * crop.height;
          return AlertDialog(
            title: const Text('OCR के लिए फोटो जाँचें'),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'फोटो पर उँगली खींचकर पीले घेरे में पूरा कागज़ चुनें। फोन की घड़ी, मेनू और Share जैसे बटन काट दें। नाम, पिता का नाम और पता वाले सभी कॉलम रखें।',
                    ),
                    const SizedBox(height: 8),
                    AspectRatio(
                      aspectRatio: image.width / image.height,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RawImage(image: image, fit: BoxFit.fill),
                          Align(
                            alignment: Alignment.topLeft,
                            child: LayoutBuilder(
                              builder: (_, box) => GestureDetector(
                                key: const ValueKey('ocr-drag-crop'),
                                behavior: HitTestBehavior.opaque,
                                onPanStart: (details) {
                                  dragOrigin = ui.Offset(
                                    (details.localPosition.dx / box.maxWidth).clamp(0.0, 1.0).toDouble(),
                                    (details.localPosition.dy / box.maxHeight).clamp(0.0, 1.0).toDouble(),
                                  );
                                },
                                onPanUpdate: (details) {
                                  final origin = dragOrigin;
                                  if (origin == null) return;
                                  final x = (details.localPosition.dx / box.maxWidth).clamp(0.0, 1.0).toDouble();
                                  final y = (details.localPosition.dy / box.maxHeight).clamp(0.0, 1.0).toDouble();
                                  final left = x < origin.dx ? x : origin.dx;
                                  final right = x > origin.dx ? x : origin.dx;
                                  final top = y < origin.dy ? y : origin.dy;
                                  final bottom = y > origin.dy ? y : origin.dy;
                                  if ((right - left) * image.width < 16 ||
                                      (bottom - top) * image.height < 16) return;
                                  update(() {
                                    horizontal = RangeValues(left, right);
                                    vertical = RangeValues(top, bottom);
                                  });
                                },
                                onPanEnd: (_) => dragOrigin = null,
                                onPanCancel: () => dragOrigin = null,
                                child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned.fromRect(
                                    rect: ui.Rect.fromLTRB(
                                      crop.left * box.maxWidth,
                                      crop.top * box.maxHeight,
                                      crop.right * box.maxWidth,
                                      crop.bottom * box.maxHeight,
                                    ),
                                    child: IgnorePointer(
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: Colors.amber,
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (suggestion != null)
                      TextButton.icon(
                        icon: const Icon(Icons.crop),
                        label: const Text('कागज़ का सुझाया हिस्सा चुनें'),
                        onPressed: () => update(() {
                          horizontal = RangeValues(
                            suggestion.left,
                            suggestion.right,
                          );
                          vertical = RangeValues(
                            suggestion.top,
                            suggestion.bottom,
                          );
                        }),
                      ),
                    const Text('बाएँ–दाएँ काटें'),
                    RangeSlider(
                      values: horizontal,
                      onChanged: (v) => update(() => horizontal = v),
                    ),
                    const Text('ऊपर–नीचे काटें'),
                    RangeSlider(
                      values: vertical,
                      onChanged: (v) => update(() => vertical = v),
                    ),
                    Text('घुमाव: ${turns * 90}°'),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.rotate_left),
                          label: const Text('बाएँ 90°'),
                          onPressed: () =>
                              update(() => turns = (turns + 3) % 4),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.rotate_right),
                          label: const Text('दाएँ 90°'),
                          onPressed: () =>
                              update(() => turns = (turns + 1) % 4),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.restart_alt),
                          label: const Text('पूरा फोटो वापस लें'),
                          onPressed: () => update(() {
                            horizontal = const RangeValues(0, 1);
                            vertical = const RangeValues(0, 1);
                            turns = 0;
                            fine = 0;
                          }),
                        ),
                      ],
                    ),
                    if (quality.skew.abs() >= 2)
                      TextButton(
                        onPressed: () =>
                            update(() => fine = quality.skew.toDouble()),
                        child: Text('टेढ़ापन मिला। सुझाव: ${quality.skew}°'),
                      ),
                    Text('बारीक घुमाव: ${fine.round()}°'),
                    Slider(
                      value: fine,
                      min: -12,
                      max: 12,
                      divisions: 24,
                      onChanged: (value) => update(() => fine = value),
                    ),
                    if (turns != 0 || fine != 0)
                      SizedBox(
                        height: 100,
                        child: RotatedBox(
                          quarterTurns: turns,
                          child: Transform.rotate(
                            angle: fine * math.pi / 180,
                            child: RawImage(image: image, fit: BoxFit.contain),
                          ),
                        ),
                      ),
                    if (quality.lowContrast)
                      const Text(
                        'फोटो में पाठ और पृष्ठ का रंग बहुत पास है। बेहतर रोशनी में फिर से फोटो लें।',
                      ),
                    if (quality.soft)
                      const Text(
                        'पाठ धुंधला हो सकता है। फ़ोकस जाँचें या फोटो दोबारा लें।',
                      ),
                    if (width < 480 || height < 320)
                      const Text(
                        'चुना हिस्सा छोटा है। साफ़ टेक्स्ट के लिए बड़ा हिस्सा चुनें या फोटो दोबारा लें।',
                      ),
                    const Text('धुंधला या कटा पाठ दिखे तो फोटो दोबारा लें।'),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('रद्द'),
              ),
              FilledButton(
                onPressed: width < 16 || height < 16
                    ? null
                    : () => Navigator.pop(ctx, (
                        ui.Rect.fromLTRB(
                          crop.left * image.width,
                          crop.top * image.height,
                          crop.right * image.width,
                          crop.bottom * image.height,
                        ),
                        turns,
                        fine,
                      )),
                child: const Text('स्कैन करें'),
              ),
            ],
          );
        },
      ),
    );
    if (selected == null) return null;
    return await OcrImageTools.crop(
      image,
      selected.$1,
      turns: selected.$2,
      fineDegrees: selected.$3,
      maxSide: 3200,
    );
  } finally {
    image.dispose();
  }
}
