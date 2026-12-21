import 'dart:convert';
import 'dart:io';

import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/pdf_ocr_document.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;

  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('pdf-ocr-test-');
    Pdfrx.cacheDirectoryPath = work.path;
  });

  tearDownAll(() async => work.delete(recursive: true));

  Future<File> writePdf(List<pw.Widget> pages) async {
    final document = pw.Document();
    for (final content in pages) {
      document.addPage(pw.Page(build: (_) => content));
    }
    return File('${work.path}/sample.pdf').writeAsBytes(await document.save());
  }

  pw.Widget scan() => pw.Image(
    pw.MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGNgYGD4//8/0////xkYGAAp8gX9PrPXDAAAAABJRU5ErkJggg==',
      ),
    ),
    width: 40,
    height: 40,
  );

  Future<String> unexpectedScan(PdfPage page) async =>
      throw StateError('Unexpected OCR call for page ${page.pageNumber}');

  test('reads printed text and keeps source line without raster OCR', () async {
    final file = await writePdf([pw.Text('FIR No: 142/2026')]);
    final draft = await PdfOcrDocument.read(
      file,
      recognizePage: unexpectedScan,
    );
    final crime = draft.candidates.singleWhere((c) => c.key == 'crime_no');
    expect(crime.value, '142/2026');
    expect(crime.page, 1);
    expect(crime.rawLine, 'FIR No: 142/2026');
  });

  test('embedded PDF continuation is flagged only for consecutive pages of the same file', () async {
    final file = await writePdf([
      pw.Text('Cover sheet'),
      pw.Text('Witness Summons\nCourt name: CJM 18'),
      pw.Text('Continued\nHearing date: 25 December 2026'),
      pw.Text('Continued\nHearing date: 26 December 2026'),
    ]);
    final adjacent = await PdfOcrDocument.read(
      file,
      selectedPages: [2, 3],
      recognizePage: unexpectedScan,
    );
    final gap = await PdfOcrDocument.read(
      file,
      selectedPages: [2, 4],
      recognizePage: unexpectedScan,
    );
    final originalPages = [29, 30, 31, 32];
    final adjacentProposals = DakIntakeService.fromLocalPdf(
      adjacent, name: 'sample.pdf', originalPages: originalPages,
    );
    final gapProposals = DakIntakeService.fromLocalPdf(
      gap, name: 'sample.pdf', originalPages: originalPages,
    );
    expect(adjacent.sourceDocuments, hasLength(2));
    expect(adjacent.sourceDocuments.toSet().single, isNotEmpty);
    expect(gap.sourceDocuments, adjacent.sourceDocuments);
    expect(adjacentProposals.map((p) => p.sourcePages.single.page), [30, 31]);
    expect(adjacentProposals.first.fields['next_date'], isNull);
    expect(adjacentProposals.last.fields['next_date'], '2026-12-25');
    expect(adjacentProposals.last.warnings, contains(contains('संभावित निरंतरता')));
    expect(gapProposals.last.warnings, isNot(contains(contains('संभावित निरंतरता'))));

    final otherFileWithSameName = await writePdf([pw.Text('Different letter')]);
    final unrelated = await PdfOcrDocument.read(
      otherFileWithSameName, recognizePage: unexpectedScan,
    );
    expect(unrelated.sourceDocuments.single, isNot(adjacent.sourceDocuments.first));
  });

  test('image-only PDF goes through raster OCR', () async {
    final file = await writePdf([scan()]);
    final draft = await PdfOcrDocument.read(
      file,
      recognizePage: (page) async {
        expect(page.pageNumber, 1);
        final raster = await PdfOcrDocument.renderPage(page);
        expect(raster.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
        return 'FIR No: 142/2026';
      },
    );
    expect(
      draft.candidates.singleWhere((c) => c.key == 'crime_no').value,
      '142/2026',
    );
  });

  test(
    'mixed PDF renders only scanned pages and keeps page evidence',
    () async {
      final file = await writePdf([
        pw.Text('FIR No: 142/2026'),
        scan(),
        pw.Text('FIR No: 144/2026'),
      ]);
      final scanned = <int>[];
      final draft = await PdfOcrDocument.read(
        file,
        recognizePage: (page) async {
          scanned.add(page.pageNumber);
          return 'FIR No: 143/2026';
        },
      );
      expect(scanned, [2]);
      expect(draft.pageCount, 3);
      final crimes = draft.candidates.where((c) => c.key == 'crime_no');
      expect(crimes.map((c) => (c.page, c.value, c.rawLine)), [
        (1, '142/2026', 'FIR No: 142/2026'),
        (2, '143/2026', 'FIR No: 143/2026'),
        (3, '144/2026', 'FIR No: 144/2026'),
      ]);
      expect(draft.hasConflict('crime_no'), isTrue);
    },
  );

  test(
    'cancel during a multi-page PDF stops before processing the next page',
    () async {
      final file = await writePdf([scan(), scan()]);
      final completedPages = <int>[];
      await expectLater(
        PdfOcrDocument.read(
          file,
          onProgress: (completed, total) {
            expect(total, 2);
            if (completed == 1) throw const OcrScanCancelled();
          },
          recognizePage: (page) async {
            completedPages.add(page.pageNumber);
            return 'FIR No: 142/2026';
          },
        ),
        throwsA(isA<OcrScanCancelled>()),
      );
      expect(completedPages, [1]);
    },
  );

  test('malformed PDF reports a document error without calling OCR', () async {
    final file = await File('${work.path}/bad.pdf').writeAsString('%PDF-bad');
    await expectLater(
      PdfOcrDocument.read(file, recognizePage: unexpectedScan),
      throwsA(
        isA<PdfOcrException>().having(
          (e) => e.message,
          'message',
          contains('खराब'),
        ),
      ),
    );
  });

  test('password-protected PDF reports a password error without OCR', () async {
    final file = await File('${work.path}/locked.pdf')
        .writeAsBytes(base64Decode(_passwordProtectedPdf));
    await expectLater(
      PdfOcrDocument.read(file, recognizePage: unexpectedScan),
      throwsA(
        isA<PdfOcrException>().having(
          (e) => e.message,
          'message',
          contains('पासवर्ड'),
        ),
      ),
    );
  });

  test('rejects PDF above the page limit before OCR', () async {
    final file = await writePdf(List.generate(21, (_) => pw.Text('Page')));
    await expectLater(
      PdfOcrDocument.read(file, recognizePage: unexpectedScan),
      throwsA(
        isA<PdfOcrException>().having(
          (e) => e.message,
          'message',
          contains('20 पृष्ठ'),
        ),
      ),
    );
  });
}

// Blank synthetic file encrypted with a non-empty user password.
const _passwordProtectedPdf =
    'JVBERi0xLjMKJeLjz9MKMSAwIG9iago8PAovUHJvZHVjZXIgPDE2ZDMxOTdjNWE+Cj4+'
    'CmVuZG9iagoyIDAgb2JqCjw8Ci9UeXBlIC9QYWdlcwovQ291bnQgMQovS2lkcyBbIDQg'
    'MCBSIF0KPj4KZW5kb2JqCjMgMCBvYmoKPDwKL1R5cGUgL0NhdGFsb2cKL1BhZ2VzIDIg'
    'MCBSCj4+CmVuZG9iago0IDAgb2JqCjw8Ci9UeXBlIC9QYWdlCi9SZXNvdXJjZXMgPDwK'
    'Pj4KL01lZGlhQm94IFsgMC4wIDAuMCAzMDAgMzAwIF0KL1BhcmVudCAyIDAgUgo+Pgpl'
    'bmRvYmoKNSAwIG9iago8PAovViAyCi9SIDMKL0xlbmd0aCAxMjgKL1AgNDI5NDk2NzI5'
    'MgovRmlsdGVyIC9TdGFuZGFyZAovTyA8YzMzZDVjMWU2ZWE1M2U5NzNlNjgyZGVjODc0'
    'Y2U4OWRhYWFlZGJlMDkyYzIwNmEyNWFlMzBlOTVlODYwMjg4ZD4KL1UgPDRlMWNkMDcy'
    'MDE5MWEzODU0OTIyM2VhNTU5ZmQ2MzRkMjhiZjRlNWU0ZTc1OGE0MTY0MDA0ZTU2ZmZm'
    'YTAxMDg+Cj4+CmVuZG9iagp4cmVmCjAgNgowMDAwMDAwMDAwIDY1NTM1IGYgCjAwMDAw'
    'MDAwMTUgMDAwMDAgbiAKMDAwMDAwMDA1OSAwMDAwMCBuIAowMDAwMDAwMTE4IDAwMDAw'
    'IG4gCjAwMDAwMDAxNjcgMDAwMDAgbiAKMDAwMDAwMDI2MSAwMDAwMCBuIAp0cmFpbGVy'
    'Cjw8Ci9TaXplIDYKL1Jvb3QgMyAwIFIKL0luZm8gMSAwIFIKL0lEIFsgPDY0MzAzOTYz'
    'NjI2MzMzMzQzNDY1NjYzMzY1NjU2MjMwNjE2MzM4NjEzMDMyMzA2MjM4MzgzMzY0MzEz'
    'ODM2NjY+IDw2NDMwMzk2MzYyNjMzMzM0MzQ2NTY2MzM2NTY1NjIzMDYxNjMzODYxMzAz'
    'MjMwNjIzODM4MzM2NDMxMzgzNjY2PiBdCi9FbmNyeXB0IDUgMCBSCj4+CnN0YXJ0eHJl'
    'Zgo0NzYKJSVFT0YK';
