import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../utils/ocr_image_tools.dart';

Future<Uint8List?> reviewOcrPhoto(BuildContext context, Uint8List bytes) async {
  final image = await OcrImageTools.decode(bytes);
  try {
    final lowContrast = await OcrImageTools.hasLowContrast(image);
    if (!context.mounted) return null;
    var horizontal = const RangeValues(0, 1);
    var vertical = const RangeValues(0, 1);
    var turns = 0;
    final selected = await showDialog<(ui.Rect, int)>(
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
                    AspectRatio(
                      aspectRatio: image.width / image.height,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RawImage(image: image, fit: BoxFit.fill),
                          Align(
                            alignment: Alignment.topLeft,
                            child: LayoutBuilder(
                              builder: (_, box) => Stack(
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
                        ],
                      ),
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
                    TextButton.icon(
                      icon: const Icon(Icons.rotate_right),
                      label: Text('घुमाव: ${turns * 90}°'),
                      onPressed: () => update(() => turns = (turns + 1) % 4),
                    ),
                    if (turns != 0)
                      SizedBox(
                        height: 100,
                        child: RotatedBox(
                          quarterTurns: turns,
                          child: RawImage(image: image, fit: BoxFit.contain),
                        ),
                      ),
                    if (lowContrast)
                      const Text(
                        'फोटो में पाठ और पृष्ठ का रंग बहुत पास है। बेहतर रोशनी में फिर से फोटो लें।',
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
                      )),
                child: const Text('स्कैन करें'),
              ),
            ],
          );
        },
      ),
    );
    if (selected == null) return null;
    return await OcrImageTools.crop(image, selected.$1, turns: selected.$2);
  } finally {
    image.dispose();
  }
}
