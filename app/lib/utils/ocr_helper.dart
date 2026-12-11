import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'pdf_ocr_document.dart';
import 'ocr_image_tools.dart';
import 'printed_ocr_parser.dart';
import 'handwriting_evaluation.dart';
import 'handwriting_htr_service.dart';

class OcrHelper {
  static final ImagePicker _picker = ImagePicker();
  static const _maxFileBytes = 20 * 1024 * 1024;

  static Future<OcrDraft?> scanImage(ImageSource source, {
    Future<Uint8List?> Function(Uint8List bytes)? review,
  }) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 85,
        maxWidth: 2400, maxHeight: 3200);
    if (picked == null) return null;
    return _scanPicked([picked], review: review);
  }

  /// Experimental image transcription only. No field mapping, no claim of
  /// handwriting accuracy, and no network fallback.
  static Future<Map<HandwritingBaseline, HandwritingSample?>?> scanHandwriting(
    ImageSource source,
  ) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 90,
        maxWidth: 2400, maxHeight: 3200);
    if (picked == null) return null;
    try {
      if (await File(picked.path).length() > _maxFileBytes) {
        throw ArgumentError('Image too large');
      }
      final image = InputImage.fromFilePath(picked.path);
      final samples = <HandwritingBaseline, HandwritingSample?>{
        HandwritingBaseline.devanagari:
            await _measureHandwriting(image, TextRecognitionScript.devanagiri),
        HandwritingBaseline.latin:
            await _measureHandwriting(image, TextRecognitionScript.latin),
      };
      for (final entry in [
        (HtrScript.devanagari, HandwritingBaseline.htrDevanagari),
        (HtrScript.latin, HandwritingBaseline.htrLatin),
      ]) {
        if (!await HandwritingHtrService.isInstalled(entry.$1)) continue;
        try {
          final watch = Stopwatch()..start();
          final text = await HandwritingHtrService.recognizeFile(
            picked.path,
            entry.$1,
          );
          watch.stop();
          samples[entry.$2] = text.length <= HandwritingMetrics.maxCodeUnits
              ? HandwritingSample(text, watch.elapsedMilliseconds)
              : null;
        } catch (_) {
          samples[entry.$2] = null;
        }
      }
      return samples;
    } finally {
      await _cleanup(picked.path);
    }
  }

  /// Handwritten-photo route into the source-backed OCR review. It uses the
  /// optional dedicated local HTR model when installed, otherwise the ML Kit
  /// on-device baseline. In either case the result is only a draft.
  static Future<OcrDraft?> scanHandwritingDraft(
    ImageSource source, {
    required TextRecognitionScript script,
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrPageProgress? onProgress,
  }) async {
    final picked = await _picker.pickImage(
      source: source,
      imageQuality: 90,
      maxWidth: 2400,
      maxHeight: 3200,
    );
    if (picked == null) return null;

    Directory? work;
    TextRecognizer? recognizer;
    try {
      final original = File(picked.path);
      if (await original.length() > _maxFileBytes) {
        throw ArgumentError('Image too large');
      }
      final document = (await sha256.bind(original.openRead()).first).toString();
      var input = original;
      if (review != null) {
        final selected = await review(await original.readAsBytes());
        if (selected == null) throw const OcrScanCancelled();
        work = await (await getTemporaryDirectory()).createTemp(
          'court-ocr-handwriting-',
        );
        input = File(p.join(work.path, 'review.png'));
        await input.writeAsBytes(selected, flush: true);
      }

      final htrScript = script == TextRecognitionScript.devanagiri
          ? HtrScript.devanagari
          : HtrScript.latin;
      late final String rawText;
      late final OcrPagePreview preview;
      if (await HandwritingHtrService.isInstalled(htrScript)) {
        rawText = await HandwritingHtrService.recognizeFile(
          input.path,
          htrScript,
          onProgress: onProgress == null
              ? null
              : (completed, total) => onProgress(completed, total),
        );
        preview = await _wholePagePreview(input);
      } else {
        recognizer = TextRecognizer(script: script);
        final result = await recognizer.processImage(
          InputImage.fromFilePath(input.path),
        );
        rawText = _layoutText(result);
        preview = await _preview(input, result);
      }
      if (rawText.length > PrintedOcrParser.maxTextChars) {
        throw ArgumentError('OCR text too large');
      }
      final draft = PrintedOcrParser.parsePages([rawText]);
      return draft.withSourceDocuments(
        [document],
        fromPhotos: true,
        previews: {1: preview},
      );
    } finally {
      try {
        await recognizer?.close();
      } finally {
        try {
          await work?.delete(recursive: true);
        } finally {
          await _cleanup(picked.path);
        }
      }
    }
  }

  static Future<OcrPagePreview> _wholePagePreview(File file) async {
    final image = await OcrImageTools.decode(await file.readAsBytes());
    try {
      final bytes = await OcrImageTools.crop(
        image,
        ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        maxSide: 850,
      );
      return OcrPagePreview(bytes);
    } finally {
      image.dispose();
    }
  }

  static Future<HandwritingSample?> _measureHandwriting(
    InputImage image,
    TextRecognitionScript script,
  ) async {
    try {
      final recognizer = TextRecognizer(script: script);
      try {
        final watch = Stopwatch()..start();
        final result = await recognizer.processImage(image);
        watch.stop();
        if (result.text.length > HandwritingMetrics.maxCodeUnits) return null;
        return HandwritingSample(result.text, watch.elapsedMilliseconds);
      } finally {
        await recognizer.close();
      }
    } catch (_) {
      // A failed baseline must not prevent measuring the other engine.
      return null;
    }
  }

  static Future<OcrDraft?> scanPhotos({OcrPageProgress? onProgress, Future<Uint8List?> Function(Uint8List bytes)? review}) async {
    final photos = await _picker.pickMultiImage(imageQuality: 85,
        maxWidth: 2400, maxHeight: 3200);
    if (photos.isEmpty) return null;
    return _scanPicked(photos, onProgress: onProgress, review: review);
  }

  static Future<void> _cleanup(String path) async {
    try {
      final root = await (await getTemporaryDirectory()).resolveSymbolicLinks();
      final file = File(path);
      if (await file.exists() && p.isWithin(root, await file.resolveSymbolicLinks())) {
        await file.delete();
      }
    } catch (_) {
      // Best effort; do not log sensitive paths.
    }
  }

  /// Restores visible cell gaps when the recognizer collapses them to one space.
  /// The person parser still requires a recognized heading and column names.
  static String _layoutText(RecognizedText result) {
    final lines = result.blocks.expand((block) => block.lines).toList();
    final original = result.text.split('\n');
    if (original.length != lines.length) return result.text;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (original[index].contains(RegExp(r' {2,}'))) continue;
      if (line.text.trim() != original[index].trim() ||
          line.elements.length < 2 || line.boundingBox.height <= 0) continue;
      final words = line.elements;
      if (OcrPagePreview.lineKey(words.map((word) => word.text).join(' ')) !=
          OcrPagePreview.lineKey(line.text)) continue;
      final formatted = StringBuffer(words.first.text);
      for (var i = 1; i < words.length; i++) {
        final gap = words[i].boundingBox.left - words[i - 1].boundingBox.right;
        formatted.write(gap >= line.boundingBox.height * 0.8 ? '  ' : ' ');
        formatted.write(words[i].text);
      }
      original[index] = formatted.toString();
    }
    return original.join('\n');
  }

  static Future<OcrPagePreview> _preview(File file, RecognizedText result) async {
    final image = await OcrImageTools.decode(await file.readAsBytes());
    try {
      final regions = <String, OcrRegion>{};
      final ambiguous = <String>{};
      for (final block in result.blocks) {
        for (final line in block.lines) {
          final key = OcrPagePreview.lineKey(line.text);
          final box = line.boundingBox;
          if (regions.containsKey(key)) ambiguous.add(key);
          regions[key] = (
            left: box.left / image.width, top: box.top / image.height,
            right: box.right / image.width, bottom: box.bottom / image.height,
          );
        }
      }
      for (final key in ambiguous) {
        regions.remove(key);
      }
      final bytes = await OcrImageTools.crop(image,
          ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          maxSide: 850);
      return OcrPagePreview(bytes, regions);
    } finally {
      image.dispose();
    }
  }

  static Future<OcrDraft> _scanPicked(
    List<XFile> photos, {
    OcrPageProgress? onProgress,
    Future<Uint8List?> Function(Uint8List bytes)? review,
  }) async {
    TextRecognizer? recognizer;
    Directory? work;
    try {
      if (photos.length > PrintedOcrParser.maxPages) {
        throw ArgumentError('Too many OCR pages');
      }
      recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
      final pages = <List<String>>[];
      final documents = <String>[];
      final previews = <int, OcrPagePreview>{};
      var totalChars = 0;
      onProgress?.call(0, photos.length);
      for (final photo in photos) {
        if (await File(photo.path).length() > _maxFileBytes) {
          throw ArgumentError('Image too large');
        }
        documents.add((await sha256.bind(File(photo.path).openRead()).first).toString());
        var input = File(photo.path);
        if (review != null) {
          final selected = await review(await input.readAsBytes());
          if (selected == null) throw const OcrScanCancelled();
          final directory = work ??= await (await getTemporaryDirectory())
              .createTemp('court-ocr-review-');
          input = await File(p.join(directory.path, 'review.png')).writeAsBytes(selected);
        }
        final result = await recognizer.processImage(InputImage.fromFilePath(input.path));
        previews[pages.length + 1] = await _preview(input, result);
        final layout = _layoutText(result);
        totalChars += layout.length;
        if (totalChars > PrintedOcrParser.maxTextChars) {
          throw ArgumentError('OCR text too large');
        }
        // Keep each engine's evidence as separate alternatives on the same page.
        // Do not splice uncertain characters into legal identifiers.
        final alternatives = <String>[layout];
        // An enhanced copy is a second pass, never a replacement of evidence.
        try {
          final directory = work ??= await (await getTemporaryDirectory()).createTemp('court-ocr-enhance-');
          final enhanced = await File(p.join(directory.path, 'enhanced.png')).writeAsBytes(
            await OcrImageTools.enhance(await input.readAsBytes()));
          final improved = _layoutText(await recognizer.processImage(InputImage.fromFilePath(enhanced.path)));
          if (improved.trim().isNotEmpty && improved != layout &&
              totalChars + improved.length + 1 <= PrintedOcrParser.maxTextChars) {
            alternatives.add(improved);
            totalChars += improved.length + 1;
          }
        } catch (_) {
          // Original recognition still works when enhancement is unavailable.
        }
        for (final script in [HtrScript.devanagari, HtrScript.latin]) {
          if (!await HandwritingHtrService.isInstalled(script)) continue;
          try {
            final text = await HandwritingHtrService.recognizeFile(input.path, script);
            if (text.trim().isNotEmpty &&
                totalChars + text.length + 1 <= PrintedOcrParser.maxTextChars) {
              alternatives.add(text);
              totalChars += text.length + 1;
            }
          } catch (_) {
            // Printed OCR remains available if an optional model fails.
          }
        }
        pages.add(alternatives);
        onProgress?.call(pages.length, photos.length);
      }
      return PrintedOcrParser.parseAlternatives(pages).withSourceDocuments(documents, fromPhotos: true, previews: previews);
    } finally {
      try {
        await recognizer?.close();
      } finally {
        try {
          await work?.delete(recursive: true);
        } finally {
          for (final photo in photos) {
            await _cleanup(photo.path);
          }
        }
      }
    }
  }

  static Map<String, OcrRegion> _pdfRegions(PdfPage page, PdfPageRawText text) {
    if (text.charRects.length != text.fullText.length) return {};
    final regions = <String, OcrRegion>{};
    final seen = <String>{};
    for (final match in RegExp(r'[^\r\n]+').allMatches(text.fullText)) {
      final key = OcrPagePreview.lineKey(match.group(0)!);
      if (key.isEmpty) continue;
      if (!seen.add(key)) {
        regions.remove(key);
        continue;
      }
      PdfRect? bounds;
      for (var i = match.start; i < match.end; i++) {
        final rect = text.charRects[i];
        if (!rect.isEmpty) bounds = bounds?.merge(rect) ?? rect;
      }
      if (bounds == null) continue;
      final rect = bounds.toRect(page: page);
      regions[key] = (
        left: rect.left / page.width, top: rect.top / page.height,
        right: rect.right / page.width, bottom: rect.bottom / page.height,
      );
    }
    return regions;
  }

  static Future<OcrDraft?> scanPdf({OcrPageProgress? onProgress}) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      allowMultiple: false,
      withData: false,
    );
    if (picked == null) return null;
    final path = picked.files.single.path;
    if (path == null) {
      throw const PdfOcrException('चुनी गई PDF उपलब्ध नहीं है।');
    }
    Directory? work;
    TextRecognizer? recognizer;
    try {
      final previews = <int, OcrPagePreview>{};
      final draft = await PdfOcrDocument.read(
        File(path),
        onProgress: onProgress,
        onTextPage: (page, text) async {
          previews[page.pageNumber] = OcrPagePreview(
            await PdfOcrDocument.renderPage(page, maxSide: 850),
            _pdfRegions(page, text),
          );
        },
        recognizePage: (page) async {
          final directory = work ??= await (await getTemporaryDirectory())
              .createTemp('court-ocr-');
          final engine = recognizer ??= TextRecognizer(
            script: TextRecognitionScript.devanagiri,
          );
          final image = File(p.join(directory.path, 'page.png'));
          try {
            await image.writeAsBytes(await PdfOcrDocument.renderPage(page));
            final result = await engine.processImage(
              InputImage.fromFilePath(image.path),
            );
            previews[page.pageNumber] = await _preview(image, result);
            return _layoutText(result);
          } finally {
            if (await image.exists()) await image.delete();
          }
        },
      );
      final document = (await sha256.bind(File(path).openRead()).first).toString();
      return draft.withSourceDocuments(List.filled(draft.pageCount, document), previews: previews);
    } finally {
      try {
        await recognizer?.close();
      } finally {
        try {
          final directory = work;
          if (directory != null && await directory.exists()) {
            await directory.delete(recursive: true);
          }
        } finally {
          await _cleanup(path);
        }
      }
    }
  }
}
