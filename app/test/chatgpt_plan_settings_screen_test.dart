import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/screens/chatgpt_plan_settings_screen.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_settings_screen.dart';
import 'package:court_pairvi_register/services/chatgpt_plan_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';

const _first = 'oaiapp_ui_first';
const _second = 'oaiapp_ui_second';
const _modelA = 'test-model-a';
const _modelB = 'test-model-b';

class _Settings {
  List<ChatGptPlanProfile> profiles = const [
    ChatGptPlanProfile(_first, 'first.account@example.invalid', true, true),
    ChatGptPlanProfile(_second, 'second.account@example.invalid', true, true),
  ];
  Map<String, List<ChatGptPlanModel>> catalogs = {
    _first: const [ChatGptPlanModel(_modelA, 'उदाहरण मॉडल A'), ChatGptPlanModel(_modelB, 'उदाहरण मॉडल B')],
    _second: const [ChatGptPlanModel('test-model-c', 'उदाहरण मॉडल C')],
  };
  ChatGptPlanSelection? saved;
  bool ignoreSave = false, failTest = false, failRead = false;
  int tests = 0, modelReads = 0;
  Completer<void>? testGate;

  late final actions = ChatGptPlanSettingsActions(
    profiles: () async => profiles,
    readSelection: () async {
      if (failRead) throw const PairviAiException('सुरक्षित चयन नहीं पढ़ा गया।', code: PairviAiErrorCode.storage);
      return saved;
    },
    signIn: ({profileId}) async => profileId ?? _first,
    models: (id) async { modelReads++; return catalogs[id] ?? []; },
    testAndSaveSelection: (id, model) async {
      tests++;
      await testGate?.future;
      if (failTest) throw const ChatGptPlanException('परीक्षण का जवाब अधूरा है।');
      final selection = ChatGptPlanSelection(id, model);
      if (!ignoreSave) saved = selection;
      return selection;
    },
    signOut: (id) async {
      profiles = [for (final profile in profiles)
        profile.id == id ? ChatGptPlanProfile(id, profile.email, false, false) : profile,
      ];
      if (saved?.id == id) saved = null;
      return true;
    },
  );
}

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async { values[key] = value; }
  @override
  Future<void> delete(String key) async { values.remove(key); }
}

Finder _id(String key) => find.byKey(ValueKey(key));

Future<void> _mount(WidgetTester tester, _Settings settings) async {
  await tester.pumpWidget(MaterialApp(home: ChatGptPlanSettingsScreen(actions: settings.actions)));
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, String key, {String list = 'chatgpt.plan.scroll'}) async {
  final target = _id(key);
  if (target.evaluate().isEmpty) {
    await tester.drag(_id(list), const Offset(0, 8000));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(target, 250, scrollable: find.descendant(of: _id(list), matching: find.byType(Scrollable)).first, maxScrolls: 60);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key, {String list = 'chatgpt.plan.scroll'}) async {
  await _reveal(tester, key, list: list);
  await tester.tap(_id(key));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String key, String value) async {
  await _reveal(tester, key);
  tester.widget<DropdownButtonFormField<String>>(_id(key)).onChanged!(value);
  await tester.pumpAndSettle();
}

Future<void> _ready(WidgetTester tester, {_Settings? settings, String model = _modelB}) async {
  if (settings?.saved == null) await _choose(tester, 'chatgpt.plan.account', _first);
  await _tap(tester, 'chatgpt.plan.models');
  await _choose(tester, 'chatgpt.plan.model', model);
}

void main() {
  testWidgets('explicit test-save persists account and model across reopen without restoring a fresh verification badge', (tester) async {
    final settings = _Settings();
    await _mount(tester, settings);
    await _choose(tester, 'chatgpt.plan.account', _first);
    await _tap(tester, 'chatgpt.plan.models');
    await _reveal(tester, 'chatgpt.plan.model');
    expect(tester.widget<DropdownButtonFormField<String>>(_id('chatgpt.plan.model')).initialValue, isNull);
    await _reveal(tester, 'chatgpt.plan.test');
    expect(tester.widget<FilledButton>(_id('chatgpt.plan.test')).onPressed, isNull);
    await _choose(tester, 'chatgpt.plan.model', _modelB);
    await _tap(tester, 'chatgpt.plan.test');
    expect(settings.saved!.id, _first);
    expect(settings.saved!.model, _modelB);
    expect(settings.tests, 1);
    await _reveal(tester, 'chatgpt.plan.verified');
    expect(_id('chatgpt.plan.verified'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _mount(tester, settings);
    final saved = _id('chatgpt.plan.saved');
    expect(find.descendant(of: saved, matching: find.textContaining('first.account@example.invalid')), findsOneWidget);
    expect(find.descendant(of: saved, matching: find.text('मॉडल: $_modelB')), findsOneWidget);
    expect(_id('chatgpt.plan.verified'), findsNothing);
    expect(settings.tests, 1);
    expect(settings.modelReads, 1, reason: 'Reopen reads local saved selection without contacting the model catalog');
    await _tap(tester, 'chatgpt.plan.models');
    await _reveal(tester, 'chatgpt.plan.model');
    expect(tester.widget<DropdownButtonFormField<String>>(_id('chatgpt.plan.model')).initialValue, _modelB);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing account or model remains unsaved and never substitutes the first returned model', (tester) async {
    final settings = _Settings()..saved = const ChatGptPlanSelection(_first, _modelA);
    await _mount(tester, settings);
    await _ready(tester, settings: settings);
    expect(settings.saved!.model, _modelA);
    expect(settings.tests, 0);
    await _reveal(tester, 'chatgpt.plan.unsaved');
    expect(_id('chatgpt.plan.unsaved'), findsOneWidget);
    await _choose(tester, 'chatgpt.plan.account', _second);
    await _tap(tester, 'chatgpt.plan.models');
    await _reveal(tester, 'chatgpt.plan.model');
    expect(tester.widget<DropdownButtonFormField<String>>(_id('chatgpt.plan.model')).initialValue, isNull);
    await _choose(tester, 'chatgpt.plan.model', 'test-model-c');
    expect(settings.saved!.id, _first);
    expect(settings.saved!.model, _modelA);
    expect(settings.tests, 0);
    expect(_id('chatgpt.plan.verified'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable saved model requires an explicit replacement and leaves persisted selection intact', (tester) async {
    final settings = _Settings()
      ..saved = const ChatGptPlanSelection(_first, 'old-model')
      ..catalogs[_first] = const [ChatGptPlanModel(_modelB, 'उदाहरण मॉडल B')];
    await _mount(tester, settings);
    await _tap(tester, 'chatgpt.plan.models');
    await _reveal(tester, 'chatgpt.plan.model');
    expect(tester.widget<DropdownButtonFormField<String>>(_id('chatgpt.plan.model')).initialValue, isNull);
    await _reveal(tester, 'chatgpt.plan.test');
    expect(tester.widget<FilledButton>(_id('chatgpt.plan.test')).onPressed, isNull);
    await _reveal(tester, 'chatgpt.plan.status');
    expect(find.textContaining('सुरक्षित मॉडल इस सूची में उपलब्ध नहीं है'), findsOneWidget);
    expect(settings.saved!.model, 'old-model');
    expect(settings.tests, 0);
  });

  testWidgets('failed inference and silently ignored persistence never claim a successful saved selection', (tester) async {
    for (final silent in [false, true]) {
      final settings = _Settings()
        ..saved = const ChatGptPlanSelection(_first, _modelA)
        ..failTest = !silent
        ..ignoreSave = silent;
      await tester.pumpWidget(const SizedBox());
      await _mount(tester, settings);
      await _ready(tester, settings: settings);
      await _tap(tester, 'chatgpt.plan.test');
      expect(settings.tests, 1);
      expect(settings.saved!.model, _modelA);
      expect(_id('chatgpt.plan.verified'), findsNothing);
      await _reveal(tester, 'chatgpt.plan.status');
      expect(find.textContaining(silent ? 'सुरक्षित होने की पुष्टि नहीं हुई' : 'परीक्षण का जवाब अधूरा'), findsOneWidget);
      await _reveal(tester, 'chatgpt.plan.model');
      expect(tester.widget<DropdownButtonFormField<String>>(_id('chatgpt.plan.model')).initialValue, _modelB, reason: 'Failure retains the draft choice for an explicit retry');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('same-frame test callbacks run once and a busy account change cannot redirect the save', (tester) async {
    final settings = _Settings()
      ..saved = const ChatGptPlanSelection(_first, _modelA)
      ..testGate = Completer<void>();
    await _mount(tester, settings);
    await _reveal(tester, 'chatgpt.plan.account');
    final changeAccount = tester.widget<DropdownButtonFormField<String>>(_id('chatgpt.plan.account')).onChanged!;
    await _ready(tester, settings: settings);
    await _reveal(tester, 'chatgpt.plan.test');
    final test = tester.widget<FilledButton>(_id('chatgpt.plan.test')).onPressed!;
    test(); test(); changeAccount(_second);
    await tester.pump();
    expect(settings.tests, 1);
    settings.testGate!.complete();
    await tester.pumpAndSettle();
    expect(settings.saved!.id, _first);
    expect(settings.saved!.model, _modelB);
    expect(settings.tests, 1);
    await _reveal(tester, 'chatgpt.plan.verified');
    expect(_id('chatgpt.plan.verified'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('parent settings opens the actual ChatGPT account-model flow on a narrow large-text phone', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = _Settings()..saved = const ChatGptPlanSelection(_first, _modelA);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.6)), child: child!),
      home: PairviAiSettingsScreen(store: _Store(), chatGptActions: settings.actions),
    ));
    await tester.pumpAndSettle();
    await _reveal(tester, 'ai-chatgpt-plan-settings', list: 'ai.settings.scroll');
    expect(find.text('ChatGPT प्लान (परीक्षण)'), findsNothing);
    expect(find.text('ChatGPT अकाउंट और मॉडल'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tap(tester, 'ai-chatgpt-plan-settings', list: 'ai.settings.scroll');
    expect(find.byType(ChatGptPlanSettingsScreen), findsOneWidget);
    await _reveal(tester, 'chatgpt.plan.account');
    await tester.tap(_id('chatgpt.plan.account'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('first.account@example.invalid').last);
    await tester.pumpAndSettle();
    await _tap(tester, 'chatgpt.plan.models');
    await _reveal(tester, 'chatgpt.plan.model');
    await tester.tap(_id('chatgpt.plan.model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('उदाहरण मॉडल B').last);
    await tester.pumpAndSettle();
    await _reveal(tester, 'chatgpt.plan.test');
    expect(_id('chatgpt.plan.test').hitTestable(), findsOneWidget);
    expect(settings.tests, 0);
    expect(tester.takeException(), isNull);
  });
}
