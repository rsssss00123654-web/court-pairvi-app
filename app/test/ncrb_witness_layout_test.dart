import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/person_details.dart';
import 'package:court_pairvi_register/utils/legal_alias_parser.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';

void main() {
  // Synthetic identities only. These fixtures preserve the layout failure
  // shape without placing any photographed case records in the repository.
  const heading = '13. Particulars of witnesses to be examined';
  const header =
      'S. No. (क्र. सं.) | Name Mob No (नाम) | '
      'Relative’s Name (रिश्तेदार का नाम) | Present Address (वर्तमान पता) | '
      'Type of evidence (साक्ष्य का प्रकार)';
  const first =
      '1 | राम कुमार PNO 123456789 9000000001 | '
      'पिता का नाम: मोहन लाल | ग्राम रामपुर थाना उदाहरणपुर जनपद उदाहरण | '
      'तथ्य साक्षी';

  test(
    'standalone witness sheet keeps the complete row without a form marker',
    () {
      final draft = PrintedOcrParser.parse('$heading\n$header\n$first');
      final person = draft.candidates.singleWhere((row) => row.isPerson);
      expect(person.value, 'राम कुमार');
      expect(person.identity?.relativeName, 'मोहन लाल');
      expect(person.identity?.relationship, 'पिता');
      expect(
        person.identity?.residence,
        'ग्राम रामपुर थाना उदाहरणपुर जनपद उदाहरण',
      );
      expect(person.phone, '9000000001');
      expect(person.pno, '123456789');
      expect(person.rawLine, first);
      expect(person.line, 3);
      expect(person.sourceType, isEmpty);
    },
  );

  test('wrapped bilingual headings retain the same column boundaries', () {
    final draft = PrintedOcrParser.parse(
      '13. Particulars of witnesses to be\nexamined\n'
      'S.No. | Name | Relative’s | Date/Year of | Occupation | Address | Type of\n'
      '(क्र.सं.) | Mob No | Name | birth | (व्यवसाय) | (पता) | evidence\n'
      '(1) | (2) | (3) | (4) | (5) | (6) | (7)\n'
      '1 | राम कुमार | पिता: मोहन लाल | 1980 | किसान | '
      'ग्राम एक जिला उदाहरण | तथ्य\n'
      '2 | सीता देवी | पति: हरि प्रसाद | 1985 | किसान | '
      'ग्राम दो जिला उदाहरण | तथ्य',
    );
    final people = draft.candidates.where((row) => row.isPerson).toList();
    expect(people.map((row) => row.value), ['राम कुमार', 'सीता देवी']);
    expect(people.first.identity?.relativeName, 'मोहन लाल');
    expect(people.last.identity?.relativeName, 'हरि प्रसाद');
    expect(people.last.identity?.residence, 'ग्राम दो जिला उदाहरण');
    expect(people.first.line, 6);
    expect(draft.unresolvedPersonRows, 0);
  });

  test(
    'explicit user hint requires a schema and does not assert charge sheet',
    () {
      final text = '$header\n$first';
      expect(PrintedOcrParser.parse(text).candidates, isEmpty);
      final hinted = PrintedOcrParser.parse(
        text,
        hint: OcrDocumentHint.witnessList,
      );
      final person = hinted.candidates.singleWhere((row) => row.isPerson);
      expect(person.key, 'witness');
      expect(person.sourceType, isEmpty);
      expect(
        PrintedOcrParser.parse(
          'राम कुमार\nमोहन लाल\nग्राम रामपुर',
          hint: OcrDocumentHint.witnessList,
        ).candidates,
        isEmpty,
      );
    },
  );

  test('explicit opposite section overrides a cropped-page user hint', () {
    final draft = PrintedOcrParser.parse(
      'Particulars of accused persons\n$header\n$first',
      hint: OcrDocumentHint.witnessList,
    );
    expect(draft.candidates.singleWhere((row) => row.isPerson).key, 'accused');
  });

  test('excluded section ends table context even with a user hint', () {
    final draft = PrintedOcrParser.parse(
      '$header\n$first\nParticulars of accused persons not charge sheeted\n'
      '$header\n2 | श्याम लाल | पिता: हरि लाल | ग्राम दो | तथ्य',
      hint: OcrDocumentHint.witnessList,
    );
    expect(
      draft.candidates.where((row) => row.isPerson).map((row) => row.value),
      ['राम कुमार'],
    );
  });

  test(
    'extra OCR spaces cannot turn an excluded section into accused rows',
    () {
      final draft = PrintedOcrParser.parse(
        '$header\n$first\n'
        '11. Particulars  of accused persons not charge sheeted\n'
        '$header\n2 | श्याम लाल | पिता: हरि लाल | ग्राम दो | तथ्य',
        hint: OcrDocumentHint.witnessList,
      );
      expect(
        draft.candidates.where((row) => row.isPerson).map((row) => row.value),
        ['राम कुमार'],
      );
    },
  );

  test('exclusion words inside an address do not end the table', () {
    final draft = PrintedOcrParser.parse(
      '$heading\n$header\n'
      '1 | राम कुमार | पिता: मोहन लाल | ग्राम not charge sheeted रोड | तथ्य\n'
      '2 | श्याम लाल | पिता: हरि लाल | ग्राम दो | तथ्य',
    );
    final people = draft.candidates.where((row) => row.isPerson).toList();
    expect(people.map((row) => row.value), ['राम कुमार', 'श्याम लाल']);
    expect(people.first.identity?.residence, 'ग्राम not charge sheeted रोड');
  });

  test(
    'missing cells stay empty and do not borrow the next person details',
    () {
      final draft = PrintedOcrParser.parse(
        '$heading\n$header\n'
        '1 | राम कुमार | | | तथ्य\n'
        '2 | श्याम लाल | पिता: मोहन लाल | ग्राम दो | तथ्य',
      );
      final people = draft.candidates.where((row) => row.isPerson).toList();
      expect(people.length, 2);
      expect(people.first.identity?.relativeName, isNull);
      expect(people.first.identity?.residence, isNull);
      expect(people.last.identity?.relativeName, 'मोहन लाल');
      expect(people.last.identity?.residence, 'ग्राम दो');
    },
  );

  test(
    'empty father cell creates no dangling relationship in editable text',
    () {
      final draft = PrintedOcrParser.parse(
        '$heading\nS.No. | Name | Father Name | Address\n'
        '1 | राम कुमार | | निवासी ग्राम एक',
      );
      final person = draft.candidates.singleWhere((row) => row.isPerson);
      final identity = person.identity!;
      expect(identity.relativeName, isNull);
      expect(identity.relationship, isNull);
      final text = PersonDetails(
        relationship: identity.relationship ?? '',
        relativeName: identity.relativeName ?? '',
        residence: identity.residence ?? '',
      ).combined(person.value);
      expect(text, 'राम कुमार निवासी ग्राम एक');
      expect(LegalAliasParser.parse(text)?.residence, 'ग्राम एक');
    },
  );

  test('unattached person-address line cannot become case police station', () {
    final draft = PrintedOcrParser.parse(
      '$heading\n$header\n$first\nथाना: व्यक्ति का थाना',
    );
    expect(draft.candidates.where((row) => row.key == 'thana'), isEmpty);
  });

  test(
    'one damaged row cannot shift values or discard later complete rows',
    () {
      final draft = PrintedOcrParser.parse(
        '$heading\n$header\n$first\n'
        '2 | क्षतिग्रस्त पंक्ति | ग्राम दो\n'
        '3 | श्याम लाल | पिता: हरि लाल | ग्राम तीन | तथ्य',
      );
      final people = draft.candidates.where((row) => row.isPerson).toList();
      expect(people.map((row) => row.value), ['राम कुमार', 'श्याम लाल']);
      expect(people.last.identity?.relativeName, 'हरि लाल');
      expect(people.last.identity?.residence, 'ग्राम तीन');
      expect(draft.unresolvedPersonRows, 1);
    },
  );

  test('separate mobile header cannot act as a missing name header', () {
    final noName = PrintedOcrParser.parse(
      '$heading\nS.No. | Mob No | Father Name | Address\n'
      '1 | 9000000001 | मोहन लाल | ग्राम एक',
    );
    expect(noName.candidates.where((row) => row.isPerson), isEmpty);
    final withName = PrintedOcrParser.parse(
      '$heading\nS.No. | Name | Mob No | Father Name | Address\n'
      '1 | राम कुमार | ९००००००००१ | मोहन लाल | ग्राम एक',
    );
    final person = withName.candidates.singleWhere((row) => row.isPerson);
    expect(person.value, 'राम कुमार');
    expect(person.phone, '9000000001');
    expect(person.identity?.relationship, 'पिता');
  });

  test('changed unknown header invalidates the previous column mapping', () {
    final draft = PrintedOcrParser.parse(
      '$heading\n$header\n$first\n'
      'S.No. | Unknown | Address | Name | Unknown field\n'
      '2 | श्याम लाल | ग्राम दो | हरि लाल | तथ्य',
    );
    expect(
      draft.candidates.where((row) => row.isPerson).map((row) => row.value),
      ['राम कुमार'],
    );
  });

  test('numbered witness 14 remains a row rather than a report section', () {
    final draft = PrintedOcrParser.parse(
      '$heading\n$header\n'
      '13. | राम कुमार | पिता: मोहन लाल | ग्राम एक | तथ्य\n'
      '14. | श्याम लाल | पिता: हरि लाल | ग्राम दो | तथ्य',
    );
    expect(draft.candidates.where((row) => row.isPerson).length, 2);
  });

  test('generic and NCRB parsers cannot duplicate one source row', () {
    for (final parse in [
      (String text) => PrintedOcrParser.parse(text),
      (String text) => PrintedOcrParser.parsePages([text]),
    ]) {
      final draft = parse(
        'साक्षीगण:\nक्रमांक | नाम | पिता का नाम | पता\n'
        '1 | राम कुमार | मोहन लाल | ग्राम एक\n'
        '2 | राम कुमार | हरि लाल | ग्राम दो',
      );
      final people = draft.candidates.where((row) => row.isPerson).toList();
      expect(people.length, 2);
      expect(people.map((row) => row.identity?.relativeName), [
        'मोहन लाल',
        'हरि लाल',
      ]);
    }
  });

  test('same name on a separate source row must not be deduplicated', () {
    final draft = PrintedOcrParser.parse(
      'साक्षीगण:\n1. राम कुमार\n$heading\n$header\n$first',
    );
    expect(draft.candidates.where((row) => row.isPerson).length, 2);
  });

  test('explicit closure report never supersedes FIR values', () {
    final draft = PrintedOcrParser.parsePages([
      'I.I.F.-I\nP.S.: उदाहरणपुर\nFIR No.: 123\nYear: 2024\n'
          'S.No. | Acts | Sections\n1 | IPC | 379',
      'I.I.F.-V\nFINAL FORM/REPORT\nReport type: Closure report\n'
          'P.S.: उदाहरणपुर\nFIR No.: 123\nYear: 2024\n'
          'S.No. | Acts | Sections\n1 | IPC | 380',
    ]);
    expect(draft.candidates.any((row) => row.superseded), isFalse);
    expect(
      draft.candidates
          .where((row) => row.page == 2)
          .any((row) => row.sourceType == 'charge_sheet'),
      isFalse,
    );
  });

  test('husband and father survive the editable full-identity round trip', () {
    for (final relationship in ['पिता', 'पति']) {
      final details = PersonDetails(
        relationship: relationship,
        relativeName: 'हरि प्रसाद',
        residence: 'ग्राम रामपुर',
        policeStation: 'उदाहरणपुर',
        district: 'उदाहरण',
      );
      final identity = LegalAliasParser.parse(details.combined('सीता देवी'))!;
      expect(identity.name, 'सीता देवी');
      expect(identity.relationship, relationship);
      expect(identity.relativeName, 'हरि प्रसाद');
      expect(identity.residence, 'ग्राम रामपुर');
      expect(identity.policeStation, 'उदाहरणपुर');
      expect(identity.district, 'उदाहरण');
    }
  });

  test('known police rank abbreviation is preserved without allowing badge numbers', () {
    for (final rank in ['उ०नि०', 'उ0नि0', 'उ० नि०', 'हे०का०', 'का०', 'नि०']) {
      final draft = PrintedOcrParser.parse(
        '$heading\n$header\n'
        '1 | $rank राम कुमार ९००००००००१ | पिता: हरि लाल | ग्राम एक | तथ्य',
      );
      final person = draft.candidates.singleWhere((row) => row.isPerson);
      expect(person.value, '$rank राम कुमार');
      expect(person.phone, '9000000001');
      expect(
        LegalAliasParser.parse('${person.value} पिता हरि लाल')?.name,
        '$rank राम कुमार',
      );
    }
    for (final invalid in ['उ०नि० 12345', 'राम 12345', 'का० राम 123']) {
      final draft = PrintedOcrParser.parse(
        '$heading\n$header\n1 | $invalid | पिता: हरि लाल | ग्राम एक | तथ्य',
      );
      expect(draft.candidates.where((row) => row.isPerson), isEmpty);
    }
  });
}
