import 'dart:io';
import 'package:court_pairvi_register/services/gd_export.dart';
import 'package:court_pairvi_register/utils/pdf_ocr_document.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;
  final clipboard = <String>[];

  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('gd-pdf-test-');
    Pdfrx.cacheDirectoryPath = work.path;
    await pdfrxFlutterInitialize();
  });
  tearDownAll(() async => work.delete(recursive: true));
  setUp(() {
    clipboard.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  String compact(String value) => value.replaceAll(RegExp(r'\s+'), '');
  Future<String> read(
    Uint8List bytes, {
    bool requireMultiplePages = false,
  }) async {
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final document = await PdfDocument.openData(bytes);
    try {
      expect(document.pages.length, requireMultiplePages ? greaterThan(1) : 1);
      final result = StringBuffer();
      for (final page in document.pages) {
        expect(page.width, closeTo(PdfPageFormat.a4.width, .1));
        expect(page.height, closeTo(PdfPageFormat.a4.height, .1));
        result.write((await page.loadText())!.fullText);
      }
      final png = await PdfOcrDocument.renderPage(
        document.pages.first,
        maxSide: 200,
      );
      final raster = img.decodePng(png)!;
      final corner = raster.getPixel(raster.width - 2, raster.height - 2);
      expect([corner.r, corner.g, corner.b], [255, 255, 255]);
      return result.toString();
    } finally {
      await document.dispose();
    }
  }

  test(
    'clipboard uses exact frozen information without a header or save',
    () async {
      const body = '  मूल सूचना  एक।\r\n\nदूसरी सूचना।  ';
      await GdExport.copyText(body);
      expect(clipboard, [body]);
    },
  );

  test('plain A4 PDF contains only supplied Hindi prose unless heading is explicit', () async {
    const body =
        'नमूना सूचना: क्षत्रिय नियुक्ति प्राधिकारी।\n\nदूसरी सूचना: तारीख पेशी 20-12-2026।';
    expect(compact(await read(await GdExport.pdf(body))), compact(body));
    const heading = 'स्वीकृत नमूना शीर्षक';
    expect(
      compact(await read(await GdExport.pdf(body, heading: heading))),
      compact('$heading$body'),
    );
  });

  test(
    'long Hindi prose and oversized words span pages without losing text',
    () async {
      final body = List.generate(
        45,
        (i) =>
            'अनुच्छेद ${i + 1}: नमूना न्यायालय से संबंधित '
            'सूचना क्षत्रिय नियुक्ति प्राधिकारी, वादी नमूना अ बनाम नमूना ब, पता ग्राम उदाहरण।',
      ).join('\n\n');
      final text = '$body\n\n${'क्षत्रिय' * 150}\nअंतिम सूचना पूर्ण।';
      final extracted = await read(
        await GdExport.pdf(text),
        requireMultiplePages: true,
      );
      expect(compact(extracted), compact(text));
    },
  );

  test(
    'export limits reject oversized or empty bodies before platform actions',
    () async {
      for (final body in ['', ' \n\t ', 'अ' * (GdExport.maxBodyChars + 1)]) {
        await expectLater(GdExport.copyText(body), throwsFormatException);
        await expectLater(GdExport.pdf(body), throwsFormatException);
      }
      await expectLater(
        GdExport.pdf('सूचना', heading: 'अ' * 301),
        throwsFormatException,
      );
      await expectLater(
        GdExport.pdf('सूचना${'\n' * GdExport.maxPdfLines}'),
        throwsFormatException,
      );
      for (final name in ['../gd.pdf', 'folder\\gd.pdf', 'gd.txt', '']) {
        await expectLater(
          GdExport.sharePdf('सूचना', fileName: name),
          throwsFormatException,
        );
      }
      expect(clipboard, isEmpty);
    },
  );
}
