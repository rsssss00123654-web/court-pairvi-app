import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/legal_alias_parser.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  test('missing PNO never adds an empty identifier to a name', () {
    expect(LegalAliasParser.withPno('राम', null), 'राम');
    expect(LegalAliasParser.withPno('राम', ''), 'राम');
    expect(LegalAliasParser.withPno('राम', '  '), 'राम');
    expect(LegalAliasParser.withPno('राम', ' 123456 '), 'राम PNO 123456');
  });
  test('explicit mother identity survives combined-name form editing', () {
    final person = LegalAliasParser.parse('सीता माता कमला निवासी रामनगर')!;
    expect(person.name, 'सीता');
    expect(person.relationship, 'माता');
    expect(person.relativeName, 'कमला');
    expect(person.residence, 'रामनगर');
  });
  test('Hindi and mixed abbreviations have the same explicit meaning', () {
    for (final text in [
      'राम मिलन पुत्र सीताराम निवासी रामनगर थाना रामनगर बाराबंकी',
      'राम मिलन S/O सीताराम R/O रामनगर P/S रामनगर BBK',
      'राम मिलन s/o सीताराम नि० रामनगर ps रामनगर bbk',
    ]) {
      final p = LegalAliasParser.parse(text)!;
      expect(p.name, 'राम मिलन');
      expect(p.relationship, 'पुत्र');
      expect(p.relativeName, 'सीताराम');
      expect(p.residence, 'रामनगर');
      expect(p.policeStation, 'रामनगर');
      expect(p.district, 'बाराबंकी');
    }
  });
  test('daughter and wife aliases do not fabricate residence', () {
    final d = LegalAliasParser.parse('सीता D/O रामसागर')!;
    expect(d.relationship, 'पुत्री');
    expect(d.relativeName, 'रामसागर');
    expect(d.residence, isNull);
    expect(d.district, isNull);
    expect(LegalAliasParser.parse('कृष्णा W/O राहुल')!.relationship, 'पत्नी');
  });
  test('missing values and conflicting relationships are rejected', () {
    expect(LegalAliasParser.parse('राम पुत्र मोहन निवासी'), isNull);
    expect(LegalAliasParser.parse('राम S/O मोहन D/O सोहन'), isNull);
    expect(LegalAliasParser.parse('BBK Kumar'), isNull);
  });
  test('person metadata stays bound to row and page, never to case', () {
    final draft = PrintedOcrParser.parsePages([
      'साक्षीगण:\n1. राम मिलन S/O सीताराम R/O रामनगर P/S रामनगर BBK',
      'अभियुक्त: कृष्णा W/O राहुल',
    ]);
    expect(draft.candidates.length, 2);
    expect(draft.candidates.first.value, 'राम मिलन');
    expect(draft.candidates.first.identity!.district, 'बाराबंकी');
    expect(draft.candidates.last.key, 'accused');
    expect(draft.candidates.last.identity!.relationship, 'पत्नी');
    expect(draft.candidates.last.page, 2);
    expect(draft.candidates.where((c) => c.key == 'thana'), isEmpty);
  });
  test('explicit case label PS and district alias mapped separately', () {
    final draft = PrintedOcrParser.parse('PS: रामनगर\nजनपद: BBK');
    expect(draft.candidates.first.key, 'thana');
    expect(draft.candidates.last.value, 'बाराबंकी');
  });
}
