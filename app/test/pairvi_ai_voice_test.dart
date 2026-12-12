import 'dart:async';

import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('court_pairvi/voice');
  const voiceButton = ValueKey('pairvi-ai-voice');

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: PairviAiScreen(initialInstruction: 'मौजूदा निर्देश'),
      ),
    );
    await tester.ensureVisible(find.byKey(voiceButton));
    await tester.pump();
  }

  String instruction(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const ValueKey('pairvi-ai-input')))
      .controller!
      .text;

  testWidgets('Stop cancels native dictation and rejects a late transcript', (
    tester,
  ) async {
    final response = Completer<String?>();
    final calls = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return call.method == 'listen' ? response.future : Future.value(null);
    });
    await open(tester);
    await tester.tap(find.byKey(voiceButton));
    await tester.pump();
    expect(find.byTooltip('सुनना बंद करें'), findsOneWidget);

    await tester.tap(find.byKey(voiceButton));
    await tester.pumpAndSettle();
    expect(calls, ['listen', 'cancel']);
    expect(find.byTooltip('बोलकर लिखें'), findsOneWidget);

    response.complete('पुराना देर से आया परिणाम');
    await tester.pumpAndSettle();
    expect(instruction(tester), 'मौजूदा निर्देश');
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('pairvi-ai-input')))
          .enabled,
      isTrue,
    );
  });

  testWidgets('Successful dictation appends editable text without running it', (
    tester,
  ) async {
    final response = Completer<String?>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      return call.method == 'listen' ? response.future : Future.value(null);
    });
    await open(tester);
    await tester.tap(find.byKey(voiceButton));
    await tester.pump();
    response.complete('रजिस्टर खोलें');
    await tester.pumpAndSettle();
    expect(instruction(tester), 'मौजूदा निर्देश\nरजिस्टर खोलें');
    expect(find.byType(PairviAiScreen), findsOneWidget);
    expect(find.text('प्रस्तावित कार्य की पुष्टि करें।'), findsNothing);
  });

  testWidgets('Permission refusal leaves instructions editable', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'listen') {
        throw PlatformException(code: 'PERMISSION_DENIED');
      }
      return null;
    });
    await open(tester);
    await tester.tap(find.byKey(voiceButton));
    await tester.pumpAndSettle();
    expect(instruction(tester), 'मौजूदा निर्देश');
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('pairvi-ai-input')))
          .enabled,
      isTrue,
    );
    expect(find.textContaining('माइक्रोफोन अनुमति नहीं मिली'), findsOneWidget);
  });

  testWidgets('Leaving the screen cancels and ignores a later native result', (
    tester,
  ) async {
    final response = Completer<String?>();
    var cancellations = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      if (call.method == 'listen') return response.future;
      if (call.method == 'cancel') cancellations++;
      return Future.value(null);
    });
    await open(tester);
    await tester.tap(find.byKey(voiceButton));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
    expect(cancellations, 1);
    response.complete('बाद का परिणाम');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
