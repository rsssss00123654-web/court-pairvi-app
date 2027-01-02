import 'package:flutter/material.dart';

import '../utils/secure_settings.dart';
import 'app_choices.dart';

/// Shared Hindi typography. Font sizes stay unscaled here; MediaQuery applies
/// the user's preference together with the platform accessibility scaler.
abstract final class HindTextTheme {
  static TextTheme forColors(ColorScheme colors) {
    TextStyle style(
      double size, {
      FontWeight weight = FontWeight.w400,
      Color? color,
    }) => TextStyle(
      fontFamily: 'Hind',
      fontSize: size,
      fontWeight: weight,
      height: 1.4,
      letterSpacing: 0,
      color: color ?? colors.onSurface,
    );

    return TextTheme(
      displayLarge: style(24, weight: FontWeight.w600),
      displayMedium: style(24, weight: FontWeight.w600),
      displaySmall: style(24, weight: FontWeight.w600),
      headlineLarge: style(20, weight: FontWeight.w600),
      headlineMedium: style(20, weight: FontWeight.w600),
      headlineSmall: style(20, weight: FontWeight.w600),
      titleLarge: style(20, weight: FontWeight.w600),
      titleMedium: style(18, weight: FontWeight.w600),
      titleSmall: style(16, weight: FontWeight.w600),
      bodyLarge: style(16),
      bodyMedium: style(16),
      bodySmall: style(14, color: colors.onSurfaceVariant),
      labelLarge: style(15, weight: FontWeight.w600),
      labelMedium: style(14, weight: FontWeight.w600),
      labelSmall: style(13, weight: FontWeight.w600),
    );
  }
}

class AppTheme {
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2457A6),
      brightness: brightness,
    );
    final textTheme = HindTextTheme.forColors(colors);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
      shape: WidgetStatePropertyAll(shape),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colors,
      fontFamily: 'Hind',
      textTheme: textTheme,
      scaffoldBackgroundColor: colors.surface,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
      elevatedButtonTheme: ElevatedButtonThemeData(style: buttonStyle),
      textButtonTheme: TextButtonThemeData(style: buttonStyle),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(48, 48))),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.surfaceContainerLow,
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        filled: true,
        fillColor: colors.surfaceContainerLowest,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.primary, width: 2),
        ),
        errorMaxLines: 4,
        helperMaxLines: 4,
        isDense: true,
        constraints: const BoxConstraints(minHeight: 48),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        labelStyle: textTheme.bodyLarge,
        floatingLabelStyle: textTheme.bodyLarge,
        hintStyle: textTheme.bodyLarge?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        helperStyle: textTheme.bodySmall,
        errorStyle: textTheme.bodySmall?.copyWith(color: colors.error),
        alignLabelWithHint: true,
      ),
      chipTheme: ChipThemeData(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        labelStyle: textTheme.bodyMedium,
        side: BorderSide(color: colors.outlineVariant),
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: 48,
        minVerticalPadding: 10,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        titleTextStyle: textTheme.bodyLarge,
        subtitleTextStyle: textTheme.bodySmall,
      ),
      navigationBarTheme: NavigationBarThemeData(
        indicatorColor: colors.primaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>((states) {
          final selected = states.contains(WidgetState.selected);
          return textTheme.labelSmall?.copyWith(
            color: selected ? colors.primary : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          );
        }),
      ),
      dividerTheme: DividerThemeData(color: colors.outlineVariant),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),
    );
  }
}

enum AppTextSize {
  small(0.9, 'छोटा'),
  normal(1, 'सामान्य'),
  large(1.15, 'बड़ा'),
  extraLarge(1.3, 'बहुत बड़ा');

  const AppTextSize(this.factor, this.label);

  final double factor;
  final String label;
}

/// Apply a preferred base font size before the platform's nonlinear scaling.
/// Reapplying the preference replaces it instead of multiplying it again.
TextScaler appTextScaler(TextScaler inherited, AppTextSize size) {
  final platform = inherited is _AppPreferenceTextScaler
      ? inherited.platform
      : inherited;
  if (size == AppTextSize.normal) return platform;
  return _AppPreferenceTextScaler(platform, size.factor);
}

class _AppPreferenceTextScaler extends TextScaler {
  const _AppPreferenceTextScaler(this.platform, this.factor);

  final TextScaler platform;
  final double factor;

  @override
  double scale(double fontSize) => platform.scale(fontSize * factor);

  // Legacy consumers need an estimate; actual text uses scale(fontSize).
  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _AppPreferenceTextScaler &&
      other.platform == platform &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(platform, factor);
}

/// Appearance is an optional preference; a failed read never blocks records.
class AppAppearance {
  AppAppearance({SecureValueStore? store})
    : _store = store ?? SecureSettings.valueStore;
  static final instance = AppAppearance();
  static const storageKey = 'ui_theme_mode_v1';
  static const textSizeStorageKey = 'ui_text_size_v1';
  final SecureValueStore _store;
  final mode = ValueNotifier<ThemeMode>(ThemeMode.system);
  final textSize = ValueNotifier<AppTextSize>(AppTextSize.normal);

  Future<void> load() async {
    try {
      final stored = await _store.read(storageKey).timeout(const Duration(seconds: 1));
      mode.value = ThemeMode.values.firstWhere(
        (value) => value.name == stored,
        orElse: () => ThemeMode.system,
      );
    } catch (_) {
      mode.value = ThemeMode.system;
    }
    // Preferences are independent: one failed read must not discard the other.
    try {
      final stored = await _store.read(textSizeStorageKey).timeout(const Duration(seconds: 1));
      textSize.value = AppTextSize.values.firstWhere(
        (value) => value.name == stored,
        orElse: () => AppTextSize.normal,
      );
    } catch (_) {
      textSize.value = AppTextSize.normal;
    }
  }

  Future<void> setMode(ThemeMode next) async {
    await _store.write(storageKey, next.name);
    mode.value = next;
  }

  Future<void> setTextSize(AppTextSize next) async {
    await _store.write(textSizeStorageKey, next.name);
    textSize.value = next;
  }
}

/// Place once in MaterialApp.builder, above the Navigator and its dialogs.
class AppTextPreference extends StatelessWidget {
  const AppTextPreference({super.key, required this.child, this.appearance});

  final Widget child;
  final AppAppearance? appearance;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppTextSize>(
    valueListenable: (appearance ?? AppAppearance.instance).textSize,
    child: child,
    builder: (context, size, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(textScaler: appTextScaler(media.textScaler, size)),
        child: child!,
      );
    },
  );
}

class AppAppearancePicker extends StatefulWidget {
  const AppAppearancePicker({super.key, this.appearance});

  final AppAppearance? appearance;

  @override
  State<AppAppearancePicker> createState() => _AppAppearancePickerState();
}

class _AppAppearancePickerState extends State<AppAppearancePicker> {
  bool _saving = false;
  String? _error;
  String? _textSizeError;

  AppAppearance get _appearance => widget.appearance ?? AppAppearance.instance;

  Future<void> _save(
    Future<void> Function() action, {
    bool textSize = false,
  }) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      if (textSize) {
        _textSizeError = null;
      } else {
        _error = null;
      }
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          const message = 'चयन सुरक्षित नहीं हुआ। फिर प्रयास करें।';
          if (textSize) {
            _textSizeError = message;
          } else {
            _error = message;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: _appearance.mode,
    builder: (context, mode, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<AppTextSize>(
          valueListenable: _appearance.textSize,
          builder: (context, size, _) => AppChoiceGroup<AppTextSize>(
            id: 'settings.text_size',
            label: 'अक्षरों का आकार',
            helperText: 'आकार चुनते ही पूरे ऐप में अक्षर बदलेंगे। फोन की सेटिंग भी लागू रहेगी।',
            errorText: _textSizeError,
            options: AppTextSize.values
                .map((size) => AppChoiceOption(value: size, label: size.label))
                .toList(),
            value: size,
            onChanged: _saving
                ? null
                : (value) {
                    if (value != null) {
                      _save(
                        () => _appearance.setTextSize(value),
                        textSize: true,
                      );
                    }
                  },
          ),
        ),
        const SizedBox(height: 12),
        AppTextPreference(
          appearance: _appearance,
          child: Builder(
            builder: (context) {
              final textTheme = Theme.of(context).textTheme;
              return Card(
                key: const ValueKey('settings.text_size.preview'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('चुने आकार का नमूना', style: textTheme.bodySmall),
                      const SizedBox(height: 4),
                      Text('मुकदमे की जानकारी', style: textTheme.titleLarge),
                      const SizedBox(height: 4),
                      const Text(
                        'अगली पेशी और साक्षी का विवरण यहाँ पढ़ें।',
                        key: ValueKey('settings.text_size.preview.body'),
                      ),
                      const SizedBox(height: 8),
                      const FilledButton(
                        onPressed: null,
                        child: Text('नमूना बटन'),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        AppChoiceGroup<ThemeMode>(
          id: 'settings.theme',
          label: 'ऐप का रूप',
          helperText: 'अपनी सुविधा के अनुसार चुनें',
          errorText: _error,
          options: const [
            AppChoiceOption(
              value: ThemeMode.system,
              label: 'फोन जैसा',
              description: 'फोन की हल्की या गहरी थीम अपनाएँ',
            ),
            AppChoiceOption(value: ThemeMode.light, label: 'हल्की थीम'),
            AppChoiceOption(value: ThemeMode.dark, label: 'गहरी थीम'),
          ],
          value: mode,
          onChanged: _saving
              ? null
              : (value) {
                  if (value != null) _save(() => _appearance.setMode(value));
                },
        ),
      ],
    ),
  );
}
