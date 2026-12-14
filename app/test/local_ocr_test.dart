import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/services/local_ocr.dart';
import '../lib/utils/printed_ocr_parser.dart';
import '../lib/utils/dak_ocr_parser.dart';
import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(LocalOcrService.channel, null));

  test('bundled status and actual self-test never request a download', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
      calls.add(call);
      if (call.method == 'status') return true;
      if (call.method == 'selfTest') {
        return {'text':'अपराध संख्या १२५/२०२६\nCJM-18',
          'width':1100,'height':270,'boxes':[]};
      }
      throw PlatformException(code: 'RECOGNITION_FAILED');
    });
    expect(await LocalOcrService.status(), isTrue);
    expect((await LocalOcrService.selfTest()).passed, isTrue);
    expect(calls.map((c) => c.method), ['status', 'selfTest']);
    expect(calls.every((c) => c.arguments == null), isTrue);
    await expectLater(LocalOcrService.recognize(Uint8List.fromList([1])),
      throwsA(isA<LocalOcrException>()));
    expect(calls.map((c) => c.method), ['status', 'selfTest', 'recognize']);
  });

  test('self-test does not report success for a wrong FIR or missing Hindi', () async {
    for (final sample in ['अपराध संख्या 126/2026\nCJM-18', '125/2026\nCJM-18', '']) {
      messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
        expect(call.method, 'selfTest');
        return {'text':sample,'width':1100,'height':270,'boxes':[]};
      });
      final result = await LocalOcrService.selfTest();
      expect(result.passed, isFalse);
      expect(result.recognized, sample);
    }
  });

  test('unavailable native OCR is not reported as ready', () async {
    messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
      throw PlatformException(code: 'UNAVAILABLE');
    });
    expect(await LocalOcrService.isReady(), isFalse);
    await expectLater(LocalOcrService.selfTest(), throwsA(isA<LocalOcrException>()));
  });

  test('invalid or unbounded platform responses are rejected', () {
    expect(() => LocalOcrService.decode(null), throwsA(isA<LocalOcrException>()));
    expect(() => LocalOcrService.decode({'text':'a','width':0,'height':100,'boxes':[]}),
      throwsA(isA<LocalOcrException>()));
    final result = LocalOcrService.decode({
      'text':'साक्षी सम्मन\nअपराध संख्या: 125/2026',
      'width':100, 'height':200,
      'boxes':[
        {'text':'अमान्य','left':-5,'top':0,'right':50,'bottom':10},
      ],
    });
    expect(result.layout.text, result.rawText);
    expect(result.layout.lines, isEmpty);
  });

  test('local result flows through the same dak parser and retains source identity', () async {
    const text = 'साक्षी सम्मन\nअपराध संख्या: 125/2026\nन्यायालय: CJM-18';
    messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
      expect(call.method, 'recognize');
      return {'text':text,'width':100,'height':200,'boxes':[]};
    });
    final result = await LocalOcrSession(isCancelled: () => false)
        .recognize(Uint8List.fromList([1]));
    final draft = PrintedOcrParser.parsePages([result.rawText]);
    final item = DakIntakeService.fromLocalPhotoScan(draft, 'letter.jpg');
    expect(item.category, DakCategory.witnessSummons);
    expect(item.fields['crime_no'], '125/2026');
    expect(item.sourcePages.single.documentName, 'letter.jpg');
    expect(item.sourcePages.single.page, 1);
    expect(item.requiresSource, isTrue);
    expect(DakOcrParser.parse(result.rawText).fields['crime_no'], '125/2026');
  });

  test('cancellation prevents dispatch and discards late results', () async {
    var calls = 0;
    var cancelled = true;
    messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
      calls++;
      cancelled = true;
      return {'text':'','width':100,'height':100,'boxes':[]};
    });
    final session = LocalOcrSession(isCancelled: () => cancelled);
    await expectLater(session.recognize(Uint8List.fromList([1])), throwsA(isA<OcrScanCancelled>()));
    expect(calls, 0);
    cancelled = false;
    await expectLater(session.recognize(Uint8List.fromList([1])), throwsA(isA<OcrScanCancelled>()));
    expect(calls, 1);
  });
}
