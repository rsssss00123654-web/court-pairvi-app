import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/cloud_vision_ocr.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('request contains only document OCR and selected image', () {
    final body = CloudVisionOcr.requestBody(Uint8List.fromList([1, 2, 3]));
    expect(body, {'requests': [{'image': {'content': 'AQID'},
      'features': [{'type': 'DOCUMENT_TEXT_DETECTION'}]}]});
    expect(CloudVisionOcr.endpoint.host, 'vision.googleapis.com');
    expect(CloudVisionOcr.endpoint.hasQuery, isFalse);
    expect(() => CloudVisionOcr.requestBody(Uint8List(0)), throwsA(isA<CloudOcrException>()));
  });
  test('response preserves text and reconstructs positioned words', () {
    final result = CloudVisionOcr.decodeResponse({'responses': [
      {'fullTextAnnotation': {'text': 'राम', 'pages': [
        {'width': 100, 'height': 100, 'blocks': [
          {'paragraphs': [{'words': [
            {'symbols': [{'text': 'रा'}, {'text': 'म'}],
             'boundingBox': {'vertices': [{}, {'x': 20}, {'x': 20, 'y': 10}, {'y': 10}]}}
          ]}]}
        ]}
      ]}}
    ]});
    expect(result.rawText, 'राम');
    expect(result.layout.text, contains('राम'));
    expect(result.width, 100);
  });
  test('malformed geometry preserves valid OCR text without guessed regions', () {
    final result = CloudVisionOcr.decodeResponse({'responses': [
      {'fullTextAnnotation': {'text': 'मूल पाठ', 'pages': [
        {'width': 'invalid', 'height': 100},
      ]}},
    ]});
    expect(result.rawText, 'मूल पाठ');
    expect(result.layout.text, 'मूल पाठ');
    expect(result.layout.lines, isEmpty);
  });
  test('API errors and invalid response are not treated as empty success', () {
    expect(() => CloudVisionOcr.decodeResponse({'responses': [{'error': {'code': 7, 'message': 'secret'}}]}),
      throwsA(isA<CloudOcrException>()));
    expect(() => CloudVisionOcr.decodeResponse({}), throwsA(isA<CloudOcrException>()));
    expect(CloudVisionOcr.decodeResponse({'responses': [{}]}).rawText, isEmpty);
  });
  test('cancelled scan cannot start remote request', () async {
    final scan = CloudOcrSession(
      apiKey: 'synthetic_test_key_not_real', isCancelled: () => true);
    await expectLater(scan.recognize(Uint8List.fromList([1])), throwsA(isA<OcrScanCancelled>()));
  });
}
