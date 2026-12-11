import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/pairvi_task.dart';
import 'package:court_pairvi_register/screens/case_hearing_editor_dialog.dart';
import 'package:court_pairvi_register/screens/case_witness_editor_dialog.dart';
import 'package:court_pairvi_register/screens/pairvi_task_editor_dialog.dart';
import 'package:court_pairvi_register/ui/app_choices.dart';
import 'package:court_pairvi_register/utils/constants.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CaseModel _caseForToday() => CaseModel(
  id: 7,
  mukadmaNo: '123/2026',
  crimeNo: '41/2026',
  year: 2026,
  sections: '',
  parties: 'काल्पनिक पक्षकार',
  courtName: 'CJM',
  caseStage: 'हाज़िरी',
  nextDate: AppConstants.toYmd(DateTime.now().add(const Duration(days: 2))),
  fileCategory: 'General',
);

Future<void> _open<T>(
  WidgetTester tester,
  Widget editor,
  void Function(T?) onClosed,
) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.2)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            child: const Text('Open'),
            onPressed: () async => onClosed(
              await showDialog<T>(context: context, builder: (_) => editor),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

AppChoiceGroup<String> _group(WidgetTester tester, String id) =>
    tester.widget<AppChoiceGroup<String>>(
      find.byWidgetPredicate(
        (widget) => widget is AppChoiceGroup<String> && widget.id == id,
      ),
    );

Future<void> _choose(WidgetTester tester, String id, String value) async {
  final option = find.byKey(ValueKey('$id.option.$value'));
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'hearing ticks choose one stored stage and still require a note',
    (tester) async {
      HearingHistoryItem? saved;
      await _open<HearingHistoryItem>(
        tester,
        CaseHearingEditorDialog(caseItem: _caseForToday()),
        (value) => saved = value,
      );

      expect(
        _group(tester, 'hearing.stage').options.map((option) => option.value),
        AppConstants.stages,
      );
      await _choose(tester, 'hearing.stage', 'साक्ष्य');
      await _choose(tester, 'hearing.stage', 'बहस');
      expect(_group(tester, 'hearing.stage').value, 'बहस');
      expect(
        tester
            .widget<Semantics>(
              find.byKey(const ValueKey('hearing.stage.option.साक्ष्य')),
            )
            .properties
            .checked,
        isFalse,
      );
      expect(
        tester
            .widget<Semantics>(
              find.byKey(const ValueKey('hearing.stage.option.बहस')),
            )
            .properties
            .checked,
        isTrue,
      );
      expect(saved, isNull);

      await tester.tap(find.byKey(const ValueKey('hearing-save')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.text('कार्यवाही विवरण लिखें।'), findsOneWidget);
      final note = find.byKey(const ValueKey('hearing-note'));
      await tester.ensureVisible(note);
      await tester.enterText(note, 'बहस सुनी गई।');
      await tester.tap(find.byKey(const ValueKey('hearing-save')));
      await tester.pumpAndSettle();
      expect(saved!.stage, 'बहस');
      expect(saved!.orderNote, 'बहस सुनी गई।');
      expect(saved!.hearingDate, AppConstants.todayYmd());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'witness status ticks preserve explicit role until an order is chosen',
    (tester) async {
      WitnessItem? saved;
      await _open<WitnessItem>(
        tester,
        CaseWitnessEditorDialog(caseItem: _caseForToday()),
        (value) => saved = value,
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('witness.role')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.enterText(
        find.byKey(const ValueKey('witness-identity')),
        'रवि पिता मोहन निवासी ग्राम नमूना',
      );
      final role = find.byKey(const ValueKey('witness.role'));
      await tester.ensureVisible(role);
      await tester.enterText(role, 'विशेषज्ञ PW-9');
      await _choose(tester, 'witness.summon_status', 'समन जारी');
      await _choose(tester, 'witness.summon_status', 'तामील');
      expect(_group(tester, 'witness.summon_status').value, 'तामील');
      expect(
        tester.widget<TextFormField>(role).controller!.text,
        'विशेषज्ञ PW-9',
      );
      expect(_group(tester, 'witness.order_shortcut').value, isNull);
      expect(saved, isNull);
      await _choose(tester, 'witness.order_shortcut', 'PW-4');
      expect(tester.widget<TextFormField>(role).controller!.text, 'PW-4');
      await tester.tap(find.byKey(const ValueKey('witness-save')));
      await tester.pumpAndSettle();
      expect(saved!.summonStatus, 'तामील');
      expect(saved!.role, 'PW-4');
      expect(saved!.examStatus, 'अपरीक्षित');
      expect(saved!.details.relativeName, 'मोहन');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'task priority is exclusive and reminder is an independent tick',
    (tester) async {
      PairviTaskDraft? saved;
      final dueDate = AppConstants.toYmd(
        DateTime.now().add(const Duration(days: 2)),
      );
      await _open<PairviTaskDraft>(
        tester,
        PairviTaskEditorDialog(
          task: PairviTask(
            title: 'दस्तावेज तैयार करें',
            priority: 'normal',
            dueDate: dueDate,
          ),
        ),
        (value) => saved = value,
      );
      await _choose(tester, 'task.priority', 'high');
      await _choose(tester, 'task.priority', 'low');
      expect(_group(tester, 'task.priority').value, 'low');
      await _choose(tester, 'task.reminder', 'enabled');
      expect(_group(tester, 'task.priority').value, 'low');
      expect(find.byKey(const ValueKey('task.reminder_date')), findsOneWidget);
      await _choose(tester, 'task.reminder', 'enabled');
      expect(find.byKey(const ValueKey('task.reminder_date')), findsNothing);
      expect(saved, isNull);
      await tester.tap(find.byKey(const ValueKey('task-save')));
      await tester.pumpAndSettle();
      expect(saved!.title, 'दस्तावेज तैयार करें');
      expect(saved!.priority, 'low');
      expect(saved!.dueDate, dueDate);
      expect(saved!.reminderAtUtc, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
