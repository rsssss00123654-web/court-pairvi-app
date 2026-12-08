import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'constants.dart';

class OcrExtractResult {
  final String? mukadmaNo;
  final String? crimeNo;
  final int? year;
  final String? sections;
  final String? parties;
  final String? courtName;
  final String rawText;

  const OcrExtractResult({
    this.mukadmaNo,
    this.crimeNo,
    this.year,
    this.sections,
    this.parties,
    this.courtName,
    required this.rawText,
  });
}

class OcrHelper {
  static final ImagePicker _picker = ImagePicker();

  static Future<OcrExtractResult?> scanImage(ImageSource source) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return null;

    final inputImage = InputImage.fromFilePath(picked.path);
    final recognizer = TextRecognizer(script: TextRecognitionScript.devanagiri);
    try {
      final recognized = await recognizer.processImage(inputImage);
      return parseText(recognized.text);
    } finally {
      await recognizer.close();
    }
  }

  static String _normalizeDevanagariDigits(String value) {
    return value.replaceAllMapped(
      RegExp(r'[०-९]'),
      (match) => String.fromCharCode(
        match.group(0)!.codeUnitAt(0) - 0x0966 + 0x30,
      ),
    );
  }

  static OcrExtractResult parseText(String text) {
    // ML Kit can return Hindi numerals depending on the source document.
    // Normalize only for extraction; preserve the original recognized text.
    final searchableText = _normalizeDevanagariDigits(text);
    final mukMatch = RegExp(
      r'(?:मुकदमा\s*(?:सं\.?|संख्या)|case\s*no\.?)\s*[:\-]?\s*([0-9]+\s*\/\s*\d{2,4}|\d+)',
      caseSensitive: false,
    ).firstMatch(searchableText);

    final crimeMatch = RegExp(
      r'(?:अपराध\s*(?:सं\.?|संख्या)|मु\.?अ\.?सं\.?|crime\s*no\.?|fir\s*no\.?)\s*[:\-]?\s*([0-9]+\s*\/\s*\d{2,4}|\d+)',
      caseSensitive: false,
    ).firstMatch(searchableText);

    final crimeText = crimeMatch?.group(1)?.replaceAll(RegExp(r'\s+'), '');
    final yearFromCrime = crimeText != null
        ? RegExp(r'(20\d{2}|19\d{2})').firstMatch(crimeText)?.group(1)
        : null;
    final yearAny = RegExp(r'(?:वर्ष|year)\s*[:\-]?\s*(20\d{2}|19\d{2})', caseSensitive: false)
            .firstMatch(searchableText)
            ?.group(1) ??
        RegExp(r'\b(20\d{2})\b').firstMatch(searchableText)?.group(1);

    final secMatch = RegExp(
      r'(?:धारा(?:एँ|एं)?|u\/s|sections?)\s*[:\-]?\s*([^\n;।]+)',
      caseSensitive: false,
    ).firstMatch(searchableText);

    final partyMatch = RegExp(
      r'(राज्य\s+बनाम\s+[^\n,।]+|state\s+vs\.?\s+[^\n,।]+)',
      caseSensitive: false,
    ).firstMatch(searchableText);

    String? matchedCourt;
    final upper = searchableText.toUpperCase();
    for (final court in AppConstants.courts) {
      if (court != 'अन्य' && upper.contains(court.toUpperCase())) {
        matchedCourt = court;
        break;
      }
    }

    return OcrExtractResult(
      mukadmaNo: mukMatch?.group(1)?.replaceAll(RegExp(r'\s+'), ''),
      crimeNo: crimeText,
      year: int.tryParse(yearFromCrime ?? yearAny ?? ''),
      sections: secMatch?.group(1)?.trim(),
      parties: partyMatch?.group(1)?.trim(),
      courtName: matchedCourt,
      rawText: text,
    );
  }
}
