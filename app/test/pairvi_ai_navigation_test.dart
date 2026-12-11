import 'package:court_pairvi_register/main.dart';
import 'package:court_pairvi_register/models/witness_overview.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/screens/register_screen.dart';
import 'package:court_pairvi_register/screens/witness_overview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> proposeLocalCommand(WidgetTester tester, String command) async {
  await tester.tap(find.byTooltip('Pairvi AI'));
  await tester.pumpAndSettle();
  expect(find.byType(PairviAiScreen), findsOneWidget);
  await tester.enterText(find.byType(TextField), command);
  final local = find.text('स्थानीय निर्देश समझें');
  await tester.ensureVisible(local);
  await tester.tap(local);
  await tester.pumpAndSettle();
}

Future<void> confirmAction(WidgetTester tester, String label) async {
  final button = find.descendant(
    of: find.byType(FilledButton),
    matching: find.textContaining(label),
  );
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'AI navigation waits for confirmation and resets register views',
    (tester) async {
      // Database/plugin failures are handled by the existing home/register UI.
      // Navigation itself needs no private records, API key, or network call.
      await tester.pumpWidget(const MaterialApp(home: MainShell()));
      await tester.pumpAndSettle();

      await proposeLocalCommand(tester, 'अधूरे रिकॉर्ड');
      expect(find.byType(RegisterScreen), findsNothing);
      await confirmAction(tester, 'अधूरे रिकॉर्ड की जाँच');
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
    await tester.pumpAndSettle();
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
    await confirmAction(tester, 'रजिस्टर में खोजें');
    final filter = tester
        .widget<RegisterScreen>(find.byType(RegisterScreen))
        .initialFilter;
    expect(filter.search, '123/2026');
    expect(filter.preset, 'all');
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing-phone command opens the witness filter', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MainShell()));
    await tester.pumpAndSettle();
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
    await tester.enterText(find.byType(TextField), 'नया केस जोड़ें');
    final local = find.text('स्थानीय निर्देश समझें');
    await tester.ensureVisible(local);
    await tester.tap(local);
    await tester.pumpAndSettle();
    final proposal = find.descendant(
      of: find.byType(Card),
      matching: find.byType(ListTile),
    );

    Future<void> review() async {
      await tester.ensureVisible(proposal);
      await tester.tap(proposal);
      await tester.pumpAndSettle();
      await tester.tap(find.text('चुनी जानकारी फॉर्म में भेजें'));
      await tester.pumpAndSettle();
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
