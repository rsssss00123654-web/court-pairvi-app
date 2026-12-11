import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'pdf_ocr_document.dart';
import 'printed_ocr_parser.dart';
import 'handwriting_evaluation.dart';

class OcrHelper {
  static final ImagePicker _picker = ImagePicker();
  static const _maxFileBytes = 20 * 1024 * 1024;

  static Future<OcrDraft?> scanImage(ImageSource source) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 85,
        maxWidth: 2400, maxHeight: 3200);
    if (picked == null) return null;
    return _scanPicked([picked]);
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
      return {
        HandwritingBaseline.devanagari:
            await _measureHandwriting(image, TextRecognitionScript.devanagiri),
        HandwritingBaseline.latin:
            await _measureHandwriting(image, TextRecognitionScript.latin),
      };
    } finally {
      await _cleanup(picked.path);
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

  static Future<OcrDraft?> scanPhotos({OcrPageProgress? onProgress}) async {
    final photos = await _picker.pickMultiImage(imageQuality: 85,
        maxWidth: 2400, maxHeight: 3200);
    if (photos.isEmpty) return null;
    return _scanPicked(photos, onProgress: onProgress);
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

  static Future<OcrDraft> _scanPicked(
    List<XFile> photos, {
    OcrPageProgress? onProgress,
  }) async {
    TextRecognizer? recognizer;
    try {
      if (photos.length > PrintedOcrParser.maxPages) {
        throw ArgumentError('Too many OCR pages');
      }
      recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
      final pages = <String>[];
      final documents = <String>[];
      var totalChars = 0;
      onProgress?.call(0, photos.length);
      for (final photo in photos) {
        if (await File(photo.path).length() > _maxFileBytes) {
          throw ArgumentError('Image too large');
        }
        documents.add((await sha256.bind(File(photo.path).openRead()).first).toString());
        final result = await recognizer.processImage(InputImage.fromFilePath(photo.path));
        totalChars += result.text.length;
        if (totalChars > PrintedOcrParser.maxTextChars) {
          throw ArgumentError('OCR text too large');
        }
        pages.add(result.text);
        onProgress?.call(pages.length, photos.length);
      }
      return PrintedOcrParser.parsePages(pages).withSourceDocuments(documents, fromPhotos: true);
    } finally {
      try {
        await recognizer?.close();
      } finally {
        for (final photo in photos) {
          await _cleanup(photo.path);
        }
      }
    }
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
      final draft = await PdfOcrDocument.read(
        File(path),
        onProgress: onProgress,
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
            return result.text;
          } finally {
            if (await image.exists()) await image.delete();
          }
        },
      );
      final document = (await sha256.bind(File(path).openRead()).first).toString();
      return draft.withSourceDocuments(List.filled(draft.pageCount, document));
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
