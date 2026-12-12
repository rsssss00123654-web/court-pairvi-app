import 'package:court_pairvi_register/models/pairvi_task.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/screens/pairvi_task_editor_dialog.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const existing = PairviTask(
    title: 'Original task',
    priority: 'low',
    dueDate: '2026-12-14',
    reminderAtUtc: '2026-12-13T03:30:00.000Z',
  );

  Future<void> openEditor(
    WidgetTester tester,
    void Function(PairviTaskDraft?) onClosed,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                onClosed(
                  await showDialog<PairviTaskDraft>(
                    context: context,
                    builder: (_) =>
                        const PairviTaskEditorDialog(task: existing),
                  ),
                );
              },
              child: const Text('Open task'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open task'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('task-ai-fill')));
    await tester.pumpAndSettle();
    expect(find.byType(PairviAiScreen), findsOneWidget);
    // Opening AI never preloads private task contents into the outbound text.
    final instruction = tester.widget<TextField>(find.byType(TextField));
    expect(instruction.controller!.text, isEmpty);
  }

  testWidgets('cancelled AI leaves task fields and reminder unchanged', (
    tester,
  ) async {
    PairviTaskDraft? saved;
    await openEditor(tester, (result) => saved = result);
    Navigator.of(tester.element(find.byType(PairviAiScreen))).pop();
    await tester.pumpAndSettle();

    expect(saved, isNull);
    expect(find.text('Original task'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('task-save')));
    await tester.pumpAndSettle();
    expect(saved!.title, existing.title);
    expect(saved!.priority, existing.priority);
    expect(saved!.dueDate, existing.dueDate);
    expect(saved!.reminderAtUtc, existing.reminderAtUtc);
  });

  testWidgets(
    'reviewed AI fills task draft and preserves the manual reminder',
    (tester) async {
      PairviTaskDraft? saved;
      await openEditor(tester, (result) => saved = result);
      const proposal = PairviAiCase([
        PairviAiValue(
          'task_title',
          'Prepare witness list',
          'Prepare witness list',
          0,
        ),
        PairviAiValue('task_priority', 'high', 'high', 0),
        PairviAiValue('task_due_date', '2026-12-21', '2026-12-21', 0),
      ], []);
      // Stand in for the evidence-reviewed result of the separate AI screen;
      // no live model call, private data upload, or speech plugin is used here.
      Navigator.of(tester.element(find.byType(PairviAiScreen))).pop(
        const PairviAiScreenResult(
          PairviAiPlan(PairviAiAction.caseDraft, cases: [proposal]),
          selection: PairviAiSelection(proposal, proposal, cloud: false),
        ),
      );
      final confirm = find.byKey(const ValueKey('pairvi-ai-form-confirm'));
      // The task remains busy until this confirmation completes, so its
      // progress indicator keeps animating behind the dialog. Wait for the
      // review route itself instead of waiting for every animation to stop.
      for (var frame = 0; frame < 20 && confirm.evaluate().isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(confirm, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));

      expect(saved, isNull);
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(
        saved,
        isNull,
        reason: 'AI must not save or close the task editor',
      );
      expect(find.text('Prepare witness list'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('task-save')));
      await tester.pumpAndSettle();
      expect(saved!.title, 'Prepare witness list');
      expect(saved!.priority, 'high');
      expect(saved!.dueDate, '2026-12-21');
      expect(saved!.reminderAtUtc, existing.reminderAtUtc);
    },
  );
}
