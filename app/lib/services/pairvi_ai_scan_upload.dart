import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../utils/pdf_ocr_document.dart';
import '../utils/scan_compression.dart';
import 'pairvi_ai.dart';

/// Produce a separate, validated attachment after the operator reviews a scan.
/// The original image/PDF file and the existing consent flow are unchanged.
class PairviAiScanUpload {
  /// A transport-only PDF containing visible pixels from explicitly selected
  /// pages. Original bytes, hidden PDF objects, other pages and document
  /// metadata never enter this copy. Preparation is local; send still needs
  /// the normal provider consent. The caller owns its file/vault preview.
  static Future<PairviAiAttachment> pdfSubset({
    required String name,
    required File file,
    required List<int> selectedPages,
    List<PairviAiAttachment> existing = const [],
    bool Function()? isCancelled,
  }) async {
    void checkCancelled() {
      if (isCancelled?.call() ?? false) {
        throw const PairviAiException(
          'PDF तैयारी रोक दी गई।',
          code: PairviAiErrorCode.cancelled,
        );
      }
    }

    checkCancelled();
    PairviAiClient.validateAttachments(existing);
    final remaining =
        PairviAiClient.maxFileBytes -
        existing.fold<int>(0, (total, item) => total + item.bytes.length);
    final pageBudget =
        PairviAiClient.maxDocumentPages -
        existing.fold<int>(0, (total, item) => total + item.pages);
    final pages = List<int>.of(selectedPages)..sort();
    if (pages.isEmpty ||
        pages.length > pageBudget ||
        pages.toSet().length != pages.length ||
        pages.any((page) => page < 1 || page > 100000) ||
        existing.length >= PairviAiClient.maxAttachments ||
        remaining <= 65536) {
      throw const PairviAiException(
        'AI सीमा में आने वाले अलग PDF पृष्ठ चुनें।',
        code: PairviAiErrorCode.requestRejected,
      );
    }
    final length = await file.length();
    checkCancelled();
    if (length < 5 || length > PdfOcrDocument.maxFileBytes) {
      throw const PairviAiException(
        'स्रोत PDF का आकार 20 MB तक होना चाहिए।',
        code: PairviAiErrorCode.requestRejected,
      );
    }
    final handle = await file.open();
    try {
      if (String.fromCharCodes(await handle.read(5)) != '%PDF-') {
        throw const PairviAiException(
          'मान्य PDF चुनें।',
          code: PairviAiErrorCode.requestRejected,
        );
      }
    } finally {
      await handle.close();
    }
    PdfDocument? original, subset;
    final renderedPages = <PdfDocument>[];
    try {
      checkCancelled();
      await pdfrxFlutterInitialize();
      checkCancelled();
      original = await PdfDocument.openFile(file.path);
      checkCancelled();
      if (original.isEncrypted ||
          pages.any((page) => page > original!.pages.length)) {
        throw const PairviAiException(
          'बिना पासवर्ड वाले उपलब्ध PDF पृष्ठ चुनें।',
          code: PairviAiErrorCode.requestRejected,
        );
      }
      final perPageBytes = (remaining - 65536) ~/ pages.length;
      for (final number in pages) {
        checkCancelled();
        final page = original.pages[number - 1];
        final png = await PdfOcrDocument.renderPage(page);
        checkCancelled();
        final copy = await ScanCompression.optimize(
          png,
          maxBytes: perPageBytes,
        );
        checkCancelled();
        // Encode one raster page at a time, then let the existing PDF engine
        // assemble compressed pages. Do not retain all decoded raster images.
        final bytes = await _rasterPage(copy.bytes, page.width, page.height);
        checkCancelled();
        renderedPages.add(await PdfDocument.openData(bytes));
      }
      checkCancelled();
      subset = await PdfDocument.createNew(
        sourceName: 'dak-ai-${DateTime.now().microsecondsSinceEpoch}',
      );
      subset.pages = [
        for (final document in renderedPages) document.pages.single,
      ];
      final bytes = await subset.encodePdf();
      checkCancelled();
      final attachment = PairviAiAttachment(
        name: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        pages: pages.length,
        sourcePages: pages,
      );
      PairviAiClient.validateAttachments([...existing, attachment]);
      return attachment;
    } on PairviAiException {
      rethrow;
    } on ScanCompressionException catch (error) {
      throw PairviAiException(
        error.message,
        code: PairviAiErrorCode.requestRejected,
      );
    } catch (_) {
      checkCancelled();
      throw const PairviAiException(
        'चुने PDF पृष्ठ तैयार नहीं हुए। कम पृष्ठ चुनकर फिर प्रयास करें।',
        code: PairviAiErrorCode.requestRejected,
      );
    } finally {
      for (final document in [subset, ...renderedPages, original]) {
        try {
          await document?.dispose();
        } catch (_) {
          // Continue releasing every handle. The caller still owns and cleans
          // its vault preview; a cleanup error must not skip remaining pages.
        }
      }
    }
  }

  static Future<Uint8List> _rasterPage(
    Uint8List image,
    double width,
    double height,
  ) {
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(width, height),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(
          pw.MemoryImage(image),
          width: width,
          height: height,
          fit: pw.BoxFit.contain,
        ),
      ),
    );
    return document.save();
  }

  static Future<PairviAiAttachment> photo({
    required String name,
    required Uint8List selectedPng,
    List<PairviAiAttachment> existing = const [],
  }) async {
    PairviAiClient.validateAttachments(existing);
    final remaining =
        PairviAiClient.maxFileBytes -
        existing.fold<int>(0, (total, file) => total + file.bytes.length);
    if (remaining <= 0 || existing.length >= PairviAiClient.maxAttachments) {
      throw const PairviAiException(
        'AI दस्तावेज़ की सीमा पूरी हुई।',
        code: PairviAiErrorCode.requestRejected,
      );
    }
    try {
      final copy = await ScanCompression.optimize(
        selectedPng,
        maxBytes: remaining,
      );
      final attachment = PairviAiAttachment(
        name: name,
        bytes: copy.bytes,
        mimeType: copy.mimeType,
        pages: 1,
      );
      PairviAiClient.validateAttachments([...existing, attachment]);
      return attachment;
    } on ScanCompressionException catch (e) {
      throw PairviAiException(
        e.message,
        code: PairviAiErrorCode.requestRejected,
      );
    }
  }
}
