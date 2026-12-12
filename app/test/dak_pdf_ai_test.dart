import 'dart:io';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fallback.dart';
import 'package:court_pairvi_register/services/pairvi_ai_scan_upload.dart';
import 'package:court_pairvi_register/utils/pdf_ocr_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;
  late File file;
  late Uint8List originalBytes;

  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('dak-ai-pdf-test-');
    Pdfrx.cacheDirectoryPath = work.path;
    final source = pw.Document();
    for (var page = 1; page <= 21; page++) {
      final color = page == 2
          ? const PdfColor(1, 0, 0)
          : page == 21
          ? const PdfColor(0, 0, 1)
          : const PdfColor(0, 1, 0);
      source.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(120, 160),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Container(
            color: color,
            child: pw.Align(
              alignment: pw.Alignment.topLeft,
              child: pw.Text('Synthetic original page $page'),
            ),
          ),
        ),
      );
    }
    originalBytes = await source.save();
    file = await File('${work.path}/synthetic.pdf').writeAsBytes(originalBytes);
  });

  tearDownAll(() async => work.delete(recursive: true));

  test('AI subset includes selected pixels only and retains original page labels', () async {
    Future<void> expectColor(
      PdfPage page, {
      required bool red,
      required int maxSide,
      required String source,
    }) async {
      final png = await PdfOcrDocument.renderPage(page, maxSide: maxSide);
      final raster = img.decodePng(png)!;
      for (final point in [
        [raster.width ~/ 2, raster.height ~/ 2],
        [raster.width * 9 ~/ 10, raster.height * 9 ~/ 10],
      ]) {
        final pixel = raster.getPixel(point[0], point[1]);
        expect(red ? pixel.r : pixel.b, greaterThan(240), reason: source);
        expect(pixel.g, lessThan(15), reason: source);
        expect(red ? pixel.b : pixel.r, lessThan(15), reason: source);
      }
    }

    // Verify the actual source fixture through the shared renderer before
    // encoding. Upscaling must fill the output; downscaling must keep the page.
    await pdfrxFlutterInitialize();
    final source = await PdfDocument.openFile(file.path);
    try {
      for (final maxSide in [80, 2400]) {
        await expectColor(
          source.pages[1],
          red: true,
          maxSide: maxSide,
          source: 'original page 2 at maxSide $maxSide',
        );
        await expectColor(
          source.pages[20],
          red: false,
          maxSide: maxSide,
          source: 'original page 21 at maxSide $maxSide',
        );
      }
    } finally {
      await source.dispose();
    }
    final selected = <int>[21, 2];
    final attachment = await PairviAiScanUpload.pdfSubset(
      name: 'Selected document',
      file: file,
      selectedPages: selected,
    );
    selected.clear();
    expect(attachment.mimeType, 'application/pdf');
    expect(attachment.pages, 2);
    expect(attachment.sourcePages, [2, 21]);
    expect(attachment.originalPage(2), 21);
    expect(() => attachment.sourcePages.add(9), throwsUnsupportedError);
    expect(
      attachment.bytes.length,
      lessThanOrEqualTo(PairviAiClient.maxFileBytes),
    );
    PairviAiClient.validateAttachments([attachment]);
    final subset = await PdfDocument.openData(attachment.bytes);
    try {
      expect(subset.pages.length, 2);
      for (var index = 0; index < subset.pages.length; index++) {
        final page = subset.pages[index];
        // Transport copies have visible pixels only, not the source PDF text
        // layer or unselected document objects/metadata.
        expect((await page.loadText())?.fullText.trim() ?? '', isEmpty);
        await expectColor(
          page,
          red: index == 0,
          maxSide: 160,
          source: 'subset page ${index + 1}',
        );
      }
    } finally {
      await subset.dispose();
    }
    expect(await file.readAsBytes(), orderedEquals(originalBytes));
    final original = await PdfDocument.openFile(file.path);
    try {
      expect(original.pages.length, 21);
      expect(
        (await original.pages.first.loadText())!.fullText.replaceAll(
          RegExp(r'\s+'),
          ' ',
        ),
        contains('Synthetic original page 1'),
      );
    } finally {
      await original.dispose();
    }
  });

  test('invalid subsets and total request page/byte limits fail without changing original', () async {
    for (final selected in [
      <int>[],
      [1, 1],
      [0],
      [22],
      List.generate(21, (i) => i + 1),
    ]) {
      await expectLater(
        PairviAiScanUpload.pdfSubset(
          name: 'Selected',
          file: file,
          selectedPages: selected,
        ),
        throwsA(isA<PairviAiException>()),
      );
    }
    final fullBytes = PairviAiAttachment(
      name: 'existing',
      bytes: Uint8List(PairviAiClient.maxFileBytes),
      mimeType: 'application/pdf',
      pages: 1,
    );
    await expectLater(
      PairviAiScanUpload.pdfSubset(
        name: 'Selected',
        file: file,
        selectedPages: [1],
        existing: [fullBytes],
      ),
      throwsA(isA<PairviAiException>()),
    );
    final fullPages = PairviAiAttachment(
      name: 'existing',
      bytes: Uint8List(5),
      mimeType: 'application/pdf',
      pages: 20,
    );
    await expectLater(
      PairviAiScanUpload.pdfSubset(
        name: 'Selected',
        file: file,
        selectedPages: [1],
        existing: [fullPages],
      ),
      throwsA(isA<PairviAiException>()),
    );
    expect(await file.readAsBytes(), orderedEquals(originalBytes));
  });

  test('cancellation during local PDF preparation stops before result and preserves source', () async {
    var checks = 0;
    await expectLater(
      PairviAiScanUpload.pdfSubset(
        name: 'Selected',
        file: file,
        selectedPages: [2, 21],
        isCancelled: () => ++checks > 9,
      ),
      throwsA(
        isA<PairviAiException>().having(
          (e) => e.code,
          'code',
          PairviAiErrorCode.cancelled,
        ),
      ),
    );
    expect(checks, greaterThan(9));
    expect(await file.readAsBytes(), orderedEquals(originalBytes));
  });

  test(
    'bad source mappings are rejected and provider rasterization keeps mapping',
    () async {
      for (final mapping in [
        <int>[1],
        [0, 1],
        [1, 1],
      ]) {
        final bad = PairviAiAttachment(
          name: 'bad',
          bytes: Uint8List(5),
          mimeType: 'application/pdf',
          pages: 2,
          sourcePages: mapping,
        );
        expect(
          () => PairviAiClient.validateAttachments([bad]),
          throwsA(isA<PairviAiException>()),
        );
      }
      final source = PairviAiAttachment(
        name: 'Selected',
        bytes: Uint8List(5),
        mimeType: 'application/pdf',
        pages: 2,
        sourcePages: [2, 21],
      );
      final raster = img.encodePng(img.Image(width: 2, height: 2));
      final prepared = await PairviFallbackClient.prepareAttachments(
        PairviFallbackProvider.groq,
        [source],
        rasterizePdf: (_, __) async => [raster, raster],
      );
      expect(prepared.map((item) => item.originalPage(1)), [2, 21]);
      expect(prepared.map((item) => item.pages), [1, 1]);
    },
  );
}
