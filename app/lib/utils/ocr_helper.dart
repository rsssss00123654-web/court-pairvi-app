import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'printed_ocr_parser.dart';

class OcrHelper {
  static final ImagePicker _picker = ImagePicker();
  static Future<OcrDraft?> scanImage(ImageSource source) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return null;
    TextRecognizer? recognizer;
    try {
      recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
      final recognized = await recognizer.processImage(InputImage.fromFilePath(picked.path));
      return PrintedOcrParser.parse(recognized.text);
    } finally {
      try {
        await recognizer?.close();
      } finally {
        // Delete only picker copies in the application's temporary directory.
        try {
          final root = await (await getTemporaryDirectory()).resolveSymbolicLinks();
          final file = File(picked.path);
          if (await file.exists() && p.isWithin(root, await file.resolveSymbolicLinks())) {
            await file.delete();
          }
        } catch (_) {
          // Best effort; do not disclose sensitive paths.
        }
      }
    }
  }
}
