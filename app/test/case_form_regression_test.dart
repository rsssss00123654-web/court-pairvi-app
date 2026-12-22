import 'dart:convert';
import 'support/dak_learning_store.dart';
import 'support/numbered_witness_fixture.dart' as numbered;

import 'package:court_pairvi_register/models/case_draft.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/screens/case_form_screen.dart';
import 'package:court_pairvi_register/services/cnr_case_import.dart';
import 'package:court_pairvi_register/utils/constants.dart';
import 'package:court_pairvi_register/ui/app_choices.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

CaseFormReadAccess access({
  Future<CaseFormRelatedData> Function(int)? related,
  Future<CnrCaseImport?> Function(String)? lookupCnr,
}) =>
    CaseFormReadAccess(
      related: related ?? (_) async => (
        accused: <AccusedItem>[], witnesses: <WitnessItem>[],
        attachments: <AttachmentItem>[],
      ),
      pendingAttachments: () async => [],
      lostCamera: () async => LostDataResponse.empty(),
      lookupCnr: lookupCnr,
      learningStore: TestDakLearningStore(),
    );

Finder field(String id) => find.byKey(ValueKey('case.$id'));
Finder section(String title) => find.byKey(ValueKey('case-form-section-$title'));

Future<void> reveal(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> pumpForm(WidgetTester tester, CaseFormScreen form, {double scale = 1.6}) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: form,
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

const more = 'अधिक विवरण (वैकल्पिक)';
const remarks = '4. पैरवी की टिप्पणी और अतिरिक्त जानकारी';
const people = '2. अभियुक्त और साक्षी';
const court = '3. न्यायालय और अगली पेशी';
const identity = '1. मुकदमे की जानकारी';
const textIds = ['chief_exam', 'cross_exam', 're_exam', 'remaining_witnesses', 'next_action'];
const dateIds = ['chargesheet_date', 'cognizance_date', 'charge_date'];

String value(WidgetTester tester, String id) =>
    tester.widget<TextFormField>(field(id)).controller!.text;

void main() {

  testWidgets('pasted text changes the form only after review', (tester) async {
    await pumpForm(tester, CaseFormScreen(readAccess: access()), scale: 1.0);
    final box = find.byKey(const ValueKey('case-text-input'));
    const sample = '• **मुकदमा सं०**: 812/2020\nअपराध संख्या: 52/2019\nधारा: 323 IPC\n'
      'थाना: उदाहरण प्रथम\nआरोप पत्र की तिथि: 27/11/2026\n### साक्षियों की सूची\n'
      'नाम\tपिता\tपता\tpno\tमोबाइल\nनमूना गवाह\tनमूना पिता\tग्राम एक\t000123456\t\n'
      'दूसरा गवाह\tअलग पिता\tग्राम दो\t\t9000000001';
    await tap(tester, field('text.fill'));
    await tester.enterText(box,sample);
    await tester.tap(find.byKey(const ValueKey('case-text-parse')));
    await tester.pumpAndSettle();
    expect(find.text('टेक्स्ट से मिली जानकारी जाँचें'), findsOneWidget);
    expect(find.byKey(const ValueKey('case.text.review.summary')),findsOneWidget);
    expect(find.textContaining('2 साक्षी'),findsOneWidget);
    expect(find.textContaining('मोबाइल: 9000000001'),findsOneWidget);
    await tester.tap(find.text('रद्द'));
    await tester.pumpAndSettle();
    expect(value(tester,'case_no'),'');
    await tap(tester, field('text.fill'));
    await tester.enterText(box,sample);
    await tester.tap(find.byKey(const ValueKey('case-text-parse')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('फॉर्म में भरें'));
    await tester.pumpAndSettle();
    expect(value(tester,'case_no'),'812/2020');
    expect(value(tester,'crime_no'),'52');
    expect(value(tester,'year'),'2019');
    expect(value(tester,'thana'),'उदाहरण प्रथम');
    await tap(tester,section(people));
    expect(tester.widget<TextField>(field('witness.0.name')).controller!.text,contains('नमूना गवाह'));
    expect(tester.widget<TextField>(field('witness.0.name')).controller!.text,contains('नमूना पिता'));
    expect(tester.widget<TextField>(field('witness.0.phone')).controller!.text,isEmpty);
    expect(tester.widget<TextField>(field('witness.0.name')).controller!.text,contains('000123456'));
    expect(tester.widget<TextField>(field('witness.1.name')).controller!.text,contains('अलग पिता'));
    expect(tester.widget<TextField>(field('witness.1.phone')).controller!.text,'9000000001');
    expect(field('witness.2.name'),findsNothing);
  });

  testWidgets('numbered paste fills all six witness drafts', (tester) async {
    await pumpForm(tester, CaseFormScreen(readAccess: access()), scale: 1.0);
    await tap(tester, field('text.fill'));
    await tester.enterText(find.byKey(const ValueKey('case-text-input')), numbered.fixture());
    await tester.tap(find.byKey(const ValueKey('case-text-parse')));
    await tester.pumpAndSettle();
    expect(find.text('टेक्स्ट से मिली जानकारी जाँचें'), findsOneWidget);
    expect(find.textContaining('6 साक्षी'), findsOneWidget);
    await tester.tap(find.text('फॉर्म में भरें'));
    await tester.pumpAndSettle();
    await tap(tester, section(people));
    for (var i = 0; i < numbered.names.length; i++) {
      final name = tester.widget<TextField>(field('witness.$i.name')).controller!.text;
      expect(name, contains(numbered.names[i]));
      expect(name, contains(numbered.father(i)));
      expect(name, contains(numbered.current(i)));
      if (i != 1) expect(name, contains(numbered.permanent(i)));
      if (i >= 2) expect(name, contains(numbered.pno(i)));
      expect(tester.widget<TextField>(field('witness.$i.role')).controller!.text,
        contains(numbered.types[i]));
      expect(tester.widget<TextField>(field('witness.$i.phone')).controller!.text, isEmpty);
    }
    expect(field('witness.6.name'), findsNothing);
  });

  testWidgets('CNR registration requires explicit opt-in even for new cognizance field', (tester) async {
    const cnr = 'UPXX010012342026';
    final imported = CnrCaseImport.parse('''
Case Details
Registration Number	123/2025	Registration Date	03-04-2025
Filing Date	01-04-2025
CNR Number	UPXX010012342026
Case Status
Next Hearing Date	15-12-2026
''', cnr);
    await pumpForm(tester, CaseFormScreen(readAccess: access(
      lookupCnr: (requested) async {
        expect(requested, cnr);
        return imported;
      },
    )), scale: 1.0);
    await reveal(tester, field('cnr'));
    await tester.enterText(field('cnr'), cnr);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final registration = find.widgetWithText(CheckboxListTile,
      'Registration Date → न्यायालय संज्ञान दिनांक');
    await tap(tester, field('cnr_import'));
    expect(tester.widget<CheckboxListTile>(registration).value, isFalse);
    await tester.tap(find.text('रद्द'));
    await tester.pumpAndSettle();
    await tap(tester, section(more));
    expect(field('cognizance_date.clear'), findsNothing);
    await tap(tester, section(more));
    await tap(tester, field('cnr_import'));
    await tester.ensureVisible(registration);
    await tester.tap(registration);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(registration).value, isTrue);
    await tester.tap(find.text('फॉर्म में भरें'));
    await tester.pumpAndSettle();
    await tap(tester, section(more));
    final tile = tester.widget<ListTile>(field('cognizance_date'));
    expect((tile.subtitle as Text).data,
      AppConstants.formatDisplayDate('2025-04-03'));
    expect(field('chargesheet_date.clear'), findsNothing);
    expect(field('charge_date.clear'), findsNothing);
    await tap(tester, field('cognizance_date.clear'));
    await tap(tester, section(more));
    await tap(tester, field('cnr_import'));
    expect(tester.widget<CheckboxListTile>(registration).value, isFalse);
    await tester.tap(find.text('रद्द'));
    await tester.pumpAndSettle();
    await tap(tester, section(more));
    expect(field('cognizance_date.clear'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CNR review does not preselect saved cognizance or manually held hearing dates', (tester) async {
    const cnr = 'UPXX010012342026';
    const item = CaseModel(id: 7, mukadmaNo: '123/2025', crimeNo: '25',
      year: 2025, sections: 'IPC 323', parties: 'Synthetic', courtName: 'CJM',
      caseStage: 'हाज़िरी', nextDate: '2026-12-20', fileCategory: 'General',
      cnrNo: cnr, cognizanceDate: '2025-04-10');
    final imported = CnrCaseImport.parse('''
Case Details
Registration Number	123/2025	Registration Date	03-04-2025
CNR Number	UPXX010012342026
Case Status
Next Hearing Date	15-12-2026
''', cnr);
    await pumpForm(tester, CaseFormScreen(existingCase: item,
      readAccess: access(lookupCnr: (_) async => imported)), scale: 1.0);
    await tap(tester, field('cnr_import'));
    final registration = find.widgetWithText(CheckboxListTile,
      'Registration Date → न्यायालय संज्ञान दिनांक');
    expect(tester.widget<CheckboxListTile>(registration).value, isFalse);
    final hearing = find.widgetWithText(CheckboxListTile, 'तारीख पेशी');
    expect(tester.widget<CheckboxListTile>(hearing).value, isFalse);
    await tester.tap(find.text('रद्द'));
    await tester.pumpAndSettle();
    await tap(tester, section(more));
    final tile = tester.widget<ListTile>(field('cognizance_date'));
    expect((tile.subtitle as Text).data,
      AppConstants.formatDisplayDate('2025-04-10'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('importing the same CNR twice does not offer the same accused again', (tester) async {
    const cnr = 'UPXX010012342026';
    final imported = CnrCaseImport.parse(
      'Case Details\nCase Type\tCRIMINAL CASE\nRegistration Number\t123/2025\n'
      'CNR Number\t$cnr\nCase Status\nPetitioner and Advocate\n1) State Government\n'
      'Respondent and Advocate\n1) Synthetic Person A\n2) synthetic person a', cnr);
    await pumpForm(tester, CaseFormScreen(readAccess: access(
      lookupCnr: (_) async => imported)), scale: 1.0);
    await reveal(tester, field('cnr'));
    await tester.enterText(field('cnr'), cnr);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tap(tester, field('cnr_import'));
    expect(find.widgetWithText(CheckboxListTile, 'Synthetic Person A'), findsOneWidget);
    await tester.tap(find.text('फॉर्म में भरें'));
    await tester.pumpAndSettle();
    await tap(tester, field('cnr_import'));
    expect(find.widgetWithText(CheckboxListTile, 'Synthetic Person A'), findsNothing);
    expect(find.text('कोई नई आयात योग्य जानकारी नहीं मिली।'), findsOneWidget);
    await tester.tap(find.text('रद्द'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('new case: all sections and eight proforma fields are reachable on a narrow phone', (tester) async {
    await pumpForm(tester, CaseFormScreen(readAccess: access()));
    expect(field('cnr_import'), findsOneWidget);
    await tap(tester, section(identity));
    await tap(tester, section(remarks));
    await reveal(tester, field('officer'));
    await tester.enterText(field('officer'), 'नमूना अधिकारी');
    await reveal(tester, field('remarks'));
    await tester.enterText(field('remarks'), 'नमूना टिप्पणी');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tap(tester, section(remarks));
    await tap(tester, section(more));
    for (final id in dateIds) {
      await reveal(tester, field(id));
      expect(tester.widget<ListTile>(field(id)).onTap, isNotNull);
    }
    for (final id in textIds) {
      await reveal(tester, field(id));
      await tester.enterText(field(id), 'नमूना $id');
      await tester.pump();
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tap(tester, section(more));
    expect(field('chief_exam'), findsNothing);
    await tap(tester, section(more));
    for (final id in textIds) {
      await reveal(tester, field(id));
      expect(value(tester, id), 'नमूना $id');
    }
    await tap(tester, section(more));
    await tap(tester, section(remarks));
    expect(value(tester, 'officer'), 'नमूना अधिकारी');
    expect(value(tester, 'remarks'), 'नमूना टिप्पणी');
    await tap(tester, section(remarks));
    await tap(tester, section(people));
    await reveal(tester, field('accused.0.name'));
    await tester.enterText(field('accused.0.name'), 'नमूना अभियुक्त');
    await tap(tester, find.byTooltip('अभियुक्त 1 हटाएँ'));
    await tap(tester, field('accused.add'));
    expect(field('accused.0.name'), findsOneWidget);
    await reveal(tester, field('witness.0.name'));
    expect(find.byWidgetPredicate((w) => w is AppChoiceField<String> &&
      w.id == 'case.witness.0.summon_status'), findsOneWidget);
    await tap(tester, section(people));
    await tap(tester, section(court));
    await reveal(tester, field('next_date'));
    await tap(tester, section(court));
    await tap(tester, section('5. फोटो और दस्तावेज़'));
    await reveal(tester, find.text('दस्तावेज़ चुनें'));
    expect(find.byKey(const ValueKey('case-save')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('restored draft retains proforma values and can clear a date', (tester) async {
    final draft = CaseDraft(id: 1, title: 'Synthetic', createdAtUtc: '',
      updatedAtUtc: '', payloadJson: jsonEncode({
        'version': 1,
        'fields': {
          'chargesheetDate': '1985-01-02',
          'cognizanceDate': '2025-03-04',
          'chargeFrameDate': '2025-04-05',
          'chiefExam': '2', 'crossExam': '1', 'reExam': '0',
          'remainingWitnesses': '3', 'nextAction': 'साक्ष्य',
        },
      }));
    await pumpForm(tester, CaseFormScreen(initialDraft: draft, readAccess: access()), scale: 1.0);
    await tap(tester, section(more));
    await tap(tester, field('chargesheet_date'));
    expect(find.byType(DatePickerDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(DatePickerDialog))).pop();
    await tester.pumpAndSettle();
    await tap(tester, field('chargesheet_date.clear'));
    expect(field('chargesheet_date.clear'), findsNothing);
    expect(value(tester, 'chief_exam'), '2');
    expect(value(tester, 'cross_exam'), '1');
    expect(value(tester, 're_exam'), '0');
    expect(value(tester, 'remaining_witnesses'), '3');
    expect(value(tester, 'next_action'), 'साक्ष्य');
    await tap(tester, section(more));
    await tap(tester, section(more));
    expect(field('chargesheet_date.clear'), findsNothing);
    expect(field('cognizance_date.clear'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('existing case: failed related load blocks editing and retry restores fields', (tester) async {
    var attempts = 0;
    const item = CaseModel(id: 7, mukadmaNo: '123/2026', crimeNo: '25',
      year: 2026, sections: 'IPC 323', parties: 'Synthetic', courtName: 'CJM',
      caseStage: 'हाज़िरी', nextDate: '2026-12-15', fileCategory: 'General',
      prosecutionOfficer: 'अधिकारी', remarks: 'टिप्पणी', chiefExam: '2',
      crossExam: '1', reExam: '0', remainingWitnesses: '3', nextAction: 'साक्ष्य',
      chargesheetDate: '2025-01-02', cognizanceDate: '2025-02-03',
      chargeFrameDate: '2025-03-04');
    await pumpForm(tester, CaseFormScreen(existingCase: item, readAccess: access(
      related: (_) async {
        if (++attempts == 1) throw StateError('synthetic read failure');
        return (
          accused: const [AccusedItem(caseId: 7, name: 'Synthetic A')],
          witnesses: const [WitnessItem(id: 9, caseId: 7, name: 'Synthetic W',
            role: 'PW-1', summonStatus: 'तामील')],
          attachments: <AttachmentItem>[],
        );
      },
    )));
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('case-save'))).onPressed, isNull);
    expect(field('case_no'), findsNothing);
    await tester.tap(find.text('फिर कोशिश करें'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(value(tester, 'case_no'), '123/2026');
    await tap(tester, section(remarks));
    expect(value(tester, 'officer'), 'अधिकारी');
    expect(value(tester, 'remarks'), 'टिप्पणी');
    await tap(tester, section(remarks));
    await tap(tester, section(more));
    for (final id in dateIds) {
      expect(field('$id.clear'), findsOneWidget);
    }
    expect(value(tester, 'chief_exam'), '2');
    expect(value(tester, 'next_action'), 'साक्ष्य');
    await tap(tester, section(more));
    await tap(tester, section(people));
    final summon = tester.widget<AppChoiceField<String>>(find.byWidgetPredicate(
      (w) => w is AppChoiceField<String> && w.id == 'case.witness.0.summon_status'));
    expect(summon.value, 'तामील');
    expect(tester.takeException(), isNull);
  });

  testWidgets('collapsed required identity cannot be skipped on save', (tester) async {
    await pumpForm(tester, CaseFormScreen(readAccess: access()));
    await tap(tester, section(identity));
    expect(field('case_no'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('case-save')));
    await tester.pumpAndSettle();
    expect(field('case_no'), findsOneWidget);
    expect(find.text('मुकदमे की जानकारी के जरूरी फ़ील्ड भरें।'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collapsed court section cannot skip required priority reason', (tester) async {
    final draft = CaseDraft(id: 2, title: 'Synthetic', createdAtUtc: '',
      updatedAtUtc: '', payloadJson: jsonEncode({
        'version': 1,
        'fields': {
          'mukadmaNo': '123/2026', 'crimeNo': '25', 'year': '2026',
          'sections': 'IPC 323', 'courtName': 'CJM', 'priority': 'high',
          'priorityReason': '',
        },
      }));
    await pumpForm(tester, CaseFormScreen(initialDraft: draft, readAccess: access()));
    expect(field('priority_reason'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('case-save')));
    await tester.pumpAndSettle();
    expect(field('priority_reason'), findsOneWidget);
    expect(find.text('जरूरी या कम प्राथमिकता का कारण लिखें।'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
