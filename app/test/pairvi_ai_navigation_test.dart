import 'package:court_pairvi_register/main.dart';
import 'package:court_pairvi_register/ui/app_actions.dart';
import 'package:court_pairvi_register/models/witness_overview.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/screens/register_screen.dart';
import 'package:court_pairvi_register/screens/witness_overview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  // Loading indicators can legitimately animate behind navigation. Wait for
  // the state being asserted, not for every animation in the app to stop.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  for (var frame = 0; frame < 40 && !ready(); frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(ready(), isTrue, reason: reason);
}

Future<void> scrollToAiControl(WidgetTester tester, Finder target) async {
  // Finish a possible route transition before finding its final viewport.
  // A closed review dialog can stop painting before its barrier is removed.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      180,
      scrollable: find
          .descendant(
            of: find.byType(PairviAiScreen),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 20,
    );
  }
  // Re-center after layout changes (for example a busy indicator disappearing).
  // The default edge alignment can leave the tile under the app bar.
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await pumpUntil(
    tester,
    () => target.hitTestable().evaluate().isNotEmpty,
    reason: 'AI control did not become visible',
  );
}

Future<void> proposeLocalCommand(WidgetTester tester, String command) async {
  await tester.tap(find.byTooltip('Pairvi AI'));
  final input = find.byKey(const ValueKey('pairvi-ai-input'));
  await pumpUntil(
    tester,
    () => input.hitTestable().evaluate().isNotEmpty,
    reason: 'AI input did not open',
  );
  expect(find.byType(PairviAiScreen), findsOneWidget);
  await tester.enterText(input, command);
  final send = find.byKey(const ValueKey('pairvi-ai-send'));
  await scrollToAiControl(tester, send);
  await tester.tap(send);
  await tester.pump();
  // Typed instructions still need explicit confirmation before navigation.
  final confirm = find.byKey(const ValueKey('pairvi-ai-confirm-action'));
  await scrollToAiControl(tester, confirm);
  expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
}

Future<void> confirmAction(WidgetTester tester, String label) async {
  final button = find.byKey(const ValueKey('pairvi-ai-confirm-action'));
  await scrollToAiControl(tester, button);
  expect(
    find.descendant(of: button, matching: find.textContaining(label)),
    findsOneWidget,
  );
  await tester.tap(button);
  await pumpUntil(
    tester,
    () => find.byType(PairviAiScreen).evaluate().isEmpty,
    reason: 'Confirmed navigation did not close the AI workspace',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const databaseChannel = MethodChannel('com.davidmartos96.sqflite_sqlcipher');
  setUp(() {
    // A deterministic unavailable database keeps these navigation tests out
    // of host filesystem/plugin initialization. The existing UI handles it.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseChannel, (_) async {
          throw PlatformException(code: 'test-database-unavailable');
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseChannel, null);
  });
  testWidgets('explicit today shortcut opens its destination directly', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await pumpUntil(
      tester,
      () => find.byTooltip('Pairvi AI').hitTestable().evaluate().isNotEmpty,
      reason: 'Main AI entry is unavailable',
    );
    await tester.tap(find.byTooltip('Pairvi AI'));
    final shortcut = find.byKey(const ValueKey('ai.command.hearing.today'));
    await pumpUntil(
      tester,
      () => shortcut.hitTestable().evaluate().isNotEmpty,
      reason: 'Today shortcut did not open',
    );
    await tester.tap(shortcut);
    await pumpUntil(
      tester,
      () => find.byType(PairviAiScreen).evaluate().isEmpty,
      reason: 'Explicit shortcut did not navigate directly',
    );
    expect(
      tester
          .widget<RegisterScreen>(find.byType(RegisterScreen))
          .initialFilter
          .preset,
      'today',
    );
    expect(
      find.byKey(const ValueKey('pairvi-ai-confirm-action')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'AI navigation waits for confirmation and resets register views',
    (tester) async {
      // Database/plugin failures are handled by the existing home/register UI.
      // Navigation itself needs no private records, API key, or network call.
      await tester.pumpWidget(const MaterialApp(home: MainShell()));
      await pumpUntil(
        tester,
        () => find.byTooltip('Pairvi AI').hitTestable().evaluate().isNotEmpty,
        reason: 'Main AI entry is unavailable',
      );

      await proposeLocalCommand(tester, 'अधूरे रिकॉर्ड');
      expect(find.byType(RegisterScreen), findsNothing);
      await confirmAction(tester, AppActionRegistry.label('case.incomplete'));
      final incomplete = tester.widget<RegisterScreen>(
        find.byType(RegisterScreen),
      );
      expect(incomplete.initialMissingOnly, isTrue);
      final missingChip = find.widgetWithText(FilterChip, 'अधूरी जानकारी');
      expect(tester.widget<FilterChip>(missingChip).selected, isTrue);

      await proposeLocalCommand(tester, 'रजिस्टर खोलें');
      await confirmAction(tester, 'रजिस्टर खोलें');
      final all = tester.widget<RegisterScreen>(find.byType(RegisterScreen));
      expect(all.initialMissingOnly, isFalse);
      expect(all.initialFilter.preset, 'all');
      expect(tester.widget<FilterChip>(missingChip).selected, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('today and explicit search commands use register filters', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await pumpUntil(
      tester,
      () => find.byTooltip('Pairvi AI').hitTestable().evaluate().isNotEmpty,
      reason: 'Main AI entry is unavailable',
    );
    await proposeLocalCommand(tester, 'आज की पेशियाँ');
    await confirmAction(tester, 'आज की पेशियाँ');
    expect(
      tester
          .widget<RegisterScreen>(find.byType(RegisterScreen))
          .initialFilter
          .preset,
      'today',
    );

    await proposeLocalCommand(tester, 'खोजें: 123/2026');
    await confirmAction(tester, AppActionRegistry.label('case.search'));
    final filter = tester
        .widget<RegisterScreen>(find.byType(RegisterScreen))
        .initialFilter;
    expect(filter.search, '123/2026');
    expect(filter.preset, 'all');

    // The displayed search action opens a clean register even without a query.
    await proposeLocalCommand(tester, AppActionRegistry.label('case.search'));
    await confirmAction(tester, AppActionRegistry.label('case.search'));
    expect(
      tester
          .widget<RegisterScreen>(find.byType(RegisterScreen))
          .initialFilter
          .search,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing-phone command opens the witness filter', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await pumpUntil(
      tester,
      () => find.byTooltip('Pairvi AI').hitTestable().evaluate().isNotEmpty,
      reason: 'Main AI entry is unavailable',
    );
    await proposeLocalCommand(tester, 'बिना मोबाइल वाले साक्षी');
    await confirmAction(tester, 'बिना मोबाइल वाले साक्षी');
    expect(
      tester
          .widget<WitnessOverviewScreen>(find.byType(WitnessOverviewScreen))
          .initialMissingPhoneOnly,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a case proposal stays reviewable until its form was saved', (
    tester,
  ) async {
    var saved = false;
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PairviAiScreen(
          onOpenCase: (_) async {
            opens++;
            return saved;
          },
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('pairvi-ai-input')),
      'नया केस जोड़ें',
    );
    final send = find.byKey(const ValueKey('pairvi-ai-send'));
    await scrollToAiControl(tester, send);
    await tester.tap(send);
    await tester.pump();
    final proposal = find.byKey(const ValueKey('pairvi-ai-proposal-1-0'));

    Future<void> review() async {
      await scrollToAiControl(tester, proposal);
      await tester.tap(proposal);
      final confirm = find.text('चुनी जानकारी फॉर्म में भेजें');
      await pumpUntil(
        tester,
        () => confirm.hitTestable().evaluate().isNotEmpty,
        reason: 'Case review did not open',
      );
      final previousOpens = opens;
      await tester.tap(confirm);
      await pumpUntil(
        tester,
        () => opens == previousOpens + 1 && confirm.evaluate().isEmpty,
        reason: 'Case form callback did not finish',
      );
      await scrollToAiControl(tester, proposal);
    }

    await review();
    expect(opens, 1);
    expect(tester.widget<ListTile>(proposal).enabled, isTrue);
    saved = true;
    await review();
    expect(opens, 2);
    expect(tester.widget<ListTile>(proposal).enabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  test('witness mobile filter reads only its dedicated phone field', () {
    final row = <String, Object?>{
      'id': 1,
      'case_id': 3,
      'name': 'काल्पनिक साक्षी PNO 123456789',
      'mukadma_no': '123/2026',
      'disposal_status': 'लंबित',
    };
    expect(WitnessOverview.fromMap(row).missingPhone, isTrue);
    expect(
      WitnessOverview.fromMap({...row, 'phone': '  '}).missingPhone,
      isTrue,
    );
    final withPhone = WitnessOverview.fromMap({...row, 'phone': '9123456789'});
    expect(withPhone.phone, '9123456789');
    expect(withPhone.missingPhone, isFalse);
  });
}
