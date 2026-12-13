import 'package:court_pairvi_register/models/dak_record.dart';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/ui/app_actions.dart';
import 'package:court_pairvi_register/ui/app_fields.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Preferences implements SecureValueStore {
  String? value;
  bool fail = false;
  @override
  Future<String?> read(String key) async {
    if (fail) throw StateError('storage unavailable');
    return value;
  }

  @override
  Future<void> write(String key, String next) async {
    if (fail) throw StateError('storage unavailable');
    value = next;
  }
}

void main() {
  test('Readable body and secondary text in both themes', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      expect(theme.textTheme.bodyMedium!.fontSize!, greaterThanOrEqualTo(16));
      expect(theme.textTheme.bodySmall!.fontSize!, greaterThanOrEqualTo(14));
      expect(theme.inputDecorationTheme.focusedBorder!.borderSide.width, 2);
    }
    for (final query in ['अक्षर', 'फ़ॉन्ट', 'font', 'text size']) {
      expect(AppActionRegistry.searchable(query).map((item) => item.id),
          contains('settings.open'));
    }
  });

  test('Extra-large preference survives reopening and scales only once', () async {
    final store = _Preferences();
    final settings = AppAppearance(store: store);
    final reopened = AppAppearance(store: store);
    await settings.setTextSize(AppTextSize.extraLarge);
    await reopened.load();
    expect(reopened.textSize.value, AppTextSize.extraLarge);
    const phone = TextScaler.linear(1.5);
    final scaled = appTextScaler(phone, reopened.textSize.value);
    expect(scaled.scale(16), closeTo(31.2, 0.001));
    expect(appTextScaler(scaled, reopened.textSize.value).scale(16),
        closeTo(31.2, 0.001));
    expect(appTextScaler(scaled, AppTextSize.normal).scale(16), 24);
    for (final appearance in [settings, reopened]) {
      appearance.mode.dispose();
      appearance.textSize.dispose();
    }
  });

  test(
    'Human action labels and aliases resolve to the same reviewed AI action',
    () {
      expect(
        AppActionRegistry.all.map((a) => a.id).toSet().length,
        AppActionRegistry.all.length,
      );
      for (final action in AppActionRegistry.all.where(
        (a) => a.aiActionName != null,
      )) {
        for (final phrase in [action.label, ...action.aliases]) {
          expect(
            PairviLocalCommands.interpret('$phrase।')?.action.name,
            action.aiActionName,
            reason: '${action.id}: $phrase',
          );
        }
      }
      expect(
        PairviLocalCommands.interpret('खोजें राम कुमार')?.query,
        'राम कुमार',
      );
      expect(
        PairviLocalCommands.interpret('बैकअप वापस लाएँ'),
        isNull,
        reason: 'A discoverable action must not grant AI restore execution',
      );
      expect(PairviLocalCommands.interpret('backup.restore'), isNull);
      for (final query in ['GD', 'जीडी', 'रोज़नामचा', 'daily report']) {
        expect(
          AppActionRegistry.searchable(query).map((action) => action.id),
          contains('gd.open'),
        );
      }
      expect(
        AppActionRegistry.byId('gd.open')!.aiActionName,
        isNull,
        reason: 'Finding GD reports must not authorize automated GD entry',
      );
      expect(PairviLocalCommands.interpret('GD में दर्ज करें'), isNull);
    },
  );

  test(
    'Field display translations leave storage and form allowlists unchanged',
    () {
      expect(
        AppFieldRegistry.all.map((field) => field.id).toSet().length,
        AppFieldRegistry.all.length,
      );
      expect(AppFieldRegistry.optionLabel('stage', 'आरोप'), 'आरोप निर्धारण');
      expect(PairviAiRegistry.normalize('stage', 'आरोप'), 'आरोप');
      expect(PairviAiRegistry.normalize('stage', 'आरोप निर्धारण'), 'आरोप');
      expect(PairviAiRegistry.normalize('stage', 'नई अज्ञात स्थिति'), isNull);
      final fromVisibleLabels = PairviLocalCommands.interpret(
        'कार्यवाही की स्थिति: आरोप निर्धारण\nकार्यवाही का विवरण: अगली तारीख पर सुनवाई',
        caseOnly: true,
        form: PairviAiForm.hearing,
      );
      expect(fromVisibleLabels?.cases.single.value('stage'), 'आरोप');
      expect(PairviAiRegistry.fieldsFor(PairviAiForm.task).keys.toSet(), {
        'task_title',
        'task_priority',
        'task_due_date',
      });
      for (final key in [
        ...PairviAiRegistry.fields.keys,
        ...PairviAiRegistry.extraFields.keys,
      ]) {
        expect(AppFieldRegistry.byId(key), isNotNull, reason: key);
        expect(PairviAiRegistry.label(key), AppFieldRegistry.label(key));
      }
    },
  );

  test(
    'DAK display labels cover every field while retaining case form boundaries',
    () {
      for (final key in DakRecord.fieldLabels.keys) {
        expect(AppFieldRegistry.byId(key), isNotNull, reason: key);
        expect(PairviAiRegistry.label(key), AppFieldRegistry.label(key));
      }
      expect(AppFieldRegistry.byId('court_name')!.type, AppFieldType.text);
      expect(AppFieldRegistry.byId('court')!.type, AppFieldType.choice);
      expect(AppFieldRegistry.byId('next_date')!.type, AppFieldType.date);
      expect(PairviAiRegistry.editableFields(PairviAiForm.dak), {
        ...DakRecord.fieldLabels.keys,
        'dak_category',
      });
      for (final category in DakCategory.values) {
        expect(
          AppFieldRegistry.optionLabel('dak_category', category.name),
          category.label,
        );
        expect(
          PairviAiRegistry.normalize(
            'dak_category',
            category.label,
            form: PairviAiForm.dak,
          ),
          category.name,
        );
        expect(
          PairviAiRegistry.normalize('dak_category', category.label),
          isNull,
        );
      }
      expect(
        PairviAiRegistry.editableFields(PairviAiForm.caseDraft),
        isNot(contains('applicant_name')),
      );
      expect(
        PairviAiRegistry.editableFields(PairviAiForm.caseDraft),
        isNot(contains('court_name')),
      );
    },
  );

  test(
    'Appearance persists choices; unknown values and read failures are safe',
    () async {
      final store = _Preferences();
      final settings = AppAppearance(store: store);
      await settings.setMode(ThemeMode.dark);
      expect(store.value, 'dark');
      final reopened = AppAppearance(store: store);
      await reopened.load();
      expect(reopened.mode.value, ThemeMode.dark);
      store.value = 'obsolete';
      await reopened.load();
      expect(reopened.mode.value, ThemeMode.system);
      store.fail = true;
      await reopened.load();
      expect(reopened.mode.value, ThemeMode.system);
      await expectLater(reopened.setMode(ThemeMode.light), throwsStateError);
      expect(
        reopened.mode.value,
        ThemeMode.system,
        reason: 'Failed write is not shown as saved',
      );
      settings.mode.dispose();
      reopened.mode.dispose();
    },
  );
}
