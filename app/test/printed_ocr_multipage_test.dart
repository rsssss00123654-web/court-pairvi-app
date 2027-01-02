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
  test('imports 60 ordered rows over three explicitly continued pages', () {
    String rows(int first) => List.generate(20, (index) {
      final serial = first + index;
      final a = String.fromCharCode(65 + (serial - 1) ~/ 26);
      final b = String.fromCharCode(65 + (serial - 1) % 26);
      return '$serial. व्यक्ति $a$b';
    }).join('\n');
    final draft = PrintedOcrParser.parsePages([
      'साक्षीगण:\n${rows(1)}',
      'जारी:\n${rows(21)}',
      'Witness list continued:\n${rows(41)}',
    ]);
    final people = draft.candidates.where((row) => row.isPerson).toList();
    expect(people.length, 60);
    expect(people[20].page, 2);
    expect(people[20].line, 2);
    expect(people[20].rawLine, '21. व्यक्ति AU');
    expect(people.map((row) => row.value).toSet().length, 60);
    expect(people.last.page, 3);
    expect(people.last.line, 21);
    expect(draft.unresolvedPersonRows, 0);
  });

  test('ignores wrong types and gaps in continued numbering', () {
    for (final next in [
      'Accused list continued\n2. मोहन लाल',
      'जारी\n3. मोहन लाल',
    ]) {
      final draft = PrintedOcrParser.parsePages([
        'साक्षीगण:\n1. राम कुमार',
        next,
      ]);
      expect(draft.candidates.where((row) => row.isPerson).length, 1);
    }
  });

  test('indented explicit address remains on the correct row', () {
    final draft = PrintedOcrParser.parse(
      'साक्षीगण:\n१. राम कुमार\n  निवासी ग्राम रामपुर\n२. मोहन लाल\n३. 12345',
    );
    expect(draft.candidates.length, 2);
    expect(draft.candidates.first.identity?.residence, 'ग्राम रामपुर');
    expect(draft.candidates.first.rawLine, contains('निवासी ग्राम रामपुर'));
    expect(draft.candidates.last.identity, isNull);
    expect(draft.candidates.last.line, 4);
    expect(draft.unresolvedPersonRows, 1);
  });

  test('repeated photo input differs from pages in the same PDF', () {
    final parsed = PrintedOcrParser.parsePages([
      'FIR No: 12/2026',
      'FIR No: 13/2026',
    ]);
    expect(
      parsed.withSourceDocuments(['same', 'same']).repeatedPhotoDocuments,
      isEmpty,
    );
    expect(
      parsed.withSourceDocuments([
        'same',
        'same',
      ], fromPhotos: true).repeatedPhotoDocuments,
      {'same'},
    );
  });

  test('same serial and labeled continuation keeps both source pages', () {
    final draft = PrintedOcrParser.parsePages([
      'साक्षीगण:\n1. राम कुमार',
      'जारी:\n1. निवासी ग्राम रामपुर\n2. मोहन लाल',
    ]);
    expect(draft.candidates.map((item) => item.value), [
      'राम कुमार',
      'मोहन लाल',
    ]);
    final first = draft.candidates.first;
    expect(first.identity?.residence, 'ग्राम रामपुर');
    expect(
      (first.page, first.line, first.continuedPage, first.continuedLine),
      (1, 2, 2, 2),
    );
    expect(draft.candidates.last.line, 3);
  });

  test('nonconsecutive physical pages cannot continue a witness row', () {
    final pages = [
      'साक्षीगण:\n1. राम कुमार',
      'जारी:\n1. निवासी ग्राम रामपुर\n2. मोहन लाल',
    ];
    final draft = PrintedOcrParser.parsePages(pages, sourcePageNumbers: [21, 23]);
    final first = draft.candidates.firstWhere((c) => c.value == 'राम कुमार');
    expect(first.continuedPage, isNull);
    expect(first.identity?.residence, isNot('ग्राम रामपुर'));
    final alternatives = PrintedOcrParser.parseAlternatives(
      [[pages.first], [pages.last, pages.last]],
      sourcePageNumbers: [21, 23],
    );
    expect(alternatives.candidates.where((c) => c.value == 'राम कुमार')
        .every((c) => c.continuedPage == null), isTrue);
    expect(alternatives.originalPageNumber(2), 23);
  });

  test('page and text limits fail instead of truncating', () {
    expect(() => PrintedOcrParser.parsePages([]), throwsArgumentError);
    expect(
      () => PrintedOcrParser.parsePages(List.filled(21, '')),
      throwsArgumentError,
    );
    expect(
      () => PrintedOcrParser.parsePages([List.filled(200001, 'x').join()]),
      throwsArgumentError,
    );
  });
}
