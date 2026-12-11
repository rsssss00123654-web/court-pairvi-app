import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/screens/ocr_photo_review.dart';
import 'package:court_pairvi_register/utils/ocr_image_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _DialogObserver extends NavigatorObserver {
  final opened = Completer<void>();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is DialogRoute && !opened.isCompleted) opened.complete();
    super.didPush(route, previousRoute);
  }
}

void main() {
  testWidgets(
    'paper suggestion is optional and reset restores original photo on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final observer = _DialogObserver();
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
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
      late Future<Uint8List?> result;
      await tester.runAsync(() async {
        result = reviewOcrPhoto(context, photo);
        // Image decoding can fail before a dialog route is pushed. Surface
        // that error instead of waiting forever for an observer notification.
        await Future.any<void>([
          observer.opened.future,
          result.then<void>(
            (_) => throw StateError('Review ended before opening'),
          ),
        ]).timeout(const Duration(seconds: 20));
      });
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
      await tester.runAsync(() async {
        final bytes = await result.timeout(const Duration(seconds: 20));
        expect(bytes, isNotNull);
        final output = await OcrImageTools.decode(bytes!).timeout(const Duration(seconds: 20));
        try {
          expect(output.width, 100);
          expect(output.height, 160);
        } finally {
          output.dispose();
        }
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
