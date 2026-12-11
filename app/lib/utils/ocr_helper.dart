import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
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

  static Future<OcrDraft?> scanPhotos() async {
    final photos = await _picker.pickMultiImage(imageQuality: 85,
        maxWidth: 2400, maxHeight: 3200);
    if (photos.isEmpty) return null;
    return _scanPicked(photos);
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

  static Future<OcrDraft> _scanPicked(List<XFile> photos) async {
    TextRecognizer? recognizer;
    try {
      if (photos.length > PrintedOcrParser.maxPages) {
        throw ArgumentError('Too many OCR pages');
      }
      recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
      final pages = <String>[];
      var totalChars = 0;
      for (final photo in photos) {
        if (await File(photo.path).length() > _maxFileBytes) {
          throw ArgumentError('Image too large');
        }
        final result = await recognizer.processImage(InputImage.fromFilePath(photo.path));
        totalChars += result.text.length;
        if (totalChars > PrintedOcrParser.maxTextChars) {
          throw ArgumentError('OCR text too large');
        }
        pages.add(result.text);
      }
      return PrintedOcrParser.parsePages(pages);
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

  /// Raster-only PDF OCR using the existing printing dependency.
  static Future<OcrDraft?> scanPdf() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom,
        allowedExtensions: ['pdf'], allowMultiple: false, withData: false);
    if (picked == null) return null;
    final path = picked.files.single.path;
    if (path == null) throw StateError('PDF unavailable');
    Directory? work;
    TextRecognizer? recognizer;
    try {
      final file = File(path);
      final size = await file.length();
      if (size < 5 || size > _maxFileBytes) throw ArgumentError('PDF size out of bounds');
      final bytes = await file.readAsBytes();
      if (String.fromCharCodes(bytes.take(5)) != '%PDF-') {
        throw const FormatException('Not a PDF');
      }
      work = await (await getTemporaryDirectory()).createTemp('court-ocr-');
      recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
      final pages = <String>[];
      var totalChars = 0;
      await for (final raster in Printing.raster(bytes, dpi: 180)) {
        if (pages.length >= PrintedOcrParser.maxPages) {
          throw ArgumentError('Too many PDF pages');
        }
        final image = File(p.join(work.path, 'page.png'));
        try {
          await image.writeAsBytes(await raster.toPng(), flush: true);
          final result = await recognizer.processImage(InputImage.fromFilePath(image.path));
          totalChars += result.text.length;
          if (totalChars > PrintedOcrParser.maxTextChars) {
            throw ArgumentError('OCR text too large');
          }
          pages.add(result.text);
        } finally {
          if (await image.exists()) await image.delete();
        }
      }
      return PrintedOcrParser.parsePages(pages);
    } finally {
      try {
        await recognizer?.close();
      } finally {
        try {
          if (work != null && await work.exists()) await work.delete(recursive: true);
        } finally {
          await _cleanup(path);
        }
      }
    }
  }
}
