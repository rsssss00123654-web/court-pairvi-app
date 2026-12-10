import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('cross-page conflicts retain page and line evidence', () {
    final draft = PrintedOcrParser.parsePages([
      'FIR No: 12/2026\nथाना: मथुरा',
      'FIR No: 13/2026\nअग्रिम तिथि: 20/12/2026',
    ]);
    final ids = draft.candidates.where((c) => c.key == 'crime_no').toList();
    expect(draft.pageCount, 2);
    expect(draft.hasConflict('crime_no'), isTrue);
    expect(ids.map((c) => c.page), [1, 2]);
    expect(ids.map((c) => c.line), [1, 1]);
    expect(draft.rawText, contains('पृष्ठ 2'));
  });
  test('no unproved cross-page role continuation or identity merging', () {
    final draft = PrintedOcrParser.parsePages([
      'साक्षीगण:\n1. राम कुमार',
      '2. मोहन लाल',
      'साक्षीगण:\n1. राम कुमार',
    ]);
    final names = draft.candidates.where((c) => c.isPerson).toList();
    expect(names.map((c) => c.value), ['राम कुमार', 'राम कुमार']);
    expect(names.map((c) => c.page), [1, 3]);
  });
  test('page and text limits fail instead of truncating', () {
    expect(() => PrintedOcrParser.parsePages([]), throwsArgumentError);
    expect(() => PrintedOcrParser.parsePages(List.filled(21, '')), throwsArgumentError);
    expect(() => PrintedOcrParser.parsePages([List.filled(200001, 'x').join()]), throwsArgumentError);
  });
}
