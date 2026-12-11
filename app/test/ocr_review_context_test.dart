import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fir =
      'I.I.F.-I\nP.S.: उदाहरणपुर\nFIR No.: 123\nYear: 2024\n'
      'S.No. | Acts | Sections\n1 | IPC | 379';
  const charge =
      'I.I.F.-V\nFINAL FORM/REPORT\nP.S.: उदाहरणपुर\n'
      'FIR No.: 123\nYear: 2024\nS.No. | Acts | Sections\n1 | IPC | 380';

  test('alternative FIR fields retain matching charge sheet precedence', () {
    final draft = PrintedOcrParser.parseAlternatives([
      [fir, fir.replaceFirst('379', '378')],
      [charge],
    ]);
    final old = draft.candidates.singleWhere((c) => c.value == '378 (IPC)');
    expect(old.alternative, isTrue);
    expect(old.superseded, isTrue);
    expect(old.page, 1);
    expect(old.rawLine, '1 | IPC | 378');
    expect(old.line, greaterThan(fir.split('\n').length));
    expect(
      draft.candidates.firstWhere((c) => c.key == 'sections').value,
      '380 (IPC)',
    );
  });

  test(
    'unidentified third document cannot inherit another case precedence',
    () {
      final draft = PrintedOcrParser.parsePages([
        fir,
        charge,
        'I.I.F.-I\nS.No. | Acts | Sections\n1 | IPC | 420',
      ]);
      final third = draft.candidates.singleWhere((c) => c.value == '420 (IPC)');
      expect(third.superseded, isFalse);
      expect(third.page, 3);
    },
  );

  test(
    'charge sheet identity recovered by another pass updates FIR priority',
    () {
      final draft = PrintedOcrParser.parseAlternatives([
        [fir],
        ['I.I.F.-V\nS.No. | Acts | Sections\n1 | IPC | 380', charge],
      ]);
      expect(
        draft.candidates.singleWhere((c) => c.value == '379 (IPC)').superseded,
        isTrue,
      );
      expect(
        draft.candidates.firstWhere((c) => c.key == 'sections').value,
        '380 (IPC)',
      );
    },
  );

  test('conflicting alternative case numbers prevent automatic precedence', () {
    final draft = PrintedOcrParser.parseAlternatives([
      [fir, fir.replaceFirst('123', '124')],
      [charge],
    ]);
    expect(draft.candidates.any((c) => c.superseded), isFalse);
  });

  test('empty scan page markers do not count as recognized document text', () {
    expect(PrintedOcrParser.parsePages(['', '   ']).hasRecognizedText, isFalse);
    expect(
      PrintedOcrParser.parseAlternatives([
        ['', '  '],
      ]).hasRecognizedText,
      isFalse,
    );
    final unmapped = PrintedOcrParser.parseAlternatives([
      ['Name Address'],
    ]);
    expect(unmapped.candidates, isEmpty);
    expect(unmapped.hasRecognizedText, isTrue);
  });

  test('empty alternatives and total text over limit fail explicitly', () {
    expect(() => PrintedOcrParser.parseAlternatives([[]]), throwsArgumentError);
    expect(
      () => PrintedOcrParser.parseAlternatives([
        [List.filled(110000, 'x').join(), List.filled(110000, 'y').join()],
      ]),
      throwsArgumentError,
    );
  });
}
