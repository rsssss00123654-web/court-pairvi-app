import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/cloud_vision_ocr.dart';
import '../services/local_ocr.dart';
import '../services/unified_ocr.dart';
import 'pdf_ocr_document.dart';
import 'ocr_image_tools.dart';
import 'scan_compression.dart';
import 'printed_ocr_parser.dart';

class OcrHelper {
  static final ImagePicker _picker = ImagePicker();
  static const _maxFileBytes = 20 * 1024 * 1024;

  /// Startup only, before any scanner starts. Interrupted OCR may leave
  /// plaintext copies of court documents in these app-owned cache folders.
  static Future<void> cleanupInterruptedWork({Directory? temporaryDirectory}) async {
    final root = temporaryDirectory ?? await getTemporaryDirectory();
    if (!await root.exists()) return;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (!RegExp(r'^(?:court-ocr-(?:review-)?|pairvi-ocr-evidence-)[A-Za-z0-9]+$').hasMatch(name)) continue;
      try {
        await entity.delete(recursive: true);
      } on FileSystemException {
        // Retry on the next startup; never block register access.
      }
    }
  }

  static Future<OcrDraft?> scanImage(
    ImageSource source, {
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    required OcrRecognitionSession cloud,
  }) async {
    final picked = await _picker.pickImage(
      source: source,
      imageQuality: 100,
    );
    if (picked == null) return null;
    return _scanPicked([picked], review: review, hint: hint, cloud: cloud);
  }

  static Future<OcrDraft?> scanPhotos({
    OcrPageProgress? onProgress,
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    required OcrRecognitionSession cloud,
  }) async {
    final photos = await _picker.pickMultiImage(
      imageQuality: 100,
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

  static int _fieldScore(String text, OcrDocumentHint hint) {
    if (text.length > PrintedOcrParser.maxTextChars) return 0;
    final fields = PrintedOcrParser.parse(text, hint: hint).candidates;
    return fields.fold(0, (score, field) => score + (field.isPerson ? 20 : 2));
  }

  static Future<({List<String> texts, OcrPagePreview preview, String inputPath, List<String> notes, OcrPageImage? aiImage})> _readPage(
    File file, OcrRecognitionSession cloud, OcrDocumentHint hint,
  ) async {
    final image = await OcrImageTools.decode(await file.readAsBytes());
    try {
      final area = ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      // Re-encode selected pixels, removing original image metadata.
      final selected = await OcrImageTools.crop(image, area,
        maxSide: cloud.isLocal ? LocalOcrService.maxSide : ScanCompression.maxSide);
      final Uint8List input;
      if (cloud.isLocal && selected.length <= LocalOcrService.maxImageBytes) {
        // Lossless pixels for local inference. The original is never replaced.
        input = selected;
      } else {
        try {
          input = (await ScanCompression.optimize(selected,
            maxBytes: cloud.isLocal ? LocalOcrService.maxImageBytes : CloudVisionOcr.maxImageBytes,
            preferredBytes: cloud.isLocal ? LocalOcrService.maxImageBytes : ScanCompression.targetBytes)).bytes;
        } on ScanCompressionException catch (e) {
          if (cloud.isLocal) throw LocalOcrException(e.message);
          throw CloudOcrException(e.message);
        }
      }
      final result = await cloud.recognize(input);
      final texts = <String>{
        result.layout.text, result.rawText, ...result.alternativeTexts,
      }.where((text) => text.trim().isNotEmpty).toList();
      if (texts.isEmpty) texts.add('');
      OcrPageImage? aiImage;
      if (cloud is UnifiedOcrSession && cloud.mode.usesCloud && cloud.collectAiImages) {
        try {
          final copy = await ScanCompression.optimize(selected, maxBytes: 7000000);
          aiImage = OcrPageImage(copy.bytes, copy.mimeType);
        } on ScanCompressionException {
          // Text and original source remain available.
        }
      }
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
        await OcrImageTools.crop(image, area, maxSide: 850), regions), inputPath: file.path,
        notes: result.engineNotes, aiImage: aiImage);
    } finally { image.dispose(); }
  }

  static Future<OcrDraft> _scanPicked(
    List<XFile> photos, {
    OcrPageProgress? onProgress,
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    required OcrRecognitionSession cloud,
    bool cleanupSources = true,
  }) async {
    Directory? work;
    try {
      if (photos.length > PrintedOcrParser.maxPages) {
        throw ArgumentError('Too many OCR pages');
      }
      work = await (await getTemporaryDirectory()).createTemp(
        'court-ocr-review-',
      );
      final pages = <List<String>>[];
      final documents = <String>[];
      final previews = <int, OcrPagePreview>{};
      var totalChars = 0, aiBytes = 0;
      final notes = <String>[];
      final aiImages = <int, OcrPageImage>{};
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
        final page = await _readPage(input, cloud, hint);
        previews[pages.length + 1] = page.preview;
        notes.addAll(page.notes.map((note) => 'पृष्ठ ${pages.length + 1}: $note'));
        if (page.aiImage case final copy?) {
          if (aiImages.length < 6 && aiBytes + copy.bytes.length <= 7000000) {
            aiImages[pages.length + 1] = copy; aiBytes += copy.bytes.length;
          }
        }
        final alternatives = <String>[];
        for (final text in page.texts) {
          if (totalChars + text.length > PrintedOcrParser.maxTextChars) {
            throw ArgumentError('OCR text too large; fewer pages needed');
          }
          alternatives.add(text);
          totalChars += text.length;
        }
        pages.add(alternatives);
        onProgress?.call(pages.length, photos.length);
      }
      return PrintedOcrParser.parseAlternatives(
        pages,
        hint: hint,
      ).withSourceDocuments(documents, fromPhotos: true, previews: previews)
        .withRecognition(cloud is UnifiedOcrSession ? cloud.mode.name : 'offline', notes, aiImages);
    } finally {
      try {
        await work?.delete(recursive: true);
      } on FileSystemException {
        // Startup cleanup owns these work directories; keep the OCR result.
      } finally {
        if (cleanupSources) {
          for (final photo in photos) {
            await _cleanup(photo.path);
          }
        }
      }
    }
  }

  static Future<OcrDraft?> scanPdf({
    OcrPageProgress? onProgress,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    required OcrRecognitionSession cloud,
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
    try {
      return await _scanPdfFile(
        File(path),
        onProgress: onProgress,
        hint: hint,
        cloud: cloud,
        preferEmbeddedText: cloud.isLocal,
        keepUnreadableLocalPages: cloud.isLocal,
      );
    } finally {
      await _cleanup(path);
    }
  }

  /// Read a caller-owned source (including a temporary vault preview) through
  /// the same OCR/crop/compression pipeline. Only this method's work files are
  /// deleted; the caller remains responsible for its original/preview.
  static Future<OcrDraft> scanFile(
    File input, {
    required OcrRecognitionSession cloud,
    Future<Uint8List?> Function(Uint8List bytes)? review,
    OcrPageProgress? onProgress,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    List<int>? selectedPages,
    bool preferEmbeddedText = false,
    bool keepUnreadableLocalPages = false,
  }) async {
    final length = await input.length();
    if (length == 0 || length > _maxFileBytes) {
      throw const PdfOcrException('दस्तावेज़ का आकार 20 MB तक होना चाहिए।');
    }
    final handle = await input.open();
    late final List<int> header;
    try {
      header = await handle.read(5);
    } finally {
      await handle.close();
    }
    if (String.fromCharCodes(header) == '%PDF-') {
      return _scanPdfFile(
        input,
        onProgress: onProgress,
        hint: hint,
        cloud: cloud,
        selectedPages: selectedPages,
        preferEmbeddedText: preferEmbeddedText,
        keepUnreadableLocalPages: keepUnreadableLocalPages,
      );
    }
    return _scanPicked(
      [XFile(input.path)],
      cloud: cloud,
      review: review,
      onProgress: onProgress,
      hint: hint,
      cleanupSources: false,
    );
  }

  static Future<OcrDraft> _scanPdfFile(
    File input, {
    required OcrRecognitionSession cloud,
    OcrPageProgress? onProgress,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    List<int>? selectedPages,
    bool preferEmbeddedText = false,
    bool keepUnreadableLocalPages = false,
  }) async {
    Directory? work;
    try {
      final previews = <int, OcrPagePreview>{};
      final alternatives = <int, List<String>>{};
      final notes = <String>[];
      final aiImages = <int, OcrPageImage>{};
      var aiBytes = 0;
      final draft = await PdfOcrDocument.read(
        input,
        onProgress: onProgress,
        forceRaster: !preferEmbeddedText,
        selectedPages: selectedPages,
        onTextPage: (page, text) async {
          alternatives[page.pageNumber] = [text.fullText];
          notes.add('पृष्ठ ${page.pageNumber}: PDF का मूल टेक्स्ट।');
        },
        recognizePage: (page) async {
          final directory = work ??= await (await getTemporaryDirectory())
              .createTemp('court-ocr-');
          final image = File(p.join(directory.path, 'page.png'));
          try {
            await image.writeAsBytes(await PdfOcrDocument.renderPage(page));
            final result = await _readPage(image, cloud, hint);
            previews[page.pageNumber] = result.preview;
            alternatives[page.pageNumber] = result.texts;
            notes.addAll(result.notes.map((note) => 'पृष्ठ ${page.pageNumber}: $note'));
            if (result.aiImage case final copy?) {
              if (aiImages.length < 6 && aiBytes + copy.bytes.length <= 7000000) {
                aiImages[page.pageNumber] = copy; aiBytes += copy.bytes.length;
              }
            }
            return result.texts.first;
          } on LocalOcrException {
            if (!cloud.isLocal || !keepUnreadableLocalPages) rethrow;
            // One unavailable scan must not erase the other pages. The
            // empty page remains attached and requires manual review.
            alternatives[page.pageNumber] = [''];
            return '';
          } finally {
            try { if (await image.exists()) await image.delete(); }
            on FileSystemException { /* containing work directory is cleaned below */ }
          }
        },
      );
      final sourcePages = draft.sourcePageNumbers.isEmpty
          ? List.generate(draft.pageCount, (index) => index + 1)
          : draft.sourcePageNumbers;
      return PrintedOcrParser.parseAlternatives([
            for (final page in sourcePages) alternatives[page]!,
          ], hint: hint, sourcePageNumbers: sourcePages)
          .withSourceDocuments(
            draft.sourceDocuments,
            previews: {
              for (var i = 0; i < sourcePages.length; i++)
                if (previews.containsKey(sourcePages[i])) i + 1: previews[sourcePages[i]]!,
            },
          )
          .withRecognition(cloud is UnifiedOcrSession ? cloud.mode.name : 'offline', notes, {
            for (var i = 0; i < sourcePages.length; i++)
              if (aiImages.containsKey(sourcePages[i])) i + 1: aiImages[sourcePages[i]]!,
          });
    } finally {
      final directory = work;
      try {
        if (directory != null && await directory.exists()) {
          await directory.delete(recursive: true);
        }
      } on FileSystemException { /* startup retries; preserve the recognition result */ }
    }
  }
}
