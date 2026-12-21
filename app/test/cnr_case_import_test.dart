import 'package:court_pairvi_register/services/cnr_case_import.dart';
import 'package:flutter_test/flutter_test.dart';

const cnr = 'UPXX010012342026';
const fixture = '''
Case Details
Case Type	WARRANT OR SUMMONS CRIMINAL CASE
Filing Number	999/2025	Filing Date	01-04-2025
Registration Number	123/2025	Registration Date	03-04-2025
CNR Number	UPXX010012342026
(Note the CNR number for future reference)
Case Status
First Hearing Date	05th May 2025
Next Hearing Date	15th December 2026
Case Stage	Awaiting execution of Service Summons/BW
Court Number and Judge	18-Chief Judicial Magistrate
Petitioner and Advocate
1) State Government
Respondent and Advocate
1) Synthetic Person A
2) Synthetic Person B
Advocate-null
Acts
Under Act(s)	Under Section(s)
Indian Penal Code	323,504,506
FIR Details
Field	Details
Police Station	EXAMPLE STATION
FIR Number	25
Year	2024
Case History
Judge	Business on Date	Hearing Date	Purpose of Hearing
Chief Judicial Magistrate	11-09-2026	22-12-2026	Example
''';

void main() {
  test('single visible result maps registration and FIR separately', () {
    final data = CnrCaseImport.parse(fixture, cnr);
    expect(data.fields, containsPair('case_no', '123/2025'));
    expect(data.fields, containsPair('registration_date', '2025-04-03'));
    expect(data.fields.containsKey('cognizance_date'), isFalse);
    expect(data.fields, containsPair('crime_no', '25'));
    expect(data.fields, containsPair('year', '2024'));
    expect(data.fields, containsPair('court', 'CJM-18'));
    expect(data.fields, containsPair('sections', 'IPC 323,504,506'));
    expect(data.fields, containsPair('next_date', '2026-12-15'));
    expect(data.fields, containsPair('thana', 'EXAMPLE STATION'));
    expect(data.accused, ['Synthetic Person A', 'Synthetic Person B']);
    expect(data.fields['parties'], 'State Government बनाम Synthetic Person A, Synthetic Person B');
  });
  test('reject wrong CNR, search page and missing registration', () {
    expect(() => CnrCaseImport.parse(fixture, 'UPXX010012352026'), throwsFormatException);
    expect(() => CnrCaseImport.parse('Search by CNR number\n$cnr', cnr), throwsFormatException);
    expect(() => CnrCaseImport.parse(fixture.replaceFirst('Registration Number', 'Other'), cnr), throwsFormatException);
  });
  test('repeated history and order headings do not block a single case', () {
    final page = fixture + '''
Orders
Order number	1
Orders
Order number	2
Case History
Next Hearing Date	31-12-2026
Registration Date	01-01-2000
History of Case Hearing
Court Number and Judge	Unrelated court
FIR Number	999
''';
    final data = CnrCaseImport.parse(page, cnr);
    expect(data.fields, CnrCaseImport.parse(fixture, cnr).fields);
    expect(data.accused, ['Synthetic Person A', 'Synthetic Person B']);
    expect(data.stage, 'Awaiting execution of Service Summons/BW');
  });

  test('empty repeated headings and identical copied status or parties are safe', () {
    final page = fixture
        .replaceFirst('Case Details', 'Case Details:\nCase Details')
        .replaceFirst('Case Status', 'Case Status\nCase Status:')
        .replaceFirst('Petitioner and Advocate', '''
Case Status
First Hearing Date	05th May 2025
Next Hearing Date	15th December 2026
Case Stage	Awaiting execution of Service Summons/BW
Court Number and Judge	18-Chief Judicial Magistrate
Petitioner and Advocate''')
        .replaceFirst('Acts', '''
Respondent and Advocate
1) Synthetic Person A
2) Synthetic Person B
Advocate-null
Acts''');
    final data = CnrCaseImport.parse(page, cnr);
    expect(data.fields, CnrCaseImport.parse(fixture, cnr).fields);
    expect(data.accused, ['Synthetic Person A', 'Synthetic Person B']);
  });

  test('identical full result copies do not duplicate imported fields or people', () {
    final one = CnrCaseImport.parse(fixture, cnr);
    final repeated = CnrCaseImport.parse('$fixture\n$fixture', cnr);
    expect(repeated.fields, one.fields);
    expect(repeated.accused, one.accused);
    expect(repeated.stage, one.stage);
  });

  test('different identity or conflicting repeated imported sections are rejected', () {
    for (final tail in [
      fixture.replaceFirst('123/2025', '456/2025'),
      fixture.replaceAll(cnr, 'UPXX010012352026'),
      'Case Status\nNext Hearing Date\t30-12-2026',
      'Respondent and Advocate\n1) Different Person',
      'FIR Details\nFIR Number\t999\nYear\t2025',
      'Acts\nUnder Act(s)\tUnder Section(s)\nOther Act\t999',
    ]) {
      expect(() => CnrCaseImport.parse('$fixture\n$tail', cnr), throwsFormatException);
    }
  });

  test('wrapped labels and colon-separated values retain their source fields', () {
    final page = fixture
        .replaceFirst('Registration Number\t123/2025', 'Registration\nNumber: 123/2025')
        .replaceFirst('CNR Number\t$cnr', 'CNR Number: $cnr (Note the CNR number for future reference)')
        .replaceFirst('Next Hearing Date\t15th December 2026', 'Next\nHearing\nDate: 15th December 2026')
        .replaceFirst('Court Number and Judge\t18-Chief Judicial Magistrate',
            'Court Number\nand\nJudge: 18-Chief Judicial Magistrate')
        .replaceFirst('Police Station\tEXAMPLE STATION', 'Police\nStation: EXAMPLE STATION');
    final result = CnrCaseImport.parse(page, cnr);
    expect(result.fields, CnrCaseImport.parse(fixture, cnr).fields);
    expect(result.stage, 'Awaiting execution of Service Summons/BW');
  });

  test('missing values are not populated from the next field label', () {
    final page = fixture.replaceFirst('Police Station\tEXAMPLE STATION', 'Police Station:')
        .replaceFirst('Next Hearing Date\t15th December 2026', 'Next Hearing Date:');
    final result = CnrCaseImport.parse(page, cnr);
    expect(result.fields.containsKey('thana'), isFalse);
    expect(result.fields.containsKey('next_date'), isFalse);
    expect(result.fields['crime_no'], '25');
    expect(result.stage, 'Awaiting execution of Service Summons/BW');
  });

  test('CNR must match exactly, including rejecting ambiguous extra identifiers', () {
    expect(() => CnrCaseImport.parse(fixture.replaceFirst('CNR Number\t$cnr',
        'CNR Number\t$cnr UPXX010012352026'), cnr), throwsFormatException);
    expect(() => CnrCaseImport.parse(fixture.replaceFirst('Case Status',
        'CNR Number\tUPXX010012352026\nCase Status'), cnr), throwsFormatException);
  });

  test('no FIR or next date invented from filing or history', () {
    final data = CnrCaseImport.parse(fixture
        .replaceFirst('FIR Number\t25', 'FIR Number\t-')
        .replaceFirst('Next Hearing Date\t15th December 2026', 'Next Hearing Date\t-'), cnr);
    expect(data.fields.containsKey('crime_no'), isFalse);
    expect(data.fields.containsKey('next_date'), isFalse);
  });
  test('registration date is optional, strict and scoped to Case Details', () {
    for (final value in ['-', '31/02/2025', 'not available']) {
      final data = CnrCaseImport.parse(fixture.replaceFirst(
          'Registration Date\t03-04-2025', 'Registration Date\t$value'), cnr);
      expect(data.fields.containsKey('registration_date'), isFalse);
      expect(data.fields['next_date'], '2026-12-15');
    }
    final missing = fixture.replaceFirst('Registration Date\t03-04-2025', '');
    expect(CnrCaseImport.parse(missing.replaceFirst('Case History',
        'Case History\nRegistration Date\t10-05-2025'), cnr)
        .fields.containsKey('registration_date'), isFalse);
    final ambiguous = fixture.replaceFirst('Case Status',
        'Registration Date\t04-04-2025\nCase Status');
    expect(CnrCaseImport.parse(ambiguous, cnr)
        .fields.containsKey('registration_date'), isFalse);
    final english = fixture.replaceFirst('03-04-2025', '3rd April 2025');
    expect(CnrCaseImport.parse(english, cnr).fields['registration_date'], '2025-04-03');
  });
  test('civil respondents are not assumed to be accused', () {
    final data = CnrCaseImport.parse(fixture.replaceFirst('WARRANT OR SUMMONS CRIMINAL CASE', 'CIVIL SUIT'), cnr);
    expect(data.accused, isEmpty);
    expect(data.fields['parties'], isNotEmpty);
  });
  test('date parsing rejects impossible dates and supports displayed formats', () {
    expect(CnrCaseImport.parseDate('31/02/2026'), isNull);
    expect(CnrCaseImport.parseDate('29th February 2025'), isNull);
    expect(CnrCaseImport.parseDate('15-12-2026'), DateTime(2026, 12, 15));
    expect(CnrCaseImport.parseDate('15th December 2026'), DateTime(2026, 12, 15));
    expect(CnrCaseImport.parseDate('2026-12-15'), DateTime(2026, 12, 15));
  });
  test('date is preselected only for a new untouched empty date', () {
    bool select(DateTime? current, bool existing, bool edited) =>
      CnrCaseImport.selectDateByDefault(current: current,
        existingOrRestored: existing, manuallyEdited: edited);
    expect(select(null, false, false), isTrue);
    expect(select(DateTime(2026, 12, 18), false, false), isFalse);
    expect(select(null, true, false), isFalse);
    expect(select(null, false, true), isFalse);
    expect(select(DateTime(2026, 12, 18), true, true), isFalse);
  });
  test('Case Status table field is not a second result and Processes do not pollute Acts', () {
    final page = fixture
        .replaceFirst('Case Stage\t', 'Case Status\tPending\nCase Stage\t')
        .replaceFirst('FIR Details', 'Processes\nProcess ID\tProcess Title\tProcess Date\n123\tSummons\t01-12-2026\nFIR Details');
    final data = CnrCaseImport.parse(page, cnr);
    expect(data.fields['sections'], 'IPC 323,504,506');
    expect(data.fields['court'], 'CJM-18');
    expect(data.fields['next_date'], '2026-12-15');
  });

  test('equivalent repeated status, people and legislation are not duplicated', () {
    final page = fixture
        .replaceFirst('Petitioner and Advocate', 'Case Status\nFirst Hearing Date\t05/05/2025\nNext Hearing Date\t15/12/2026\nCase Stage\tAwaiting execution of Service Summons/BW\nCourt Number and Judge\t18 - Chief Judicial Magistrate\nPetitioner and Advocate')
        .replaceFirst('2) Synthetic Person B', '2) Synthetic Person B\n3) synthetic person a')
        .replaceFirst('Indian Penal Code\t323,504,506', 'Indian Penal Code\t323,504,506,323\nIPC\t504,506');
    final data = CnrCaseImport.parse(page, cnr);
    expect(data.accused, ['Synthetic Person A', 'Synthetic Person B']);
    expect(data.fields['sections'], 'IPC 323,504,506');
    expect(data.fields['court'], 'CJM-18');
  });

  test('DOM cells isolate headings, repeated fragments and Processes', () {
    final blocks = [
      {'heading': 'Case Details', 'rows': [
        ['Case Type', 'CRIMINAL CASE'],
        ['Registration Number', '123/2025', 'Registration Date', '03-04-2025'],
        ['CNR Number', cnr],
      ]},
      {'heading': 'Case Status', 'rows': [
        ['Case Status', 'Pending'],
        ['Next Hearing Date', '15th December 2026'],
        ['Court Number and Judge', '18-Chief Judicial Magistrate'],
        ['Case Stage', 'Awaiting services of notices/summons'],
      ]},
      {'heading': 'Case Status', 'rows': [
        ['Next Hearing Date', '15/12/2026'],
        ['Court Number and Judge', '18 - Chief Judicial Magistrate'],
      ]},
      {'heading': 'Petitioner and Advocate', 'rows': [['1) State Government']]},
      {'heading': 'Respondent and Advocate', 'rows': [
        ['1) Synthetic Person A'], ['2) synthetic person a'],
      ]},
      {'heading': 'Acts', 'rows': [
        ['Under Act(s)', 'Under Section(s)'],
        ['Bharatiya Nyaya Sanhita', '115(2),351(3),352'],
        ['BNS', '351(3),352'],
      ]},
      {'heading': 'Processes', 'rows': [
        ['Next Hearing Date', '31-12-2099'], ['Process', '999'],
      ]},
    ];
    final data = CnrCaseImport.parseDom(blocks, cnr, visibleText: fixture)!;
    expect(data.source, 'DOM');
    expect(data.fields['sections'], 'BNS 115(2),351(3),352');
    expect(data.fields['next_date'], '2026-12-15');
    expect(data.fields['court'], 'CJM-18');
    expect(data.accused, ['Synthetic Person A']);
    expect(data.missingFields, containsAll(['crime_no', 'thana']));
    expect(() => CnrCaseImport.parseDom(blocks, cnr,
        visibleText: '$fixture\nCNR Number\tUPXX010012352026'), throwsFormatException);
    expect(() => CnrCaseImport.parseDom([
      ...blocks, {'heading': 'Case Status', 'rows': [['Next Hearing Date', '30-12-2026']]},
    ], cnr, visibleText: fixture), throwsFormatException);
  });

  test('unknown DOM falls back; mismatched DOM identity does not', () {
    expect(CnrCaseImport.parseDom([], cnr, visibleText: fixture), isNull);
    expect(CnrCaseImport.parse(fixture, cnr).source, 'TEXT');
    expect(() => CnrCaseImport.parseDom([
      {'heading': 'Case Details', 'rows': [
        ['CNR Number', 'UPXX010012352026'], ['Registration Number', '123/2025'],
      ]},
    ], cnr, visibleText: fixture), throwsFormatException);
  });

  test('valid identity allows partial import without guessed dates or people', () {
    final result = CnrCaseImport.parse('Case Details\nCNR Number\t$cnr\nRegistration Number\t123/2025', cnr);
    expect(result.fields, {'cnr': cnr, 'case_no': '123/2025'});
    expect(result.accused, isEmpty);
    expect(result.missingFields, contains('next_date'));
  });

  test('separate-line Case Status label is not a duplicate heading', () {
    final page = fixture.replaceFirst('Case Stage\t', 'Case Status\nPending\nCase Stage\t');
    expect(CnrCaseImport.parse(page, cnr).fields['court'], 'CJM-18');
  });

  test('only official HTTPS origin and valid CNR allowed', () {
    expect(CnrCaseImport.normalizeCnr(' upxx010012342026 '), cnr);
    expect(CnrCaseImport.normalizeCnr('UPXX-010012342026'), isNull);
    expect(CnrCaseImport.officialUrl('https://services.ecourts.gov.in/ecourtindia_v6/'), isTrue);
    for (final url in ['http://services.ecourts.gov.in', 'https://services.ecourts.gov.in.evil.test',
      'https://evil.test/?services.ecourts.gov.in', 'https://services.ecourts.gov.in:444',
      'https://evil@services.ecourts.gov.in']) {
      expect(CnrCaseImport.officialUrl(url), isFalse);
    }
  });

  test('numbered counsel never becomes an accused in typed party columns', () {
    final text = fixture
        .replaceFirst('1) Synthetic Person A\n2) Synthetic Person B',
          'Advocate\tRespondent\n1) Synthetic Counsel\t1) Synthetic Person A');
    final a = CnrCaseImport.parse(text, cnr);
    expect(a.accused, ['Synthetic Person A']);
    expect(a.fields['parties'], isNot(contains('Synthetic Counsel')));
    final b = CnrCaseImport.parseDom([
      {'heading': 'Case Details', 'rows': [
        ['Registration Number', '123/2025'],
        ['Case Type', 'CRIMINAL CASE'],
        ['CNR Number', cnr],
      ]},
      {'heading': 'Respondent and Advocate', 'rows': [
        ['Advocate', 'Respondent'],
        ['1) Synthetic Counsel', '1) Synthetic Person A'],
      ]},
    ], cnr, visibleText: text);
    expect(b!.accused, ['Synthetic Person A']);
  });

  test('text-only heading with numbered counsel stops without consuming next role', () {
    final result = CnrCaseImport.parse(
      fixture.replaceFirst('Advocate-null', 'Advocate\n1) Synthetic Counsel'), cnr,
    );
    expect(result.accused, ['Synthetic Person A', 'Synthetic Person B']);
  });

  test('blank secondary pair does not consume a later unrelated table cell', () {
    final result = CnrCaseImport.parseDom([
      {'heading': 'Case Details', 'rows': [
        ['Registration Number', '123/2025'],
        ['CNR Number', cnr],
      ]},
      {'heading': 'FIR Details', 'rows': [
        ['FIR Number', '25', 'Police Station', ''],
        ['Unrelated row'],
        ['Year', '2024'],
      ]},
    ], cnr, visibleText: fixture);
    expect(result!.fields, containsPair('crime_no', '25'));
    expect(result.fields.containsKey('thana'), isFalse);
  });

  test('related registrations are isolated; conflicting primary results stay blocked', () {
    final text = '$fixture\nConnected Cases\nCNR Number\tUPXX010012352026\nRegistration Number\t321/2025';
    expect(CnrCaseImport.parse(text, cnr).fields['case_no'], '123/2025');
    expect(
      () => CnrCaseImport.parse('$text\nCase Details\nCNR Number\t$cnr\nRegistration Number\t321/2025', cnr),
      throwsFormatException,
    );
  });

  test('same-case visible text safely fills omitted fields but does not override DOM', () {
    final blocks = [
      {'heading': 'Case Details', 'rows': [
        ['Registration Number', '000123/2025'],
        ['CNR Number', cnr],
      ]},
      {'heading': 'Case Status', 'rows': [['Court Number and Judge', '17-Chief Judicial Magistrate']]},
    ];
    final result = CnrCaseImport.parseResult(blocks, fixture, cnr);
    expect(result.source, 'DOM+TEXT');
    expect(result.fields['next_date'], '2026-12-15');
    expect(result.fields['court'], 'CJM-17');
    expect(result.accused, isEmpty);
    expect(
      () => CnrCaseImport.parseResult(blocks, fixture.replaceFirst('123/2025', '321/2025'), cnr),
      throwsFormatException,
    );
  });

  test('visible text cannot fill a contradictory DOM hearing or conflicting FIR tuple', () {
    final result = CnrCaseImport.parseResult([
      {'heading': 'Case Details', 'rows': [
        ['Registration Number', '123/2025'], ['CNR Number', cnr],
      ]},
      {'heading': 'Case Status', 'rows': [
        ['Next Hearing Date', '22/12/2026'], ['Next Hearing Date', '23/12/2026'],
      ]},
      {'heading': 'FIR Details', 'rows': [['FIR Number', '26']]},
    ], fixture, cnr);
    expect(result.fields.containsKey('next_date'), isFalse);
    expect(result.fields['crime_no'], '26');
    expect(result.fields.containsKey('thana'), isFalse);
    expect(result.fields.containsKey('year'), isFalse);
  });

  test('strict numbers reject zero and impossible years; preserve normalized source digits', () {
    final data = CnrCaseImport.parse(fixture
      .replaceFirst('123/2025', '१२३ / २०२५')
      .replaceFirst('FIR Number\t25', 'FIR Number\t०२५')
      .replaceFirst('Year\t2024', 'Year\t२०२४'), cnr);
    expect(data.fields['case_no'], '123/2025');
    expect(data.fields['crime_no'], '025');
    expect(data.fields['year'], '2024');
    for (final invalid in ['0/2025', '00/0000', '123/9999']) {
      expect(() => CnrCaseImport.parse(fixture.replaceFirst('123/2025', invalid), cnr),
          throwsFormatException);
    }
    expect(CnrCaseImport.parse(fixture.replaceFirst('FIR Number\t25', 'FIR Number\t0'), cnr)
        .fields.containsKey('crime_no'), isFalse);
  });

  test('native digits in CNR and multiline numbered parties keep exact identities', () {
    final localized = cnr.replaceAllMapped(RegExp(r'[0-9]'),
      (match) => String.fromCharCode(0x0966 + int.parse(match[0]!)));
    final result = CnrCaseImport.parseDom([
      {'heading': 'Case Details', 'rows': [
        ['Registration Number', '123/2025'], ['CNR Number', localized],
        ['Case Type', 'CRIMINAL CASE'],
      ]},
      {'heading': 'Respondent and Advocate', 'rows': [
        ['१) Synthetic Person A\n२) Synthetic Person B\nAdvocate\n३) Synthetic Counsel'],
      ]},
    ], cnr, visibleText: fixture.replaceFirst(cnr, localized));
    expect(result!.fields['cnr'], cnr);
    expect(result.accused, ['Synthetic Person A', 'Synthetic Person B']);
  });

  test('disposed case never suggests a stale hearing even with compatible visible text', () {
    final disposed = fixture.replaceFirst('Case Stage\tAwaiting', 'Case Status\tDisposed\nCase Stage\tAwaiting');
    expect(CnrCaseImport.parse(disposed, cnr).fields.containsKey('next_date'), isFalse);
    final a = CnrCaseImport.parseResult([
      {'heading': 'Case Details', 'rows': [['Registration Number', '123/2025'], ['CNR Number', cnr]]},
      {'heading': 'Case Status', 'rows': [['Next Hearing Date', '15/12/2026']]},
    ], disposed, cnr);
    expect(a.fields.containsKey('next_date'), isFalse);
  });

}
