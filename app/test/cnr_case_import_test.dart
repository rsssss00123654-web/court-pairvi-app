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
  test('reject wrong CNR, search page, duplicate result and missing registration', () {
    expect(() => CnrCaseImport.parse(fixture, 'UPXX010012352026'), throwsFormatException);
    expect(() => CnrCaseImport.parse('Search by CNR number\n$cnr', cnr), throwsFormatException);
    expect(() => CnrCaseImport.parse('$fixture\n$fixture', cnr), throwsFormatException);
    expect(() => CnrCaseImport.parse(fixture.replaceFirst('Registration Number', 'Other'), cnr), throwsFormatException);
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
}
