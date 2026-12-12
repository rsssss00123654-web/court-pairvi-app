import 'dart:io';

import 'package:court_pairvi_register/services/cloud_vision_ocr.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/ocr_helper.dart';
import 'package:court_pairvi_register/utils/pdf_ocr_document.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;

  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('dak-pdf-test-');
    Pdfrx.cacheDirectoryPath = work.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => work.path,
        );
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await work.delete(recursive: true);
  });

  Future<File> source() async {
    final document = pw.Document();
    for (var page = 1; page <= 21; page++) {
      document.addPage(pw.Page(build: (_) => pw.Text('Page $page')));
    }
    return File('${work.path}/source.pdf').writeAsBytes(await document.save());
  }

  test(
    'selected pages in 21-page PDF retain original source numbering',
    () async {
      final file = await source();
      final scanned = <int>[];
      final draft = await PdfOcrDocument.read(
        file,
        selectedPages: [21, 2],
        forceRaster: true,
        recognizePage: (page) async {
          scanned.add(page.pageNumber);
          return 'साक्षी सम्मन\nप्राप्तकर्ता: परीक्षण ${page.pageNumber}';
        },
      );
      expect(scanned, [2, 21]);
      expect(draft.pageCount, 2);
      expect(draft.sourcePageNumbers, [2, 21]);
      final records = DakOcrParser.parseDraft(draft);
      expect(records.map((r) => r.page), [2, 21]);
      expect(records.last.fields['recipient_name'], 'परीक्षण 21');
      expect(await file.exists(), isTrue);
    },
  );

  test('bad selections stop before any OCR request', () async {
    final file = await source();
    for (final selected in [
      <int>[],
      [1, 1],
      [0],
      [22],
      List.generate(21, (i) => i + 1),
    ]) {
      await expectLater(
        PdfOcrDocument.read(
          file,
          selectedPages: selected,
          forceRaster: true,
          recognizePage: (_) async => throw StateError('No OCR allowed'),
        ),
        throwsA(isA<PdfOcrException>()),
      );
    }
    await expectLater(
      PdfOcrDocument.read(
        file,
        recognizePage: (_) async => throw StateError('No implicit full upload'),
      ),
      throwsA(isA<PdfOcrException>()),
    );
  });

  test(
    'cancelled source-photo review preserves caller-owned vault preview',
    () async {
      final file = await File('${work.path}/caller-owned.png')
          .writeAsBytes([1, 2, 3, 4, 5]);
      final session = CloudOcrSession(
        apiKey: 'test-only-not-a-network-credential',
        isCancelled: () => true,
      );
      await expectLater(
        OcrHelper.scanFile(file, cloud: session, review: (_) async => null),
        throwsA(isA<OcrScanCancelled>()),
      );
      expect(await file.readAsBytes(), [1, 2, 3, 4, 5]);
      expect(
        work.listSync().whereType<Directory>().where(
          (d) => d.path.contains('court-ocr-review-'),
        ),
        isEmpty,
      );
    },
  );
}
