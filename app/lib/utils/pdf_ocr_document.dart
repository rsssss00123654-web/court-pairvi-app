import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:pdfrx/pdfrx.dart';

import 'printed_ocr_parser.dart';

class PdfOcrException implements Exception {
  const PdfOcrException(this.message);

  final String message;
}

class PdfOcrDocument {
  static const maxFileBytes = 20 * 1024 * 1024;
  static final _letterOrNumber = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _unmappedGlyph = RegExp(
    r'[\uFFFD\uE000-\uF8FF\u{F0000}-\u{FFFFD}\u{100000}-\u{10FFFD}]',
    unicode: true,
  );

  static Future<OcrDraft> read(
    File file, {
    required Future<String> Function(PdfPage page) recognizePage,
    OcrPageProgress? onProgress,
    bool forceRaster = false,
    List<int>? selectedPages,
    Future<void> Function(PdfPage page, PdfPageRawText text)? onTextPage,
  }) async {
    final size = await file.length();
    if (size < 5 || size > maxFileBytes) {
      throw const PdfOcrException('PDF का आकार 20 MB तक होना चाहिए।');
    }
    final stream = await file.open();
    try {
      final header = await stream.read(5);
      if (String.fromCharCodes(header) != '%PDF-') {
        throw const PdfOcrException('चुनी गई फ़ाइल PDF नहीं है।');
      }
    } finally {
      await stream.close();
    }

    await pdfrxFlutterInitialize();
    final PdfDocument document;
    try {
      document = await PdfDocument.openFile(file.path);
    } on PdfPasswordException {
      throw const PdfOcrException('पासवर्ड से सुरक्षित PDF नहीं पढ़ी जा सकती।');
    } on PdfException {
      throw const PdfOcrException('PDF नहीं खुली। फ़ाइल खराब हो सकती है।');
    }

    try {
      if (document.isEncrypted) {
        throw const PdfOcrException('एन्क्रिप्टेड PDF नहीं पढ़ी जा सकती।');
      }
      final allPages = document.pages;
      if (allPages.isEmpty) {
        throw const PdfOcrException('PDF में 1 से 20 पृष्ठ होने चाहिए।');
      }
      final selected = selectedPages == null
          ? null
          : List<int>.of(selectedPages);
      if (selected != null &&
          (selected.isEmpty ||
              selected.length > PrintedOcrParser.maxPages ||
              selected.toSet().length != selected.length ||
              selected.any((page) => page < 1 || page > allPages.length))) {
        throw const PdfOcrException(
          'PDF के 1 से 20 अलग और उपलब्ध पृष्ठ चुनें।',
        );
      }
      if (selected == null && allPages.length > PrintedOcrParser.maxPages) {
        throw const PdfOcrException(
          'PDF बड़ी है। OCR के लिए अधिकतम 20 पृष्ठ चुनें।',
        );
      }
      selected?.sort();
      final pages = selected == null
          ? allPages
          : [for (final number in selected) allPages[number - 1]];

      final texts = <String>[];
      var totalChars = 0;
      onProgress?.call(0, pages.length);
      for (final page in pages) {
        final rawText = await page.loadText();
        final embedded = rawText?.fullText ?? '';
        final usable =
            !forceRaster &&
            _letterOrNumber.hasMatch(embedded) &&
            !_unmappedGlyph.hasMatch(embedded);
        if (usable && rawText != null) await onTextPage?.call(page, rawText);
        final text = usable ? embedded : await recognizePage(page);
        totalChars += text.length;
        if (totalChars > PrintedOcrParser.maxTextChars) {
          throw const PdfOcrException('PDF का पाठ OCR की सीमा से अधिक है।');
        }
        texts.add(text);
        onProgress?.call(texts.length, pages.length);
      }
      // Embedded-text fallback and raster OCR must carry the same physical
      // file identity; filenames and neighbouring pages alone don't prove it.
      final source = (await sha256.bind(file.openRead()).first).toString();
      final draft = PrintedOcrParser.parsePages(texts)
          .withSourceDocuments(List.filled(pages.length, source));
      return selected == null ? draft : draft.withSourcePageNumbers(selected);
    } finally {
      await document.dispose();
    }
  }

  static Future<Uint8List> renderPage(
    PdfPage page, {
    int maxSide = 2400,
  }) async {
    final longestSide = math.max(page.width, page.height);
    if (!longestSide.isFinite || page.width <= 0 || page.height <= 0) {
      throw PdfOcrException(
        'PDF का पृष्ठ ${page.pageNumber} पढ़ा नहीं जा सका।',
      );
    }

    // Aim for 180 DPI unless that would exceed the existing photo size range.
    final scale = math.min(180 / 72, maxSide / longestSide);
    final width = math.max(1, (page.width * scale).round());
    final height = math.max(1, (page.height * scale).round());
    final raster = await page.render(
      width: width,
      height: height,
      // pdfrx separates the output viewport from the full scaled page. Without
      // these, larger outputs gain blank padding and smaller outputs crop it.
      fullWidth: width.toDouble(),
      fullHeight: height.toDouble(),
      backgroundColor: 0xffffffff,
    );
    if (raster == null) {
      throw PdfOcrException(
        'PDF का पृष्ठ ${page.pageNumber} पढ़ा नहीं जा सका।',
      );
    }
    try {
      final image = await raster.createImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) {
          throw PdfOcrException(
            'PDF का पृष्ठ ${page.pageNumber} पढ़ा नहीं जा सका।',
          );
        }
        return bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      } finally {
        image.dispose();
      }
    } finally {
      raster.dispose();
    }
  }
}
