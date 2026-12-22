import '../utils/pdf_ocr_document.dart';
import '../utils/printed_ocr_parser.dart';
import 'cloud_vision_ocr.dart';
import 'local_ocr.dart';

/// A common error policy for the two OCR form workflows. Unknown exceptions
/// never reveal paths, requests, credentials or source text to the UI.
abstract final class OcrWorkflowError {
  static String? message(Object error, {
    required String fallback,
    String? cancelledMessage,
  }) => switch (error) {
    OcrScanCancelled() => cancelledMessage,
    LocalOcrException(:final message) => message,
    CloudOcrException(:final message) => message,
    PdfOcrException(:final message) => message,
    _ => fallback,
  };
}
