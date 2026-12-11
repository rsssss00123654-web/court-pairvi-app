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

import '../services/cloud_vision_ocr.dart';
import 'pdf_ocr_document.dart';
import 'ocr_image_tools.dart';
import 'ocr_page_layout.dart';
import 'printed_ocr_parser.dart';
import 'handwriting_evaluation.dart';
import 'handwriting_htr_service.dart';

class OcrHelper {
  static final ImagePicker _picker = ImagePicker();
  static const _maxFileBytes = 20 * 1024 * 1024;

  static Future<OcrDraft?> scanImage(
    ImageSource source, {
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    CloudOcrSession? cloud,
  }) async {
    final picked = await _picker.pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 2400,
      maxHeight: 3200,
    );
    if (picked == null) return null;
    return _scanPicked([picked], review: review, hint: hint, cloud: cloud);
  }

  /// Experimental image transcription only. No field mapping, no claim of
  /// handwriting accuracy, and no network fallback.
  static Future<Map<HandwritingBaseline, HandwritingSample?>?> scanHandwriting(
    ImageSource source,
  ) async {
    final picked = await _picker.pickImage(
      source: source,
      imageQuality: 90,
      maxWidth: 2400,
      maxHeight: 3200,
    );
    if (picked == null) return null;
    try {
      if (await File(picked.path).length() > _maxFileBytes) {
        throw ArgumentError('Image too large');
      }
      final image = InputImage.fromFilePath(picked.path);
      final samples = <HandwritingBaseline, HandwritingSample?>{
        HandwritingBaseline.devanagari: await _measureHandwriting(
          image,
          TextRecognitionScript.devanagiri,
        ),
        HandwritingBaseline.latin: await _measureHandwriting(
          image,
          TextRecognitionScript.latin,
        ),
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
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) async {
    // Only the bundled Latin and Devanagari ML Kit models are supported.
    // Do not call the native plugin with an optional, absent recognizer.
    if (script != TextRecognitionScript.devanagiri &&
        script != TextRecognitionScript.latin) {
      throw ArgumentError.value(script, 'script', 'Unsupported OCR script');
    }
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
      final document = (await sha256.bind(original.openRead()).first)
          .toString();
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
        final layout = _layout(result);
        rawText = layout.text;
        preview = await _preview(input, result, layouts: [layout]);
      }
      if (rawText.length > PrintedOcrParser.maxTextChars) {
        throw ArgumentError('OCR text too large');
      }
      final draft = PrintedOcrParser.parsePages([rawText], hint: hint);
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

  static Future<OcrDraft?> scanPhotos({
    OcrPageProgress? onProgress,
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    CloudOcrSession? cloud,
  }) async {
    final photos = await _picker.pickMultiImage(
      imageQuality: 85,
      maxWidth: 2400,
      maxHeight: 3200,
    );
    if (photos.isEmpty) return null;
    return _scanPicked(
      photos,
      onProgress: onProgress,
      review: review,
      hint: hint,
      cloud: cloud,
    );
  }

  static Future<void> _cleanup(String path) async {
    try {
      final root = await (await getTemporaryDirectory()).resolveSymbolicLinks();
      final file = File(path);
      if (await file.exists() &&
          p.isWithin(root, await file.resolveSymbolicLinks())) {
        await file.delete();
      }
    } catch (_) {
      // Best effort; do not log sensitive paths.
    }
  }

  /// ML Kit blocks are often column-major. Reconstruct rows from coordinates
  /// rather than treating each block's line as a complete legal record.
  static OcrPageLayout _layout(RecognizedText result) {
    final boxes = <OcrTextBox>[];
    for (final block in result.blocks) {
      for (final line in block.lines) {
        if (line.elements.isEmpty) {
          final box = line.boundingBox;
          boxes.add(
            OcrTextBox(line.text, box.left, box.top, box.right, box.bottom),
          );
        } else {
          for (final word in line.elements) {
            final box = word.boundingBox;
            boxes.add(
              OcrTextBox(word.text, box.left, box.top, box.right, box.bottom),
            );
          }
        }
      }
    }
    return OcrPageLayout.reconstruct(boxes, fallback: result.text);
  }

  static int _fieldScore(String text, OcrDocumentHint hint) {
    if (text.length > PrintedOcrParser.maxTextChars) return 0;
    final fields = PrintedOcrParser.parse(text, hint: hint).candidates;
    return fields.fold(0, (score, field) => score + (field.isPerson ? 20 : 2));
  }

  /// Each script and image pass remains independent. Choosing a rotation needs
  /// actual labelled fields/rows; character count alone cannot rotate evidence.
  static Future<
    ({List<String> texts, OcrPagePreview preview, String inputPath})
  >
  _readPrintedPage(
    File source,
    TextRecognizer devanagari,
    TextRecognizer latin,
    Directory work,
    OcrDocumentHint hint,
  ) async {
    Future<({RecognizedText raw, OcrPageLayout layout})> read(
      File file,
      TextRecognizer engine,
    ) async {
      final raw = await engine.processImage(InputImage.fromFilePath(file.path));
      return (raw: raw, layout: _layout(raw));
    }

    var input = source;
    var first = await read(input, devanagari);
    final passes = [first];
    try {
      passes.add(await read(input, latin));
    } catch (_) {
      // The Hindi pass remains available if the other script cannot run.
    }
    int score(({RecognizedText raw, OcrPageLayout layout}) pass) {
      final layoutScore = _fieldScore(pass.layout.text, hint);
      final rawScore = _fieldScore(pass.raw.text, hint);
      return layoutScore > rawScore ? layoutScore : rawScore;
    }

    // The user still sees the chosen crop/rotation in the source preview. Retry
    // quarter turns only for an unreadable page, keeping the original on ties.
    if (passes.every((pass) => score(pass) == 0)) {
      try {
        final image = await OcrImageTools.decode(await source.readAsBytes());
        try {
          var bestScore = 0;
          for (var turns = 1; turns < 4; turns++) {
            try {
              final rotated =
                  await File(p.join(work.path, 'rotation-$turns.png'))
                      .writeAsBytes(
                        await OcrImageTools.crop(
                          image,
                          ui.Rect.fromLTWH(
                            0,
                            0,
                            image.width.toDouble(),
                            image.height.toDouble(),
                          ),
                          turns: turns,
                        ),
                      );
              final candidate = await read(rotated, devanagari);
              final value = score(candidate);
              if (value > bestScore) {
                bestScore = value;
                input = rotated;
                first = candidate;
              }
            } catch (_) {
              // An optional rotated pass must not discard the original text.
            }
          }
          if (input != source) {
            passes
              ..clear()
              ..add(first);
            try {
              passes.add(await read(input, latin));
            } catch (_) {}
          }
        } finally {
          image.dispose();
        }
      } catch (_) {
        // Keep the original if image conversion is unsupported.
      }
    }
    try {
      final enhanced = await File(p.join(work.path, 'enhanced.png'))
          .writeAsBytes(await OcrImageTools.enhance(await input.readAsBytes()));
      passes.add(await read(enhanced, devanagari));
    } catch (_) {
      // The unenhanced transcription is retained when this optional pass fails.
    }
    final texts = <String>[];
    for (final pass in passes) {
      for (final text in [pass.layout.text, pass.raw.text]) {
        if (text.trim().isNotEmpty && !texts.contains(text)) texts.add(text);
      }
    }
    if (texts.isEmpty) texts.add('');
    // Prefer the pass with the most usable fields, preserving stable order on
    // ties. Do not splice words from different recognizers into one person.
    var best = 0;
    for (var i = 1; i < texts.length; i++) {
      if (_fieldScore(texts[i], hint) > _fieldScore(texts[best], hint))
        best = i;
    }
    if (best != 0) texts.insert(0, texts.removeAt(best));
    return (
      texts: texts,
      inputPath: input.path,
      preview: await _preview(
        input,
        first.raw,
        layouts: passes.map((pass) => pass.layout).toList(),
      ),
    );
  }

  static Future<OcrPagePreview> _preview(
    File file,
    RecognizedText result, {
    List<OcrPageLayout> layouts = const [],
  }) async {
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
            left: box.left / image.width,
            top: box.top / image.height,
            right: box.right / image.width,
            bottom: box.bottom / image.height,
          );
        }
      }
      for (final layout in layouts) {
        for (final entry in layout.lines.entries) {
          final box = entry.value;
          final region = (
            left: box.left / image.width,
            top: box.top / image.height,
            right: box.right / image.width,
            bottom: box.bottom / image.height,
          );
          final existing = regions[entry.key];
          if (existing != null &&
              ((existing.left - region.left).abs() > 0.01 ||
                  (existing.top - region.top).abs() > 0.01 ||
                  (existing.right - region.right).abs() > 0.01 ||
                  (existing.bottom - region.bottom).abs() > 0.01)) {
            ambiguous.add(entry.key);
          } else {
            regions[entry.key] = region;
          }
        }
      }
      for (final key in ambiguous) {
        regions.remove(key);
      }
      final bytes = await OcrImageTools.crop(
        image,
        ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        maxSide: 850,
      );
      return OcrPagePreview(bytes, regions);
    } finally {
      image.dispose();
    }
  }

  static Future<({List<String> texts, OcrPagePreview preview, String inputPath})> _readCloudPage(
    File file, CloudOcrSession cloud, OcrDocumentHint hint,
  ) async {
    final image = await OcrImageTools.decode(await file.readAsBytes());
    try {
      final area = ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      // Re-encode selected pixels, removing original image metadata.
      var bytes = await OcrImageTools.crop(image, area, maxSide: 3200);
      for (final side in [2400, 1800, 1200]) {
        if (bytes.length <= CloudVisionOcr.maxImageBytes) break;
        bytes = await OcrImageTools.crop(image, area, maxSide: side);
      }
      final result = await cloud.recognize(bytes);
      final texts = <String>[result.layout.text,
        if (result.rawText != result.layout.text) result.rawText];
      if (texts.length > 1 && _fieldScore(texts.last, hint) > _fieldScore(texts.first, hint)) {
        texts.insert(0, texts.removeLast());
      }
      final regions = <String, OcrRegion>{};
      if (result.width > 0 && result.height > 0) {
        for (final entry in result.layout.lines.entries) {
          final box = entry.value;
          regions[entry.key] = (left: box.left / result.width, top: box.top / result.height,
            right: box.right / result.width, bottom: box.bottom / result.height);
        }
      }
      return (texts: texts, preview: OcrPagePreview(
        await OcrImageTools.crop(image, area, maxSide: 850), regions), inputPath: file.path);
    } finally { image.dispose(); }
  }

  static Future<({List<String> texts, OcrPagePreview preview, String inputPath})> _readPage(
    File input, TextRecognizer? devanagari, TextRecognizer? latin,
    Directory work, OcrDocumentHint hint, CloudOcrSession? cloud,
  ) async {
    if (cloud?.mode == CloudOcrMode.cloud) return _readCloudPage(input, cloud!, hint);
    final local = await _readPrintedPage(input, devanagari!, latin!, work, hint);
    if (cloud != null && local.texts.every((t) => _fieldScore(t, hint) == 0)) {
      final remote = await _readCloudPage(input, cloud, hint);
      if (remote.texts.any((t) => t.trim().isNotEmpty)) return remote;
    }
    return local;
  }

  static Future<OcrDraft> _scanPicked(
    List<XFile> photos, {
    OcrPageProgress? onProgress,
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    CloudOcrSession? cloud,
  }) async {
    TextRecognizer? recognizer, latin;
    Directory? work;
    try {
      if (photos.length > PrintedOcrParser.maxPages) {
        throw ArgumentError('Too many OCR pages');
      }
      if (cloud?.mode != CloudOcrMode.cloud) {
        recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
        latin = TextRecognizer(script: TextRecognitionScript.latin);
      }
      work = await (await getTemporaryDirectory()).createTemp(
        'court-ocr-review-',
      );
      final pages = <List<String>>[];
      final documents = <String>[];
      final previews = <int, OcrPagePreview>{};
      var totalChars = 0;
      onProgress?.call(0, photos.length);
      for (final photo in photos) {
        if (await File(photo.path).length() > _maxFileBytes) {
          throw ArgumentError('Image too large');
        }
        documents.add(
          (await sha256.bind(File(photo.path).openRead()).first).toString(),
        );
        var input = File(photo.path);
        if (review != null) {
          final selected = await review(await input.readAsBytes());
          if (selected == null) throw const OcrScanCancelled();
          input = await File(p.join(work.path, 'review.png'))
              .writeAsBytes(selected);
        }
        final page = await _readPage(input, recognizer, latin, work, hint, cloud);
        previews[pages.length + 1] = page.preview;
        final alternatives = <String>[];
        for (final text in page.texts) {
          if (totalChars + text.length > PrintedOcrParser.maxTextChars) {
            if (alternatives.isEmpty) throw ArgumentError('OCR text too large');
            continue;
          }
          alternatives.add(text);
          totalChars += text.length;
        }
        for (final script in [HtrScript.devanagari, HtrScript.latin]) {
          if (cloud != null) break;
          if (!await HandwritingHtrService.isInstalled(script)) continue;
          try {
            final text = await HandwritingHtrService.recognizeFile(
              page.inputPath,
              script,
            );
            if (text.trim().isNotEmpty &&
                !alternatives.contains(text) &&
                totalChars + text.length <= PrintedOcrParser.maxTextChars) {
              alternatives.add(text);
              totalChars += text.length;
            }
          } catch (_) {}
        }
        pages.add(alternatives);
        onProgress?.call(pages.length, photos.length);
      }
      return PrintedOcrParser.parseAlternatives(
        pages,
        hint: hint,
      ).withSourceDocuments(documents, fromPhotos: true, previews: previews);
    } finally {
      try {
        try {
          await recognizer?.close();
        } finally {
          await latin?.close();
        }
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
        left: rect.left / page.width,
        top: rect.top / page.height,
        right: rect.right / page.width,
        bottom: rect.bottom / page.height,
      );
    }
    return regions;
  }

  static OcrPageLayout _pdfLayout(PdfPage page, PdfPageRawText text) {
    if (text.charRects.length != text.fullText.length) {
      return OcrPageLayout(text.fullText, const {});
    }
    final boxes = <OcrTextBox>[];
    for (final word in RegExp(r'\S+').allMatches(text.fullText)) {
      PdfRect? bounds;
      for (var i = word.start; i < word.end; i++) {
        final rect = text.charRects[i];
        if (!rect.isEmpty) bounds = bounds?.merge(rect) ?? rect;
      }
      if (bounds == null) continue;
      final box = bounds.toRect(page: page);
      boxes.add(
        OcrTextBox(word.group(0)!, box.left, box.top, box.right, box.bottom),
      );
    }
    return OcrPageLayout.reconstruct(boxes, fallback: text.fullText);
  }

  static Future<OcrDraft?> scanPdf({
    OcrPageProgress? onProgress,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    CloudOcrSession? cloud,
  }) async {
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
    TextRecognizer? recognizer, latin;
    try {
      final previews = <int, OcrPagePreview>{};
      final alternatives = <int, List<String>>{};
      final draft = await PdfOcrDocument.read(
        File(path),
        onProgress: onProgress,
        forceRaster: cloud?.mode == CloudOcrMode.cloud,
        onTextPage: (page, text) async {
          final layout = _pdfLayout(page, text);
          final regions = _pdfRegions(page, text);
          for (final entry in layout.lines.entries) {
            final box = entry.value;
            regions[entry.key] = (
              left: box.left / page.width,
              top: box.top / page.height,
              right: box.right / page.width,
              bottom: box.bottom / page.height,
            );
          }
          final texts = [
            layout.text,
            if (layout.text != text.fullText) text.fullText,
          ];
          if (texts.length == 2 &&
              _fieldScore(texts[1], hint) > _fieldScore(texts[0], hint)) {
            texts.insert(0, texts.removeLast());
          }
          alternatives[page.pageNumber] = texts;
          previews[page.pageNumber] = OcrPagePreview(
            await PdfOcrDocument.renderPage(page, maxSide: 850),
            regions,
          );
        },
        recognizePage: (page) async {
          final directory = work ??= await (await getTemporaryDirectory())
              .createTemp('court-ocr-');
          final engine = cloud?.mode == CloudOcrMode.cloud ? null :
              (recognizer ??= TextRecognizer(script: TextRecognitionScript.devanagiri));
          final image = File(p.join(directory.path, 'page.png'));
          try {
            await image.writeAsBytes(await PdfOcrDocument.renderPage(page));
            final second = cloud?.mode == CloudOcrMode.cloud ? null :
                (latin ??= TextRecognizer(script: TextRecognitionScript.latin));
            final result = await _readPage(image, engine, second, directory, hint, cloud);
            previews[page.pageNumber] = result.preview;
            alternatives[page.pageNumber] = result.texts;
            return result.texts.first;
          } finally {
            if (await image.exists()) await image.delete();
          }
        },
      );
      final document = (await sha256.bind(File(path).openRead()).first)
          .toString();
      return PrintedOcrParser.parseAlternatives([
        for (var page = 1; page <= draft.pageCount; page++) alternatives[page]!,
      ], hint: hint).withSourceDocuments(
        List.filled(draft.pageCount, document),
        previews: previews,
      );
    } finally {
      try {
        try {
          await recognizer?.close();
        } finally {
          await latin?.close();
        }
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
