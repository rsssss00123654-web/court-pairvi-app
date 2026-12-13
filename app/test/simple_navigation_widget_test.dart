import 'package:court_pairvi_register/main.dart';
import 'package:court_pairvi_register/screens/calendar_screen.dart';
import 'package:court_pairvi_register/screens/dak_screen.dart';
import 'package:court_pairvi_register/screens/gd_screen.dart';
import 'package:court_pairvi_register/screens/home_screen.dart';
import 'package:court_pairvi_register/screens/officer_report_screen.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/screens/register_screen.dart';
import 'package:court_pairvi_register/ui/app_choices.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:court_pairvi_register/utils/constants.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> waitFor(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
}) async {
  // Database unavailability may leave a loading indicator animating. Wait for
  // the actual route/control instead of waiting for every animation to end.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  for (var attempt = 0; attempt < 30 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(condition(), isTrue, reason: reason);
}

Future<void> reveal(
  WidgetTester tester,
  Finder target, {
  Finder? surface,
}) async {
  if (target.evaluate().isEmpty) {
    final scrollable = surface == null
        ? find.byType(Scrollable).last
        : find.descendant(of: surface, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(
      target,
      220,
      scrollable: scrollable,
      maxScrolls: 30,
    );
  } else {
    await tester.ensureVisible(target);
  }
  await waitFor(
    tester,
    () => target.hitTestable().evaluate().isNotEmpty,
    reason: 'Requested control was not reachable by scrolling',
  );
}

Future<void> pumpPhone(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(1.6)),
        child: child!,
      ),
      home: child,
    ),
  );
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const databaseChannel = MethodChannel('com.davidmartos96.sqflite_sqlcipher');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseChannel, (_) async {
          throw PlatformException(code: 'test-database-unavailable');
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseChannel, null);
  });

  testWidgets('Home opens text size directly on a narrow phone', (tester) async {
    await pumpPhone(tester, const MainShell());
    await tester.tap(find.byKey(const ValueKey('home-appearance')));
    await waitFor(
      tester,
      () => find.byType(AppAppearancePicker).evaluate().isNotEmpty,
      reason: 'Home appearance shortcut did not open',
    );
    expect(find.text('अक्षरों का आकार'), findsOneWidget);
    expect(find.text('बहुत बड़ा'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar refresh is safe after its shell instance is replaced', (
    tester,
  ) async {
    await pumpPhone(tester, CalendarScreen(onDataChanged: () {}));
    await reveal(
      tester,
      find.text('इस महीने की सूची नहीं खुली।'),
      surface: find.byType(CalendarScreen),
    );
    // Detail routes retain the same refresh callback across multiple edits.
    // Capture it through the retry control, then simulate the shell replacing
    // this calendar while a detail route still holds that callback.
    final refresh = tester
        .widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'फिर कोशिश करें'),
        )
        .onPressed!;
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    refresh();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('labeled routes remain reachable on a narrow large-text phone', (
    tester,
  ) async {
    await pumpPhone(tester, const MainShell());
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(6));
    expect(
      Theme.of(tester.element(find.byType(MainShell))).brightness,
      Brightness.dark,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('nav-dak')));
    await waitFor(
      tester,
      () => find.byType(DakScreen).evaluate().isNotEmpty,
      reason: 'Dedicated Dak destination did not open',
    );
    expect(tester.widget<DakScreen>(find.byType(DakScreen)).embedded, isTrue);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('nav-more')));
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('screen-more')).evaluate().isNotEmpty,
      reason: 'More routes did not open',
    );
    final report = find.byKey(const ValueKey('report.open'));
    await reveal(
      tester,
      report,
      surface: find.byKey(const ValueKey('screen-more')),
    );
    await tester.tap(report);
    await waitFor(
      tester,
      () => find.byType(OfficerReportScreen).evaluate().isNotEmpty,
      reason: 'Report route was lost from the simplified navigation',
    );
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await waitFor(
      tester,
      () => find
          .byKey(const ValueKey('screen-more'))
          .hitTestable()
          .evaluate()
          .isNotEmpty,
      reason: 'More routes did not return after closing reports',
    );

    final appearance = find.byKey(const ValueKey('settings.open'));
    await reveal(
      tester,
      appearance,
      surface: find.byKey(const ValueKey('screen-more')),
    );
    await tester.tap(appearance);
    await waitFor(
      tester,
      () => find.byType(AppAppearancePicker).evaluate().isNotEmpty,
      reason: 'Appearance choices are not reachable',
    );
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await waitFor(
      tester,
      () => find
          .byKey(const ValueKey('nav-calendar'))
          .hitTestable()
          .evaluate()
          .isNotEmpty,
      reason: 'Main destinations did not return',
    );

    await tester.tap(find.byKey(const ValueKey('nav-calendar')));
    await waitFor(
      tester,
      () => find.byType(CalendarScreen).evaluate().isNotEmpty,
      reason: 'Calendar destination did not open',
    );
    expect(
      tester.widget<CalendarScreen>(find.byType(CalendarScreen)).embedded,
      isTrue,
    );
    final now = DateTime.now();
    final first = AppConstants.toYmd(DateTime(now.year, now.month, 1));
    final date = find.byKey(ValueKey('calendar-day-$first'));
    await reveal(tester, date, surface: find.byType(CalendarScreen));
    await tester.tap(date);
    await tester.pump();
    expect(
      tester
          .widgetList<Semantics>(
            find.ancestor(of: date, matching: find.byType(Semantics)),
          )
          .any(
            (widget) =>
                widget.properties.selected == true &&
                (widget.properties.label ?? '').contains(
                  AppConstants.formatDisplayDate(first),
                ),
          ),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('nav-ai')));
    await waitFor(
      tester,
      () => find.byType(PairviAiScreen).evaluate().isNotEmpty,
      reason: 'Labeled assistant destination did not open',
    );
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await waitFor(
      tester,
      () => find.byType(PairviAiScreen).evaluate().isEmpty,
      reason: 'Assistant did not close on back',
    );
    expect(find.byType(CalendarScreen), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'global search discovers features and keeps case search explicit',
    (tester) async {
      await pumpPhone(tester, const MainShell());
      Future<void> openSearch() async {
        await tester.tap(find.byKey(const ValueKey('action-case.search')));
        await waitFor(
          tester,
          () => find
              .byKey(const ValueKey('global-search-input'))
              .hitTestable()
              .evaluate()
              .isNotEmpty,
          reason: 'Global search did not open',
        );
      }

      await openSearch();
      await tester.enterText(
        find.byKey(const ValueKey('global-search-input')),
        'कैलेंडर',
      );
      await tester.pump();
      final calendar = find.byKey(
        const ValueKey('global-search-action-calendar.open'),
      );
      await reveal(
        tester,
        calendar,
        surface: find.byKey(const ValueKey('global-search-dialog')),
      );
      await tester.tap(calendar);
      await waitFor(
        tester,
        () =>
            find.byType(CalendarScreen).evaluate().isNotEmpty &&
            find
                .byKey(const ValueKey('global-search-dialog'))
                .evaluate()
                .isEmpty,
        reason: 'Feature selection did not navigate to the calendar',
      );
      expect(find.byType(RegisterScreen), findsNothing);
      expect(tester.takeException(), isNull);

      await openSearch();
      await tester.enterText(
        find.byKey(const ValueKey('global-search-input')),
        'जीडी',
      );
      await tester.pump();
      final gd = find.byKey(const ValueKey('global-search-action-gd.open'));
      await reveal(
        tester,
        gd,
        surface: find.byKey(const ValueKey('global-search-dialog')),
      );
      await tester.tap(gd);
      await waitFor(
        tester,
        () => find.byType(GdScreen).evaluate().isNotEmpty,
        reason: 'GD report history is not discoverable from global search',
      );
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await waitFor(
        tester,
        () => find.byType(DakScreen).hitTestable().evaluate().isNotEmpty,
        reason: 'Closing GD must return to its parent Dak section',
      );
      expect(find.byType(NavigationDestination), findsNWidgets(6));

      await openSearch();
      await tester.enterText(
        find.byKey(const ValueKey('global-search-input')),
        '123/2026',
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('global-search-action-calendar.open')),
        findsNothing,
      );
      final cases = find.byKey(const ValueKey('global-search-cases'));
      await reveal(tester, cases);
      await tester.tap(cases);
      await waitFor(
        tester,
        () =>
            find.byType(RegisterScreen).evaluate().isNotEmpty &&
            find
                .byKey(const ValueKey('global-search-dialog'))
                .evaluate()
                .isEmpty,
        reason: 'Explicit case search did not open the register',
      );
      final filter = tester
          .widget<RegisterScreen>(find.byType(RegisterScreen))
          .initialFilter;
      expect(filter.search, '123/2026');
      expect(filter.preset, 'all');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('stage ticks retain stored filter values and reset cleanly', (
    tester,
  ) async {
    await pumpPhone(
      tester,
      Scaffold(
        body: RegisterScreen(
          initialFilter: const RegisterFilter(caseStage: 'हाज़िरी'),
          onDataChanged: () {},
        ),
      ),
    );
    final group = find.byWidgetPredicate(
      (widget) =>
          widget is AppChoiceGroup<String> && widget.id == 'register-stage',
    );
    Future<void> openFilters() async {
      final filter = find.byKey(const ValueKey('register-filters'));
      await reveal(tester, filter, surface: find.byType(RegisterScreen));
      await tester.tap(filter);
      await waitFor(
        tester,
        () => group.evaluate().isNotEmpty,
        reason: 'Visible stage choices did not open',
      );
    }

    await openFilters();
    expect(tester.widget<AppChoiceGroup<String>>(group).value, 'हाज़िरी');
    final evidence = find.byKey(
      const ValueKey('register-stage.option.साक्ष्य'),
    );
    await reveal(tester, evidence, surface: find.byType(AlertDialog));
    await tester.tap(evidence);
    await tester.pump();
    expect(tester.widget<AppChoiceGroup<String>>(group).value, 'साक्ष्य');
    await tester.tap(find.byKey(const ValueKey('register-apply-filters')));
    await waitFor(
      tester,
      () => group.evaluate().isEmpty,
      reason: 'Filter confirmation did not close',
    );

    await openFilters();
    expect(tester.widget<AppChoiceGroup<String>>(group).value, 'साक्ष्य');
    await tester.tap(find.widgetWithText(TextButton, 'रद्द'));
    await waitFor(
      tester,
      () => group.evaluate().isEmpty,
      reason: 'Filter dialog did not cancel',
    );
    final reset = find.byKey(const ValueKey('register-reset'));
    await reveal(tester, reset, surface: find.byType(RegisterScreen));
    await tester.tap(reset);
    await tester.pump();
    await openFilters();
    expect(tester.widget<AppChoiceGroup<String>>(group).value, isNull);
    expect(tester.takeException(), isNull);
  });
}
