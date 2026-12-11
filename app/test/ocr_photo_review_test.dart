import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/screens/ocr_photo_review.dart';
import 'package:court_pairvi_register/utils/ocr_image_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'paper suggestion is optional and reset restores original photo on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                context = ctx;
                return const SizedBox();
              },
            ),
          ),
        ),
      );

      // Synthetic 100 x 160 screenshot: blank paper between dark margins.
      final photo = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAGQAAACgCAIAAAB1+V6hAAAA7UlEQVR42u3cMQEAAAjDMDTg3yY/FsZNKiECWq24QgALFixYsGAhgAULFixYsBDAggULFixYCGDBggULFiwEsGDBggULFgJYsGDBggULASxYsGDBgoUAFixYsGDBQnDAGsXBggULFixYggULFixYsAQLFixYsGAJFixYsGDBEixYsGDBgiVYsGDBggVLsGDBggULlmDBggULFizBggULFixYggULFixYsATrgmX05J8FCxYsWLAQwIIFCxYsWAhgwYIFCxYsBLBgwYIFCxYCWLBgwYIFCwEsWLBgwYKFABYsWLBgwUIACxYsWLDet9JioHzRDrbKAAAAAElFTkSuQmCC',
      );
      Uint8List? selectedBytes;
      Object? reviewError;
      var completed = false;
      // Native image callbacks run in real time; route transitions/microtasks
      // need pumped test frames. Do not await a fake-zone observer completer
      // while runAsync prevents the test from pumping those frames.
      await tester.runAsync(() async {
        unawaited(
          reviewOcrPhoto(context, photo).then<void>(
            (bytes) {
              selectedBytes = bytes;
              completed = true;
            },
            onError: (Object error, StackTrace stack) {
              reviewError = error;
              completed = true;
            },
          ),
        );
      });
      Future<void> pumpUntil(bool Function() ready) async {
        for (var attempt = 0; attempt < 400 && !ready(); attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(ready(), isTrue, reason: 'Photo review did not make progress');
        expect(reviewError, isNull);
        expect(tester.takeException(), isNull);
      }

      await pumpUntil(
        () => find.byType(RangeSlider).evaluate().isNotEmpty || completed,
      );
      await tester.pumpAndSettle();
      final sliders = find.byType(RangeSlider);
      expect(
        tester.widget<RangeSlider>(sliders.at(0)).values,
        const RangeValues(0, 1),
      );
      expect(
        tester.widget<RangeSlider>(sliders.at(1)).values,
        const RangeValues(0, 1),
      );

      final suggestion = find.text('कागज़ का सुझाया हिस्सा चुनें');
      await tester.ensureVisible(suggestion);
      await tester.tap(suggestion);
      await tester.pump();
      final cropped = tester.widget<RangeSlider>(sliders.at(1)).values;
      expect(cropped.start, greaterThan(0));
      expect(cropped.end, lessThan(1));

      final rotate = find.text('बाएँ 90°');
      await tester.ensureVisible(rotate);
      await tester.tap(rotate);
      await tester.pump();
      expect(find.text('घुमाव: 270°'), findsOneWidget);

      final reset = find.text('पूरा फोटो वापस लें');
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pump();
      expect(
        tester.widget<RangeSlider>(sliders.at(0)).values,
        const RangeValues(0, 1),
      );
      expect(
        tester.widget<RangeSlider>(sliders.at(1)).values,
        const RangeValues(0, 1),
      );
      expect(find.text('घुमाव: 0°'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('स्कैन करें'));
      await pumpUntil(() => completed);
      expect(selectedBytes, isNotNull);
      final output = await tester.runAsync(
        () =>
            OcrImageTools.decode(selectedBytes!)
                .timeout(const Duration(seconds: 20)),
      );
      expect(output, isNotNull);
      try {
        expect(output!.width, 100);
        expect(output.height, 160);
      } finally {
        output?.dispose();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
