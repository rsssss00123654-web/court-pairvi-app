import 'package:flutter/material.dart';

import '../utils/secure_settings.dart';
import 'app_choices.dart';

class AppTheme {
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2457A6),
      brightness: brightness,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      shape: WidgetStatePropertyAll(shape),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colors,
      fontFamily: 'Hind',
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
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        alignLabelWithHint: true,
      ),
      chipTheme: ChipThemeData(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        side: BorderSide(color: colors.outlineVariant),
      ),
      dividerTheme: DividerThemeData(color: colors.outlineVariant),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        centerTitle: false,
      ),
    );
  }
}

/// Appearance is an optional preference; a failed read never blocks records.
class AppAppearance {
  AppAppearance({SecureValueStore? store})
    : _store = store ?? SecureSettings.valueStore;
  static final instance = AppAppearance();
  static const storageKey = 'ui_theme_mode_v1';
  final SecureValueStore _store;
  final mode = ValueNotifier<ThemeMode>(ThemeMode.system);

  Future<void> load() async {
    try {
      final stored = await _store.read(storageKey);
      mode.value = ThemeMode.values.firstWhere(
        (value) => value.name == stored,
        orElse: () => ThemeMode.system,
      );
    } catch (_) {
      mode.value = ThemeMode.system;
    }
  }

  Future<void> setMode(ThemeMode next) async {
    await _store.write(storageKey, next.name);
    mode.value = next;
  }
}

class AppAppearancePicker extends StatefulWidget {
  const AppAppearancePicker({super.key});

  @override
  State<AppAppearancePicker> createState() => _AppAppearancePickerState();
}

class _AppAppearancePickerState extends State<AppAppearancePicker> {
  bool _saving = false;
  String? _error;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: AppAppearance.instance.mode,
    builder: (context, mode, _) => AppChoiceGroup<ThemeMode>(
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
          : (value) async {
              if (value == null) return;
              setState(() {
                _saving = true;
                _error = null;
              });
              try {
                await AppAppearance.instance.setMode(value);
              } catch (_) {
                if (mounted)
                  setState(
                    () => _error = 'चयन सुरक्षित नहीं हुआ। फिर प्रयास करें।',
                  );
              } finally {
                if (mounted) setState(() => _saving = false);
              }
            },
    ),
  );
}
