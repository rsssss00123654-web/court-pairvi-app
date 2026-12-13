import 'package:court_pairvi_register/main.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PreferenceStore implements SecureValueStore {
  final values = <String, String>{};
  final failedReads = <String>{};
  bool failWrites = false;

  @override
  Future<String?> read(String key) async {
    if (failedReads.contains(key)) throw StateError('storage unavailable');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('storage unavailable');
    values[key] = value;
  }
}

class _NonlinearScaler extends TextScaler {
  const _NonlinearScaler();

  @override
  double scale(double fontSize) =>
      fontSize <= 16 ? fontSize * 2 : 32 + (fontSize - 16) * 1.25;

  @override
  double get textScaleFactor => 2;
}

AppAppearance _settings(_PreferenceStore store) {
  final settings = AppAppearance(store: store);
  addTearDown(() {
    settings.mode.dispose();
    settings.textSize.dispose();
  });
  return settings;
}

void _phone(WidgetTester tester, {double height = 800}) {
  tester.view.physicalSize = Size(320, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(
  AppAppearance appearance,
  Widget home, {
  TextScaler platform = const _NonlinearScaler(),
}) => MaterialApp(
  theme: AppTheme.light,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: platform),
    child: AppTextPreference(appearance: appearance, child: child!),
  ),
  home: home,
);

double _scaleAt(WidgetTester tester, String key, [double size = 14]) =>
    MediaQuery.textScalerOf(tester.element(find.byKey(ValueKey(key))))
        .scale(size);

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'text size persists independently of the existing theme preference',
    () async {
      final store = _PreferenceStore();
      final appearance = _settings(store);
      expect(appearance.textSize.value, AppTextSize.normal);
      expect(appearance.mode.value, ThemeMode.system);
      await appearance.setMode(ThemeMode.dark);
      await appearance.setTextSize(AppTextSize.large);

      expect(store.values, {
        AppAppearance.storageKey: 'dark',
        AppAppearance.textSizeStorageKey: 'large',
      });
      final reopened = _settings(store);
      await reopened.load();
      expect(reopened.mode.value, ThemeMode.dark);
      expect(reopened.textSize.value, AppTextSize.large);
      await reopened.setTextSize(AppTextSize.small);
      expect(reopened.mode.value, ThemeMode.dark);
      expect(store.values[AppAppearance.storageKey], 'dark');
    },
  );

  test(
    'invalid or unreadable text preferences fall back without losing theme',
    () async {
      final store = _PreferenceStore()
        ..values[AppAppearance.storageKey] = 'light'
        ..values[AppAppearance.textSizeStorageKey] = 'unknown';
      final appearance = _settings(store);
      await appearance.load();
      expect(appearance.textSize.value, AppTextSize.normal);
      expect(appearance.mode.value, ThemeMode.light);

      store.values[AppAppearance.textSizeStorageKey] = 'large';
      store.failedReads.add(AppAppearance.storageKey);
      await appearance.load();
      expect(appearance.mode.value, ThemeMode.system);
      expect(appearance.textSize.value, AppTextSize.large);

      store.failedReads
        ..clear()
        ..add(AppAppearance.textSizeStorageKey);
      await appearance.load();
      expect(appearance.mode.value, ThemeMode.light);
      expect(appearance.textSize.value, AppTextSize.normal);
    },
  );

  test('a failed preference write retains the last saved size', () async {
    final store = _PreferenceStore();
    final appearance = _settings(store);
    await appearance.setTextSize(AppTextSize.small);
    store.failWrites = true;
    await expectLater(
      appearance.setTextSize(AppTextSize.large),
      throwsStateError,
    );
    expect(appearance.textSize.value, AppTextSize.small);
    expect(store.values[AppAppearance.textSizeStorageKey], 'small');
  });

  test(
    'font preferences preserve nonlinear accessibility and never compound',
    () {
      const platform = _NonlinearScaler();
      for (final preference in AppTextSize.values) {
        final composed = appTextScaler(platform, preference);
        for (final size in [12.0, 14.0, 20.0, 24.0]) {
          expect(
            composed.scale(size),
            platform.scale(size * preference.factor),
          );
          expect(
            appTextScaler(composed, preference).scale(size),
            composed.scale(size),
          );
          expect(
            appTextScaler(composed, AppTextSize.small).scale(size),
            platform.scale(size * AppTextSize.small.factor),
          );
        }
        expect(appTextScaler(composed, AppTextSize.normal), same(platform));
      }
      final large = appTextScaler(platform, AppTextSize.large);
      expect(large.scale(12) / 12, isNot(large.scale(24) / 24));
    },
  );

  test(
    'both themes use professional Hindi sizes with accessible touch targets',
    () {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        final text = theme.textTheme;
        for (final (style, size) in [
          (text.titleLarge, 20),
          (text.titleMedium, 18),
          (text.titleSmall, 16),
          (text.bodyLarge, 16),
          (text.bodyMedium, 16),
          (text.bodySmall, 14),
          (text.labelLarge, 15),
          (text.labelMedium, 14),
          (text.labelSmall, 13),
          (text.displaySmall, 24),
        ]) {
          expect(style?.fontFamily, 'Hind');
          expect(style?.fontSize, size);
        }
        expect(theme.appBarTheme.titleTextStyle?.fontSize, 20);
        expect(
          theme.navigationBarTheme.labelTextStyle?.resolve({})?.fontSize,
          13,
        );
        expect(theme.inputDecorationTheme.labelStyle?.fontSize, 16);
        expect(theme.inputDecorationTheme.floatingLabelStyle?.fontSize, 16);
        expect(theme.inputDecorationTheme.errorStyle?.fontSize, 14);
        expect(theme.inputDecorationTheme.constraints?.minHeight, 48);
        for (final button in [
          theme.filledButtonTheme.style,
          theme.outlinedButtonTheme.style,
          theme.textButtonTheme.style,
          theme.elevatedButtonTheme.style,
          theme.iconButtonTheme.style,
        ]) {
          expect(
            button?.minimumSize?.resolve({})?.height,
            greaterThanOrEqualTo(48),
          );
          expect(
            button?.minimumSize?.resolve({})?.width,
            greaterThanOrEqualTo(48),
          );
        }
      }
    },
  );

  testWidgets('nested routes and rebuilds receive the text preference once', (
    tester,
  ) async {
    final appearance = _settings(_PreferenceStore());
    await appearance.setTextSize(AppTextSize.large);
    const platform = _NonlinearScaler();
    await tester.pumpWidget(
      _app(
        appearance,
        Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              key: const ValueKey('open-preview-route'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => AppTextPreference(
                    appearance: appearance,
                    child: const Scaffold(
                      body: Text(
                        'साक्षी का विवरण',
                        key: ValueKey('route-text'),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('खोलें', key: ValueKey('home-text')),
            ),
          ),
        ),
      ),
    );
    expect(_scaleAt(tester, 'home-text'), platform.scale(14 * 1.15));
    await _tap(tester, 'open-preview-route');
    expect(_scaleAt(tester, 'route-text'), platform.scale(14 * 1.15));
    await appearance.setTextSize(AppTextSize.small);
    await tester.pumpAndSettle();
    expect(_scaleAt(tester, 'route-text'), platform.scale(14 * .9));
    await appearance.setTextSize(AppTextSize.normal);
    await tester.pumpAndSettle();
    expect(_scaleAt(tester, 'route-text'), platform.scale(14));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '320px size picker previews saved sizes and reports write failures',
    (tester) async {
      _phone(tester);
      final store = _PreferenceStore();
      final appearance = _settings(store);
      await tester.pumpWidget(
        _app(
          appearance,
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: AppAppearancePicker(appearance: appearance),
            ),
          ),
          platform: TextScaler.linear(1.8),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'settings.text_size.option.AppTextSize.large');
      expect(appearance.textSize.value, AppTextSize.large);
      expect(store.values[AppAppearance.textSizeStorageKey], 'large');
      final preview = find.byKey(
        const ValueKey('settings.text_size.preview.body'),
      );
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      expect(
        _scaleAt(tester, 'settings.text_size.preview.body'),
        closeTo(14 * 1.15 * 1.8, .0001),
      );
      expect(tester.takeException(), isNull);

      store.failWrites = true;
      await _tap(tester, 'settings.text_size.option.AppTextSize.small');
      expect(appearance.textSize.value, AppTextSize.large);
      expect(
        find.text('चयन सुरक्षित नहीं हुआ। फिर प्रयास करें।'),
        findsOneWidget,
      );
      expect(
        _scaleAt(tester, 'settings.text_size.preview.body'),
        closeTo(14 * 1.15 * 1.8, .0001),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'startup recovery keeps saved appearance on a narrow large-text screen',
    (tester) async {
      _phone(tester, height: 480);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final originalMode = AppAppearance.instance.mode.value;
      final originalSize = AppAppearance.instance.textSize.value;
      addTearDown(() {
        AppAppearance.instance.mode.value = originalMode;
        AppAppearance.instance.textSize.value = originalSize;
      });
      AppAppearance.instance.mode.value = ThemeMode.dark;
      AppAppearance.instance.textSize.value = AppTextSize.large;
      await tester.pumpWidget(const StartupRecoveryBlockedApp());
      await tester.pumpAndSettle();
      final retry = find.text('फिर कोशिश करें');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      final context = tester.element(retry);
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(Theme.of(context).textTheme.bodyMedium?.fontFamily, 'Hind');
      expect(
        MediaQuery.textScalerOf(context).scale(14),
        closeTo(14 * 1.15 * 1.8, .0001),
      );
      final retryButton = find.ancestor(
        of: retry,
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      expect(
        tester.getSize(retryButton.first).height,
        greaterThanOrEqualTo(48),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
