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

  test('model preparation and status are separate from recognition', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(LocalOcrService.channel, (call) async {
      calls.add(call);
      if (call.method == 'status' || call.method == 'download') return false;
      throw PlatformException(code: 'MODEL_NOT_READY');
    });
    expect(await LocalOcrService.status(), isFalse);
    expect(await LocalOcrService.requestDownload(), isFalse);
    expect(calls.map((c) => c.method), ['status', 'download']);
    expect(calls.every((c) => c.arguments == null), isTrue);
    await expectLater(LocalOcrService.recognize(Uint8List.fromList([1])),
      throwsA(isA<LocalOcrException>()));
    expect(calls.last.method, 'recognize');
    expect(calls.where((c) => c.method == 'download').length, 1);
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
