import 'package:court_pairvi_register/ui/app_choices.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const options = [
    AppChoiceOption(value: 'present', label: 'उपस्थित'),
    AppChoiceOption(value: 'absent', label: 'अनुपस्थित'),
  ];
  Finder choice(String field, String value) =>
      find.byKey(ValueKey('$field.option.$value'));

  testWidgets('Exclusive ticks require a choice and expose one checked state', (
    tester,
  ) async {
    String? value;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AppChoiceGroup<String>(
              id: 'attendance',
              label: 'उपस्थिति',
              options: options,
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    );
    expect(value, isNull);
    await tester.tap(choice('attendance', 'present'));
    await tester.pump();
    expect(value, 'present');
    await tester.tap(choice('attendance', 'absent'));
    await tester.pump();
    expect(value, 'absent');
    final present = tester
        .widget<Semantics>(choice('attendance', 'present'))
        .properties;
    final absent = tester
        .widget<Semantics>(choice('attendance', 'absent'))
        .properties;
    expect(present.checked, isFalse);
    expect(absent.checked, isTrue);
    expect(absent.inMutuallyExclusiveGroup, isTrue);
    expect(absent.identifier, 'attendance.option.absent');
    expect(absent.label, contains('अनुपस्थित'));
    await tester.tap(choice('attendance', 'absent'));
    await tester.pump();
    expect(
      value,
      'absent',
      reason: 'Required single choice cannot accidentally clear',
    );
  });

  testWidgets(
    'Optional ticks can clear and independent ticks do not overwrite',
    (tester) async {
      String? optional = 'present';
      var selected = <String>{};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ListView(
                children: [
                  AppChoiceGroup<String>(
                    id: 'optional',
                    label: 'वैकल्पिक',
                    options: options,
                    value: optional,
                    allowClear: true,
                    onChanged: (next) => setState(() => optional = next),
                  ),
                  AppMultiChoiceGroup<String>(
                    id: 'independent',
                    label: 'अलग विकल्प',
                    options: options,
                    values: selected,
                    onChanged: (next) => setState(() => selected = next),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(choice('optional', 'present'));
      await tester.pump();
      expect(optional, isNull);
      await tester.tap(choice('independent', 'present'));
      await tester.pump();
      expect(selected, {'present'});
      await tester.tap(choice('independent', 'absent'));
      await tester.pump();
      expect(selected, {'present', 'absent'});
      await tester.tap(choice('independent', 'present'));
      await tester.pump();
      expect(selected, {'absent'});
    },
  );

  testWidgets('Disabled choices cannot change even on a large tap target', (
    tester,
  ) async {
    String? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppChoiceGroup<String>(
            id: 'locked',
            label: 'बंद',
            options: const [
              AppChoiceOption(
                value: 'locked',
                label: 'बंद विकल्प',
                enabled: false,
              ),
            ],
            value: null,
            onChanged: (next) => changed = next,
          ),
        ),
      ),
    );
    final finder = choice('locked', 'locked');
    expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
    await tester.tap(finder, warnIfMissed: false);
    expect(changed, isNull);
    expect(tester.widget<Semantics>(finder).properties.enabled, isFalse);
  });

  testWidgets('Long list supports search, cancel and explicit clear', (
    tester,
  ) async {
    String? value = '0';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AppChoiceField<String>(
              id: 'court',
              label: 'न्यायालय',
              value: value,
              allowClear: true,
              options: [
                for (var i = 0; i < 12; i++)
                  AppChoiceOption(value: '$i', label: 'न्यायालय $i'),
              ],
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('court.open')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('court.search')),
      'न्यायालय 11',
    );
    await tester.pumpAndSettle();
    await tester.tap(choice('court', '11'));
    await tester.pumpAndSettle();
    expect(value, '11');
    await tester.tap(find.byKey(const ValueKey('court.open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('court.cancel')));
    await tester.pumpAndSettle();
    expect(value, '11');
    await tester.tap(find.byKey(const ValueKey('court.open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('court.clear')));
    await tester.pumpAndSettle();
    expect(value, isNull);
  });

  testWidgets('Long choice search remains scrollable above a tall keyboard', (
    tester,
  ) async {
    int? value;
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              AppChoiceField<int>(
                id: 'keyboard',
                label: 'न्यायालय',
                value: null,
                options: [
                  for (var i = 0; i < 8; i++)
                    AppChoiceOption(value: i, label: 'न्यायालय $i'),
                ],
                onChanged: (next) => value = next,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('keyboard.open')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('keyboard.search')),
      'न्यायालय 7',
    );
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final sheetScroll = find
        .descendant(
          of: find.byKey(const ValueKey('keyboard.list')),
          matching: find.byType(Scrollable),
        )
        .first;
    expect(tester.getSize(sheetScroll).height, greaterThan(0));
    // The small viewport can lazily unmount the search field. Scroll through
    // the actual sheet instead of requiring every off-screen child to exist.
    await tester.scrollUntilVisible(
      choice('keyboard', '7'),
      48,
      scrollable: sheetScroll,
    );
    // A zero-duration ensureVisible updates the scroll position before the
    // render boxes get their next layout. Finish that frame before hit testing.
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(choice('keyboard', '7')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    expect(choice('keyboard', '7').hitTestable(), findsOneWidget);
    await tester.tap(choice('keyboard', '7'));
    await tester.pumpAndSettle();
    expect(value, 7);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'Hindi labels fit narrow large-text ${brightness.name} layout',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: brightness == Brightness.dark
                ? AppTheme.dark
                : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  AppChoiceGroup<String>(
                    id: 'large',
                    label: 'न्यायालय की कार्यवाही की स्थिति',
                    options: const [
                      AppChoiceOption(
                        value: 'exempted',
                        label: 'हाजिरी माफ की गई',
                        description: 'मूल कार्यवाही से मिलाकर स्थिति चुनें',
                      ),
                    ],
                    value: null,
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(choice('large', 'exempted')).height,
          greaterThanOrEqualTo(48),
        );
      },
    );
  }
}
