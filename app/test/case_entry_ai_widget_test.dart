import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/screens/case_hearing_editor_dialog.dart';
import 'package:court_pairvi_register/screens/case_witness_editor_dialog.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/ui/app_choices.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _case = CaseModel(
  id: 7,
  mukadmaNo: '123/2026',
  crimeNo: '41/2026',
  year: 2026,
  thana: 'नगर',
  sections: '',
  parties: 'काल्पनिक पक्षकार',
  courtName: 'काल्पनिक न्यायालय',
  caseStage: 'हाज़िरी',
  nextDate: '2026-12-15',
  fileCategory: 'General',
);

const _witness = PairviAiPerson(
  'witness',
  PairviAiValue('name', 'राम कुमार', 'राम कुमार', 0),
  [
    PairviAiValue('relationship', 'पिता', 'पिता मोहन लाल', 0),
    PairviAiValue('relative_name', 'मोहन लाल', 'पिता मोहन लाल', 0),
    PairviAiValue('residence', 'ग्राम नमूना', 'निवासी ग्राम नमूना', 0),
    PairviAiValue('person_police_station', 'उदाहरण', 'थाना उदाहरण', 0),
    PairviAiValue('person_district', 'काल्पनिक', 'जनपद काल्पनिक', 0),
    PairviAiValue('pno', '123456789', 'PNO 123456789', 0),
    PairviAiValue('phone', '9123456789', 'मोबाइल 9123456789', 0),
    PairviAiValue('role', 'PW-2', 'PW-2', 0),
  ],
);

Future<void> _openEditor<T>(
  WidgetTester tester,
  Widget editor,
  void Function(T?) onClosed,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () async {
              onClosed(
                await showDialog<T>(context: context, builder: (_) => editor),
              );
            },
            child: const Text('Open editor'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

Future<void> _openAi(WidgetTester tester, String key) async {
  final fill = find.byKey(ValueKey(key));
  await tester.ensureVisible(fill);
  await tester.tap(fill);
  await tester.pumpAndSettle();
  expect(find.byType(PairviAiScreen), findsOneWidget);
  expect(
    tester.widget<TextField>(find.byType(TextField)).controller!.text,
    isEmpty,
    reason: 'Existing case and form contents must not become outbound text',
  );
}

Future<void> _returnProposal(
  WidgetTester tester, {
  required PairviAiCase original,
  required PairviAiCase selected,
  Finder? expectedRejection,
}) async {
  // Represents a completed evidence review. These tests make no model request
  // and never open the database or a microphone/plugin channel.
  Navigator.of(tester.element(find.byType(PairviAiScreen))).pop(
    PairviAiScreenResult(
      PairviAiPlan(PairviAiAction.caseDraft, cases: [original]),
      selection: PairviAiSelection(original, selected, cloud: false),
    ),
  );
  // The parent editor intentionally remains busy until the confirmation
  // dialog closes. Its progress indicator cannot settle during this review.
  final expected =
      expectedRejection ?? find.byKey(const ValueKey('pairvi-ai-form-confirm'));
  await tester.pump();
  for (
    var frame = 0;
    frame < 40 &&
        (expected.evaluate().isEmpty ||
            find.byType(PairviAiScreen).evaluate().isNotEmpty);
    frame++
  ) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(
    expected,
    findsOneWidget,
    reason: 'The proposal must produce a confirmation or its rejection',
  );
  expect(find.byType(PairviAiScreen), findsNothing);
}

Future<void> _confirmCaseIdentity(WidgetTester tester) async {
  final confirm = find.byKey(const ValueKey('pairvi-ai-form-confirm'));
  expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
  final identity = find.byKey(const ValueKey('pairvi-ai-identity-confirm'));
  await tester.ensureVisible(identity);
  await tester.tap(identity);
  await tester.pump();
  await tester.ensureVisible(confirm);
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('wrong-case witness proposal cannot replace entered values', (
    tester,
  ) async {
    WitnessItem? saved;
    await _openEditor<WitnessItem>(
      tester,
      const CaseWitnessEditorDialog(caseItem: _case),
      (result) => saved = result,
    );
    await tester.enterText(
      find.byKey(const ValueKey('witness-identity')),
      'पहले दर्ज साक्षी',
    );
    await tester.enterText(
      find.byKey(const ValueKey('witness-phone')),
      '9234567890',
    );
    await _openAi(tester, 'witness-ai-fill');
    const original = PairviAiCase(
      [PairviAiValue('crime_no', '999/2026', 'अपराध संख्या 999/2026', 0)],
      [_witness],
    );
    // Excluding the case identifier from selected fields must not defeat the
    // identity check against the full source proposal.
    await _returnProposal(
      tester,
      original: original,
      selected: const PairviAiCase([], [_witness]),
      expectedRejection: find.textContaining('पहचान अलग'),
    );
    expect(find.textContaining('पहचान अलग'), findsOneWidget);
    expect(find.byKey(const ValueKey('pairvi-ai-form-confirm')), findsNothing);
    expect(find.text('पहले दर्ज साक्षी'), findsOneWidget);
    expect(find.text('9234567890'), findsOneWidget);
    expect(saved, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'witness draft preserves family/address and separates PNO/mobile',
    (tester) async {
      WitnessItem? saved;
      var closed = false;
      await _openEditor<WitnessItem>(
        tester,
        const CaseWitnessEditorDialog(caseItem: _case),
        (result) {
          saved = result;
          closed = true;
        },
      );
      await _openAi(tester, 'witness-ai-fill');
      const original = PairviAiCase(
        [PairviAiValue('crime_no', '41/2026', 'अपराध संख्या 41/2026', 0)],
        [_witness],
      );
      await _returnProposal(
        tester,
        original: original,
        selected: const PairviAiCase([], [_witness]),
      );
      expect(closed, isFalse);
      await _confirmCaseIdentity(tester);
      expect(closed, isFalse, reason: 'AI fills a draft and must not save it');
      final identity = tester
          .widget<TextFormField>(find.byKey(const ValueKey('witness-identity')))
          .controller!
          .text;
      expect(identity, contains('राम कुमार PNO 123456789'));
      expect(identity, contains('पिता मोहन लाल'));
      expect(identity, contains('निवासी ग्राम नमूना'));
      expect(identity, isNot(contains('9123456789')));
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('witness-phone')))
            .controller!
            .text,
        '9123456789',
      );

      await tester.tap(find.byKey(const ValueKey('witness-save')));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(saved!.caseId, _case.id);
      expect(saved!.name, 'राम कुमार PNO 123456789');
      expect(saved!.phone, '9123456789');
      expect(saved!.role, 'PW-2');
      expect(saved!.details.relationship, 'पिता');
      expect(saved!.details.relativeName, 'मोहन लाल');
      expect(saved!.details.residence, 'ग्राम नमूना');
      expect(saved!.details.policeStation, 'उदाहरण');
      expect(saved!.details.district, 'काल्पनिक');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('hearing fields are reviewed before explicit history save', (
    tester,
  ) async {
    HearingHistoryItem? saved;
    var closed = false;
    await _openEditor<HearingHistoryItem>(
      tester,
      const CaseHearingEditorDialog(caseItem: _case),
      (result) {
        saved = result;
        closed = true;
      },
    );
    await _openAi(tester, 'hearing-ai-fill');
    const selected = PairviAiCase([
      PairviAiValue('hearing_date', '2026-12-10', '10/12/2026', 0),
      PairviAiValue('next_date', '2026-12-20', '20/12/2026', 0),
      PairviAiValue('stage', 'साक्ष्य', 'साक्ष्य', 0),
      PairviAiValue(
        'order_note',
        'साक्षी की मुख्य परीक्षा हुई।',
        'साक्षी की मुख्य परीक्षा हुई।',
        0,
      ),
    ], []);
    final original = PairviAiCase([
      const PairviAiValue('crime_no', '41/2026', '41/2026', 0),
      ...selected.fields,
    ], const []);
    await _returnProposal(tester, original: original, selected: selected);
    expect(closed, isFalse);
    await _confirmCaseIdentity(tester);
    expect(closed, isFalse);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('hearing-note')))
          .controller!
          .text,
      'साक्षी की मुख्य परीक्षा हुई।',
    );
    expect(
      tester
          .widget<AppChoiceGroup<String>>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is AppChoiceGroup<String> &&
                  widget.id == 'hearing.stage',
            ),
          )
          .value,
      'साक्ष्य',
    );
    await tester.tap(find.byKey(const ValueKey('hearing-save')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(saved!.caseId, _case.id);
    expect(saved!.hearingDate, '2026-12-10');
    expect(saved!.nextDate, '2026-12-20');
    expect(saved!.stage, 'साक्ष्य');
    expect(saved!.orderNote, 'साक्षी की मुख्य परीक्षा हुई।');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'oversized witness identity is rejected without partial filling',
    (tester) async {
      WitnessItem? saved;
      await _openEditor<WitnessItem>(
        tester,
        const CaseWitnessEditorDialog(caseItem: _case),
        (result) => saved = result,
      );
      await tester.enterText(
        find.byKey(const ValueKey('witness-identity')),
        'पहले दर्ज साक्षी',
      );
      await _openAi(tester, 'witness-ai-fill');
      final residence = List.filled(260, 'क').join();
      final station = List.filled(240, 'ख').join();
      final person = PairviAiPerson('witness', _witness.name, [
        PairviAiValue('residence', residence, residence, 0),
        PairviAiValue('person_police_station', station, station, 0),
      ]);
      final proposal = PairviAiCase(const [], [person]);
      await _returnProposal(
        tester,
        original: proposal,
        selected: proposal,
        expectedRejection: find.textContaining('पहचान बहुत लंबी'),
      );
      expect(find.textContaining('पहचान बहुत लंबी'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pairvi-ai-form-confirm')),
        findsNothing,
      );
      expect(find.text('पहले दर्ज साक्षी'), findsOneWidget);
      expect(saved, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('archived case cannot open AI or save either entry dialog', (
    tester,
  ) async {
    final archived = _case.copyWith(archivedAtUtc: '2026-12-01T00:00:00Z');
    for (final witness in [true, false]) {
      final kind = witness ? 'witness' : 'hearing';
      await _openEditor<Object>(
        tester,
        witness
            ? CaseWitnessEditorDialog(caseItem: archived)
            : CaseHearingEditorDialog(caseItem: archived),
        (_) {},
      );
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(ValueKey('$kind-ai-fill')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(ValueKey('$kind-save')))
            .onPressed,
        isNull,
      );
      expect(find.byType(PairviAiScreen), findsNothing);
      await tester.tap(find.text('रद्द'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
