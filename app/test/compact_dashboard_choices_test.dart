import 'package:court_pairvi_register/models/pairvi_task.dart';
import 'package:court_pairvi_register/screens/home_screen.dart';
import 'package:court_pairvi_register/screens/pairvi_task_editor_dialog.dart';
import 'package:court_pairvi_register/ui/app_action_tile.dart';
import 'package:court_pairvi_register/ui/app_choices.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpSurface(
  WidgetTester tester,
  Widget child, {
  double width = 400,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: child),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

HomeScreen dashboard(ValueChanged<String> onAction) => HomeScreen(
  onOpenRegister: (_) => onAction('register.open'),
  onAddCase: () => onAction('case.create'),
  onEditCase: (_) => onAction('case.edit'),
  onOpenCalendar: () => onAction('calendar.open'),
  onAddWitness: () => onAction('witness.add'),
  onAddHearingEntry: () => onAction('hearing.add'),
  onSearch: () => onAction('case.search'),
  onOpenReports: () => onAction('report.open'),
  onOpenPendingSummons: () => onAction('summons.pending'),
  onOpenBackup: () => onAction('backup.open'),
  onOpenAi: () => onAction('ai.open'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const databaseChannel = MethodChannel('com.davidmartos96.sqflite_sqlcipher');
  setUp(() {
    // Layout/action tests do not need private records or a host database.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseChannel, (_) async {
          throw PlatformException(code: 'test-database-unavailable');
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseChannel, null);
  });

  const actions = [
    'case.create',
    'witness.add',
    'hearing.add',
    'ai.open',
    'case.search',
    'summons.pending',
    'report.open',
    'backup.open',
  ];
  for (final layout in const [
    (width: 320.0, scale: 1.0, columns: 1),
    (width: 480.0, scale: 1.0, columns: 2),
    (width: 1000.0, scale: 1.0, columns: 3),
    (width: 400.0, scale: 2.0, columns: 1),
  ]) {
    testWidgets(
      'dashboard fits ${layout.columns} columns at ${layout.width}/${layout.scale}',
      (tester) async {
        await pumpSurface(
          tester,
          dashboard((_) {}),
          width: layout.width,
          scale: layout.scale,
        );
        final tiles = tester
            .widgetList<AppActionTile>(find.byType(AppActionTile))
            .toList();
        expect(tiles.map((tile) => tile.action.id), actions);
        final first = tester.getRect(find.byKey(ValueKey(actions.first)));
        final sameRow = actions
            .where(
              (id) =>
                  (tester.getRect(find.byKey(ValueKey(id))).top - first.top)
                      .abs() <
                  1,
            )
            .length;
        expect(sameRow, layout.columns);
        for (final tile in tiles) {
          final target = find.byKey(ValueKey(tile.action.id));
          expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
          final label = find.descendant(
            of: target,
            matching: find.text(tile.action.label),
          );
          final paragraph = tester.renderObject<RenderParagraph>(label);
          // A selected word must not be split across multiple display lines.
          // This uses rendered geometry rather than repeating the fit algorithm.
          for (final word in RegExp(r'\S+').allMatches(tile.action.label)) {
            final boxes = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: word.start, extentOffset: word.end),
            );
            expect(
              boxes.map((box) => box.top.round()).toSet().length,
              lessThanOrEqualTo(1),
              reason: '${word.group(0)} broke inside ${tile.action.id}',
            );
          }
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('compact action tiles retain every real dashboard callback', (
    tester,
  ) async {
    final opened = <String>[];
    await pumpSurface(tester, dashboard(opened.add), width: 480);
    for (final id in actions) {
      final tile = find.byKey(ValueKey(id));
      await Scrollable.ensureVisible(tester.element(tile), alignment: .5);
      await tester.pump();
      expect(tile.hitTestable(), findsOneWidget);
      await tester.tap(tile);
      await tester.pump();
    }
    expect(opened, actions);
    expect(tester.takeException(), isNull);
  });

  const short = [
    AppChoiceOption(value: true, label: 'हाँ'),
    AppChoiceOption(value: false, label: 'नहीं'),
  ];
  Finder answer(bool value) =>
      find.byKey(ValueKey('compact-answer.option.$value'));
  testWidgets(
    'short ticks use two columns without changing exclusive selection',
    (tester) async {
      bool? selected;
      await pumpSurface(
        tester,
        Padding(
          padding: const EdgeInsets.all(12),
          child: StatefulBuilder(
            builder: (context, update) => AppChoiceGroup<bool>(
              id: 'compact-answer',
              label: 'समन मिला?',
              options: short,
              value: selected,
              onChanged: (value) => update(() => selected = value),
            ),
          ),
        ),
      );
      final yes = tester.getRect(answer(true)),
          no = tester.getRect(answer(false));
      expect(yes.top, no.top);
      expect(yes.right, lessThan(no.left));
      expect(yes.height, greaterThanOrEqualTo(48));
      expect(no.height, greaterThanOrEqualTo(48));
      final group = tester.renderObject<RenderBox>(
        find.byType(AppChoiceGroup<bool>),
      );
      final width = group.size.width;
      // Dialogs ask for height as well as width. A finite-width wrapper around
      // LayoutBuilder would still fail these intrinsic-height queries.
      expect(group.getMinIntrinsicWidth(double.infinity).isFinite, isTrue);
      expect(group.getMaxIntrinsicWidth(double.infinity).isFinite, isTrue);
      expect(group.getMinIntrinsicHeight(width).isFinite, isTrue);
      expect(group.getMaxIntrinsicHeight(width).isFinite, isTrue);
      final drySize = group.getDryLayout(BoxConstraints(maxWidth: width));
      expect(drySize.height, group.getMaxIntrinsicHeight(width));
      expect(drySize.width, width);
      await tester.tap(answer(true));
      await tester.pump();
      await tester.tap(answer(false));
      await tester.pump();
      expect(selected, isFalse);
      expect(
        tester.widget<Semantics>(answer(true)).properties.checked,
        isFalse,
      );
      expect(
        tester.widget<Semantics>(answer(false)).properties.checked,
        isTrue,
      );
      expect(
        tester
            .widget<Semantics>(answer(false))
            .properties
            .inMutuallyExclusiveGroup,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final layout in const [
    (name: 'narrow', width: 320.0, scale: 1.0, description: false),
    (
      name: 'large accessibility text',
      width: 400.0,
      scale: 2.0,
      description: false,
    ),
    (name: 'explanations', width: 400.0, scale: 1.0, description: true),
  ]) {
    testWidgets('${layout.name} choices keep full-width rows', (tester) async {
      await pumpSurface(
        tester,
        Padding(
          padding: const EdgeInsets.all(12),
          child: AppChoiceGroup<bool>(
            id: 'compact-answer',
            label: 'समन मिला?',
            value: null,
            options: layout.description
                ? const [
                    AppChoiceOption(
                      value: true,
                      label: 'हाँ',
                      description: 'मूल कार्यवाही से मिलाकर विकल्प चुनें',
                    ),
                    AppChoiceOption(value: false, label: 'नहीं'),
                  ]
                : short,
            onChanged: (_) {},
          ),
        ),
        width: layout.width,
        scale: layout.scale,
      );
      final yes = tester.getRect(answer(true)),
          no = tester.getRect(answer(false));
      expect(yes.left, no.left);
      expect(no.top, greaterThanOrEqualTo(yes.bottom));
      expect(yes.height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'real scrollable task dialog measures choices and saves only explicitly',
    (tester) async {
      PairviTaskDraft? saved;
      await pumpSurface(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              saved = await showDialog<PairviTaskDraft>(
                context: context,
                builder: (_) => PairviTaskEditorDialog(
                  task: PairviTask(
                    title: 'सुनवाई की तैयारी',
                    priority: 'normal',
                    dueDate: '2026-12-16',
                  ),
                ),
              );
            },
            child: const Text('विकल्प खोलें'),
          ),
        ),
        width: 800,
      );
      await tester.tap(find.text('विकल्प खोलें'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final priority = tester.renderObject<RenderBox>(
        find.byWidgetPredicate(
          (widget) =>
              widget is AppChoiceGroup<String> && widget.id == 'task.priority',
        ),
      );
      final intrinsicHeight = priority.getMaxIntrinsicHeight(
        priority.size.width,
      );
      expect(intrinsicHeight.isFinite, isTrue);
      expect(intrinsicHeight, greaterThanOrEqualTo(48));
      expect(
        priority
            .getDryLayout(BoxConstraints(maxWidth: priority.size.width))
            .height,
        intrinsicHeight,
      );
      final high = find.byKey(const ValueKey('task.priority.option.high'));
      final normal = find.byKey(const ValueKey('task.priority.option.normal'));
      expect(tester.getTopLeft(high).dy, tester.getTopLeft(normal).dy);
      final low = find.byKey(const ValueKey('task.priority.option.low'));
      await Scrollable.ensureVisible(tester.element(low), alignment: .5);
      await tester.pumpAndSettle();
      expect(low.hitTestable(), findsOneWidget);
      await tester.tap(low);
      await tester.pump();
      expect(tester.widget<Semantics>(low).properties.checked, isTrue);
      expect(saved, isNull);
      expect(find.byType(PairviTaskEditorDialog), findsOneWidget);
      final save = find.byKey(const ValueKey('task-save'));
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved!.priority, 'low');
      expect(saved!.title, 'सुनवाई की तैयारी');
      expect(saved!.dueDate, '2026-12-16');
      expect(saved!.reminderAtUtc, isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
