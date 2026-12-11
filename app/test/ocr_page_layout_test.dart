import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/ocr_page_layout.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

OcrTextBox box(
  String text,
  double x,
  double y,
  double width, {
  double height = 10,
}) => OcrTextBox(text, x, y, x + width, y + height);

List<OcrTextBox> table({bool heading = true, bool chrome = true}) => [
  if (heading) box('13. Particulars of witnesses to be examined', 10, 10, 500),
  // Deliberately column-major: this is the order separate ML Kit blocks may
  // arrive in. Reading-order reconstruction must use their positions.
  box('S.No.', 10, 40, 35),
  box('(क्र.सं.)', 10, 54, 45),
  box('1', 10, 90, 8),
  box('2', 10, 145, 8),
  box('Name', 90, 40, 50),
  box('Mob No', 90, 54, 60),
  box('राम कुमार', 75, 90, 90),
  box('PNO 123456789', 75, 104, 115),
  box('9000000001', 75, 118, 100),
  box('राम कुमार', 75, 145, 90),
  box('Relative’s', 245, 40, 80),
  box('Name', 245, 54, 45),
  box('पिता: मोहन लाल', 230, 90, 130),
  // The second father cell is intentionally empty.
  box('Present', 460, 40, 65),
  box('Address', 455, 54, 70),
  box('ग्राम रामपुर', 420, 90, 110),
  box('थाना उदाहरणपुर', 420, 104, 135),
  box('जनपद उदाहरण', 420, 118, 120),
  box('ग्राम श्यामपुर', 420, 145, 125),
  box('Type of', 740, 40, 60),
  box('evidence', 740, 54, 75),
  box('तथ्य साक्षी', 700, 90, 95),
  box('तथ्य साक्षी', 700, 145, 95),
  if (chrome) ...[
    box('Note', 20, 172, 35),
    box('Share', 200, 172, 50),
    box('More', 400, 172, 45),
  ],
];

void main() {
  test(
    'column-major boxes reconstruct two full witnesses with correct details',
    () {
      final layout = OcrPageLayout.reconstruct(table());
      final draft = PrintedOcrParser.parse(layout.text);
      final people = draft.candidates.where((item) => item.isPerson).toList();
      expect(people.length, 2, reason: layout.text);
      expect(people.map((item) => item.value), ['राम कुमार', 'राम कुमार']);
      expect(people.first.identity?.relativeName, 'मोहन लाल');
      expect(people.first.identity?.relationship, 'पिता');
      expect(
        people.first.identity?.residence,
        'ग्राम रामपुर थाना उदाहरणपुर जनपद उदाहरण',
      );
      expect(people.first.pno, '123456789');
      expect(people.first.phone, '9000000001');
      expect(people.last.identity?.relativeName, isNull);
      expect(people.last.identity?.residence, 'ग्राम श्यामपुर');
      expect(people.last.phone, isNull);
      expect(people.last.pno, isNull);
      expect(draft.unresolvedPersonRows, 0);
    },
  );

  test(
    'same row evidence has one region spanning all of its wrapped cells',
    () {
      final layout = OcrPageLayout.reconstruct(table());
      final draft = PrintedOcrParser.parse(layout.text);
      final people = draft.candidates.where((item) => item.isPerson).toList();
      final region =
          layout.lines[OcrPagePreview.lineKey(people.first.rawLine)]!;
      expect(region.top, 90);
      expect(region.bottom, 128);
      expect(region.left, 10);
      expect(region.right, 795);
      expect(
        layout.lines[OcrPagePreview.lineKey(people.last.rawLine)]?.top,
        145,
      );
      expect(people.first.line, isNot(people.last.line));
    },
  );

  test('missing document heading requires explicit selected role', () {
    final layout = OcrPageLayout.reconstruct(table(heading: false));
    expect(PrintedOcrParser.parse(layout.text).candidates, isEmpty);
    final hinted = PrintedOcrParser.parse(
      layout.text,
      hint: OcrDocumentHint.witnessList,
    );
    final people = hinted.candidates.where((item) => item.isPerson).toList();
    expect(people.length, 2);
    expect(people.every((item) => item.sourceType.isEmpty), isTrue);
  });

  test(
    'screenshot footer remains visible but outside every person source row',
    () {
      final layout = OcrPageLayout.reconstruct(table());
      expect(layout.text, contains('Share'));
      final people = PrintedOcrParser.parse(layout.text).candidates
          .where((item) => item.isPerson);
      for (final person in people) {
        expect(person.rawLine, isNot(contains('Note')));
        expect(person.rawLine, isNot(contains('Share')));
        expect(person.rawLine, isNot(contains('More')));
      }
    },
  );

  test(
    'word positions survive scrambled input rather than being zipped by block',
    () {
      final input = table();
      final forward = OcrPageLayout.reconstruct(input).text;
      final reverse = OcrPageLayout.reconstruct(input.reversed.toList()).text;
      expect(reverse, forward);
    },
  );

  test(
    'unreadable serial cannot join a later person onto the previous address',
    () {
      final input = table()
          .where((item) => !(item.top == 145 && item.text == '2'))
          .toList();
      final layout = OcrPageLayout.reconstruct(input);
      final people = PrintedOcrParser.parse(layout.text).candidates
          .where((item) => item.isPerson)
          .toList();
      expect(people.length, 1, reason: layout.text);
      expect(people.single.identity?.residence, isNot(contains('श्यामपुर')));
      expect(layout.text, contains('श्यामपुर'));
    },
  );

  test(
    'overlapping name-relative columns cannot produce an invented association',
    () {
      final input =
          table().where((item) => item.text != 'पिता: मोहन लाल').toList()
            ..add(box('पिता: मोहन लाल', 140, 90, 220));
      final layout = OcrPageLayout.reconstruct(input);
      expect(layout.text, contains('मोहन लाल'));
      final people = PrintedOcrParser.parse(layout.text).candidates
          .where((item) => item.isPerson)
          .toList();
      expect(
        people.where((item) => item.identity?.relativeName == 'मोहन लाल'),
        isEmpty,
        reason: layout.text,
      );
    },
  );

  test(
    'a small word-space in overlapping cells cannot become a column gutter',
    () {
      final layout = OcrPageLayout.reconstruct([
        box('13. Particulars of witnesses to be examined', 10, 10, 500),
        box('S.No.', 10, 40, 35),
        box('Name', 90, 40, 50),
        box('Relative’s Name', 245, 40, 100),
        box('Address', 420, 40, 80),
        box('1', 10, 70, 8),
        box('राम', 75, 70, 80),
        box('कुमार', 160, 70, 60),
        box('मोहन लाल', 200, 70, 100),
        box('ग्राम रामपुर', 420, 70, 110),
      ]);
      final people = PrintedOcrParser.parse(layout.text).candidates
          .where((item) => item.isPerson);
      expect(people, isEmpty, reason: layout.text);
      expect(layout.text, contains('राम कुमार मोहन लाल'));
    },
  );

  test('overlapping words on one baseline require manual review', () {
    final input =
        table()
            .where((item) => !(item.top == 90 && item.text == 'राम कुमार'))
            .toList()
          ..addAll([box('राम', 75, 90, 45), box('कुमार', 115, 90, 50)]);
    final layout = OcrPageLayout.reconstruct(input);
    final people = PrintedOcrParser.parse(layout.text).candidates
        .where((item) => item.isPerson)
        .toList();
    // The independently numbered second witness remains usable.
    expect(people.length, 1, reason: layout.text);
    expect(people.single.identity?.residence, 'ग्राम श्यामपुर');
    expect(layout.text, contains('मोहन लाल'));
  });

  test(
    'a tightly spaced next name with missing serial cannot merge identities',
    () {
      final input =
          table(chrome: false).where((item) => item.top < 104).toList()
            ..addAll([
              box('श्याम कुमार', 75, 114, 105),
              box('पिता: सोहन लाल', 230, 114, 130),
              box('ग्राम श्यामपुर', 420, 114, 125),
              box('तथ्य साक्षी', 700, 114, 95),
            ]);
      final layout = OcrPageLayout.reconstruct(input);
      final people = PrintedOcrParser.parse(layout.text).candidates
          .where((item) => item.isPerson);
      expect(people, isEmpty, reason: layout.text);
      expect(layout.text, contains('राम कुमार'));
      expect(layout.text, contains('श्याम कुमार'));
      expect(layout.text, contains('ग्राम रामपुर'));
      expect(layout.text, contains('ग्राम श्यामपुर'));
    },
  );

  test(
    'unlabelled wrapped name text also stays available for manual review',
    () {
      final input =
          table(chrome: false).where((item) => item.top < 104).toList()
            ..add(box('शर्मा', 75, 114, 50));
      final layout = OcrPageLayout.reconstruct(input);
      expect(
        PrintedOcrParser.parse(layout.text).candidates
            .where((item) => item.isPerson),
        isEmpty,
        reason: layout.text,
      );
      expect(layout.text, contains('शर्मा'));
    },
  );

  test('column index row beneath NCRB headings is not another witness', () {
    final input = table()
      ..addAll([
        box('(1)', 10, 70, 22),
        box('(2)', 90, 70, 22),
        box('(3)', 245, 70, 22),
        box('(4)', 460, 70, 22),
        box('(5)', 740, 70, 22),
      ]);
    final layout = OcrPageLayout.reconstruct(input);
    final people = PrintedOcrParser.parse(layout.text).candidates
        .where((item) => item.isPerson)
        .toList();
    expect(people.length, 2, reason: layout.text);
    expect(people.first.value, 'राम कुमार');
  });

  test(
    'unlabelled words do not acquire table semantics from their positions',
    () {
      final layout = OcrPageLayout.reconstruct([
        box('राम कुमार', 75, 90, 90),
        box('मोहन लाल', 230, 90, 90),
        box('ग्राम रामपुर', 420, 90, 110),
      ]);
      final draft = PrintedOcrParser.parse(
        layout.text,
        hint: OcrDocumentHint.witnessList,
      );
      expect(draft.candidates, isEmpty);
    },
  );

  test('invalid boxes use the original transcription and duplicate text has no guessed region', () {
    final fallback = OcrPageLayout.reconstruct([
      box('bad', double.nan, 10, 20),
      box('empty width', 10, 20, 0),
    ], fallback: 'original text');
    expect(fallback.text, 'original text');
    expect(fallback.lines, isEmpty);
    final repeated = OcrPageLayout.reconstruct([
      box('एक जैसा पाठ', 20, 10, 80),
      box('एक जैसा पाठ', 20, 50, 80),
    ]);
    expect(repeated.lines, isEmpty);
  });
}
