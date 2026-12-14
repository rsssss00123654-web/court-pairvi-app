import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/screens/local_ocr_setup.dart';
import 'package:court_pairvi_register/services/local_ocr.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(LocalOcrService.channel, null));

  testWidgets('bundled setup tests real sample instead of requesting a download', (tester) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
      calls.add(call.method);
      expect(call.arguments, isNull);
      if (call.method == 'status') return true;
      if (call.method == 'selfTest') {
        return {'text':'अपराध संख्या 125/2026\nCJM-18',
          'width':1100,'height':270,'boxes':[]};
      }
      throw StateError('Unexpected request');
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:
      SingleChildScrollView(child: LocalOcrSetup()))));
    await tester.pumpAndSettle();
    expect(find.textContaining('मॉडल ऐप में शामिल है।'), findsOneWidget);
    expect(find.byKey(const ValueKey('local-ocr-download')), findsNothing);
    expect(calls, ['status']);
    final run = find.byKey(const ValueKey('local-ocr-self-test'));
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(find.text('स्थानीय नमूना परीक्षण सफल।'), findsOneWidget);
    expect(find.byKey(const ValueKey('local-ocr-test-output')), findsOneWidget);
    expect(calls, ['status', 'selfTest']);
  });
}
