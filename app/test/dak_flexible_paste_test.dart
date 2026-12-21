import 'package:flutter_test/flutter_test.dart';

import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/utils/dak_ocr_parser.dart';

void main() {
  test('Chat-style Markdown, Hindi aliases and exact original evidence', () {
    const source = '''### **साक्षी सम्मन**
| कॉलम | प्राप्त जानकारी |
| --- | --- |
| कोर्ट का नाम | CJM 18 |
| मुकदमा नं | 12/2026 |
| एफआईआर नंबर | 11/2026 |
| साक्षी का नाम | नीलम देवी |
| पति का नाम | उदाहरण सिंह |
| पूरा पता | ग्राम नमूना, थाना उदाहरण |
| साक्षी का मोबाइल नं | 9000000000 |
| पेशी की तिथि | २५/१२/२०२६ |''';
    final result = DakIntakeService.fromText(source).single;
    expect(result.category, DakCategory.witnessSummons);
    expect(result.fields['court_name'], 'CJM 18');
    expect(result.fields['case_no'], '12/2026');
    expect(result.fields['crime_no'], '11/2026');
    expect(result.fields['next_date'], '2026-12-25');
    expect(
      result.fields['recipient_name'],
      contains('नीलम देवी पति उदाहरण सिंह'),
    );
    expect(
      result.fields['recipient_name'],
      contains('ग्राम नमूना, थाना उदाहरण'),
    );
    expect(result.fields['recipient_name'], isNot(contains('9000000000')));
    expect(result.fields['witness_phone'], '9000000000');
    expect(result.originalText, source);
    expect(
      result.evidence['next_date'],
      contains('| पेशी की तिथि | २५/१२/२०२६ |'),
    );
    expect(result.evidence.values.every(result.originalText.contains), isTrue);
  });

  test('Excel TSV ledger keeps each row and its evidence independent', () {
    const source =
        'श्रेणी\tन्यायालय\tअपराध संख्या\tआवेदक\tसाक्षी\tतारीख पेशी\n'
        'साक्षी सम्मन\tCJM 18\t31/2026\t\tनीलम देवी\t25/12/2026\n'
        'अग्रिम जमानत\tCJM 19\t32/2026\tश्याम लाल\t\t26/12/2026';
    final items = DakIntakeService.fromText(source);
    expect(items.map((r) => r.category), [
      DakCategory.witnessSummons,
      DakCategory.anticipatoryBail,
    ]);
    expect(items.first.fields['recipient_name'], 'नीलम देवी');
    expect(items.first.fields['crime_no'], '31/2026');
    expect(items.first.originalText, isNot(contains('श्याम लाल')));
    expect(items.last.fields['applicant_name'], 'श्याम लाल');
    expect(items.last.fields['crime_no'], '32/2026');
    expect(items.last.originalText, isNot(contains('नीलम देवी')));
    expect(
      items.every((r) => r.evidence.values.every(r.originalText.contains)),
      isTrue,
    );
  });

  test('witness list table under a common title remains one letter and has no shared contact', () {
    const source = '''साक्षी सम्मन
न्यायालय: CJM 18
| साक्षी | पिता | पता | साक्षी का मोबाइल नंबर |
| --- | --- | --- | --- |
| नीलम देवी | प्रथम सिंह | ग्राम पहला | 9000000000 |
| राम नाथ | मोहन लाल | ग्राम दूसरा | 9000000001 |
| गीता देवी | | | |''';
    final result = DakIntakeService.fromText(source).single;
    expect(result.fields['court_name'], 'CJM 18');
    expect(
      result.fields['recipient_name'],
      '1. नीलम देवी पिता प्रथम सिंह निवासी ग्राम पहला\n'
      '2. राम नाथ पिता मोहन लाल निवासी ग्राम दूसरा\n3. गीता देवी',
    );
    expect(result.fields['witness_phone'], isNull);
    expect(result.unmappedFields['witness_phone'], isNull);
    expect(result.originalText, contains('9000000001'));
    expect(result.warnings, isNotEmpty);
  });

  test('numbered mixed bullets and natural paragraphs retain independently scoped roles', () {
    const source = '''### साक्षी सम्मन

उपरोक्त मुकदमे में साक्ष्य अंकित कराने हेतु प्रेषित।

न्यायालय में साक्ष्य हेतु बुलाया गया है।

- अभियुक्त: अन्य व्यक्ति
1. साक्षी: नीलम देवी, पति का नाम: उदाहरण सिंह, पता: ग्राम नमूना
2. गवाह: राम नाथ, पिता: मोहन लाल, पता: दूसरा ग्राम
3. साक्षी: गीता देवी
- अगली सुनवाई की तारीख = २५/१२/२०२६
- साक्षी का मोबाइल: 9000000000''';
    final result = DakIntakeService.fromText(source).single;
    expect(result.fields['court_name'], isNull);
    expect(result.fields['accused_name'], 'अन्य व्यक्ति');
    expect(result.fields['next_date'], '2026-12-25');
    expect(
      result.fields['recipient_name'],
      '1. नीलम देवी पति उदाहरण सिंह निवासी ग्राम नमूना\n'
      '2. राम नाथ पिता मोहन लाल निवासी दूसरा ग्राम\n3. गीता देवी',
    );
    expect(result.fields['witness_phone'], isNull);
    expect(result.unmappedFields['witness_phone'], isNull);
    expect(result.originalText, source);
  });

  test(
    'a guessed witness, their metadata and ambiguous date are not autofilled',
    () {
      const source = '''साक्षी सम्मन
- साक्षी: शायद नीलम देवी
- पिता: पहला नाम
- पता: पहला ग्राम
- साक्षी का मोबाइल: 9000000000
- तारीख पेशी: 25/12/2026 या 26/12/2026
- मुकदमा संख्या: 10/2026
- साक्षी: राम नाथ
- पता: दूसरा ग्राम''';
      final result = DakIntakeService.fromText(source).single;
      expect(result.fields['recipient_name'], 'राम नाथ निवासी दूसरा ग्राम');
      expect(result.fields['case_no'], '10/2026');
      expect(result.fields['next_date'], isNull);
      expect(result.fields['father_name'], isNull);
      expect(result.fields['witness_phone'], isNull);
      expect(result.originalText, source);
      expect(result.warnings, isNotEmpty);
    },
  );

  test('applicant and opponent stay separate; 173(4) excluded fields are not recovered', () {
    const source = '''### १७३(४) BNSS प्रार्थना पत्र
| कॉलम | विवरण |
| --- | --- |
| आवेदक | नीलम देवी |
| आवेदक का पता | ग्राम पहला |
| विपक्षी | दूसरा व्यक्ति |
| विपक्षी का पता | ग्राम दूसरा |
| धारा | 506 IPC |
| मुकदमा संख्या | 113/2026 |
| अपराध संख्या | 141/2026 |''';
    final result = DakIntakeService.fromText(source).single;
    expect(result.category, DakCategory.application1734);
    expect(result.fields['applicant_name'], 'नीलम देवी निवासी ग्राम पहला');
    expect(result.fields['opponent_name'], 'दूसरा व्यक्ति निवासी ग्राम दूसरा');
    for (final key in ['sections', 'case_no', 'crime_no']) {
      expect(result.fields[key], isNull);
      expect(result.unmappedFields[key], isNull);
    }
    expect(result.originalText, source);
  });

  test(
    'mixed-role grid will not assign a generic father to accused or surety',
    () {
      const source = '''जमानतदार सत्यापन
| अभियुक्त | जमानतदार | अभियुक्त का पता | जमानतदार का पता | पिता | न्यायालय |
| --- | --- | --- | --- | --- | --- |
| पहला जन | दूसरा जन | ग्राम अ | ग्राम ब | कोई जन | CJM 18 |''';
      final result = DakIntakeService.fromText(source).single;
      expect(result.category, DakCategory.suretyVerification);
      expect(result.fields['accused_name'], 'पहला जन निवासी ग्राम अ');
      expect(result.fields['surety_name'], 'दूसरा जन निवासी ग्राम ब');
      expect(result.fields['father_name'], isNull);
      expect(result.originalText, contains('कोई जन'));
      expect(result.warnings, isNotEmpty);
      // Typed formatting must not change strict OCR table behavior.
      final ocr = DakOcrParser.parse('''साक्षी सम्मन
साक्षी | तारीख पेशी
पहला जन | 25/12/2026
दूसरा जन | 26/12/2026''');
      expect(ocr.requiresDocumentSplit, isTrue);
      expect(ocr.fields, isEmpty);
    },
  );

  test('unknown heading is Other; inapplicable information stays for manual review', () {
    const source = '''## विभागीय ज्ञापन
- न्यायालय: CJM 18
- आवेदक: नमूना
- एफआईआर नंबर: 5/2026''';
    final result = DakIntakeService.fromText(source).single;
    expect(result.category, DakCategory.other);
    expect(result.fields['subject'], 'विभागीय ज्ञापन');
    expect(result.fields['court_name'], 'CJM 18');
    expect(result.fields['applicant_name'], isNull);
    expect(result.unmappedFields['applicant_name'], 'नमूना');
    expect(result.unmappedFields['crime_no'], '5/2026');
  });
  test('generic name is accepted under explicit witness scope, never in an unrelated grid', () {
    const grid = """| नाम | पिता का नाम | पता |
| --- | --- | --- |
| राम नाथ | प्रथम जन | ग्राम पहला |
| राम नाथ | दूसरा जन | ग्राम दूसरा |""";
    final scoped = DakIntakeService.fromText(
      'साक्षी सम्मन\nन्यायालय: CJM 18\nसाक्षी\n$grid',
    ).single;
    expect(scoped.category, DakCategory.witnessSummons);
    expect(
      scoped.fields['recipient_name'],
      '1. राम नाथ पिता प्रथम जन निवासी ग्राम पहला\n'
      '2. राम नाथ पिता दूसरा जन निवासी ग्राम दूसरा',
    );
    final ambiguous = DakIntakeService.fromText(
      'साक्षी सम्मन\nसाक्षी\n${grid.replaceFirst('दूसरा जन | ग्राम दूसरा', ' | ')}',
    ).single;
    expect(ambiguous.fields['recipient_name'], isNull);
    expect(ambiguous.originalText, contains('प्रथम जन'));
    expect(ambiguous.warnings, isNotEmpty);
    final unrelated = DakIntakeService.fromText('विभागीय ज्ञापन\n$grid').single;
    expect(unrelated.category, DakCategory.other);
    expect(unrelated.fields['recipient_name'], isNull);
    expect(unrelated.originalText, contains('दूसरा जन'));
  });

  test(
    'typed paths still reject oversized input and more than 100 records',
    () {
      expect(
        () => DakIntakeService.fromText('अ' * 200001),
        throwsFormatException,
      );
      final rows = [
        'श्रेणी\tन्यायालय\tअपराध संख्या',
        for (var i = 1; i <= 101; i++) 'साक्षी सम्मन\tCJM 18\t$i/2026',
      ].join('\n');
      expect(() => DakIntakeService.fromText(rows), throwsFormatException);
    },
  );
  test(
    'a plaintiff stays in the original; it is never promoted to witness',
    () {
      const plaintiff =
          'साक्षी सम्मन\nवादी: अलग व्यक्ति\nपिता: अन्य व्यक्ति\n'
          'पता: अलग ग्राम\nसाक्षी का मोबाइल: 9000000000';
      for (final source in [
        plaintiff,
        '$plaintiff\nसाक्षी: मूल गवाह\nपता: साक्षी ग्राम',
        'साक्षी सम्मन\n| वादी | पिता | पता |\n| --- | --- | --- |\n'
            '| अलग व्यक्ति | अन्य व्यक्ति | अलग ग्राम |',
      ]) {
        final r = DakIntakeService.fromText(source).single;
        expect(
          r.fields['recipient_name'],
          source.contains('मूल गवाह') ? 'मूल गवाह निवासी साक्षी ग्राम' : isNull,
        );
        expect(r.fields['witness_phone'], isNull);
        expect(r.unmappedFields['recipient_name'], isNull);
        expect(r.unmappedFields['father_name'], isNull);
        expect(r.originalText, contains('अलग व्यक्ति'));
      }
    },
  );
}
