import 'dart:convert';

import 'package:court_pairvi_register/screens/pairvi_ai_settings_screen.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _keyName = 'pairvi_gemini_personal_key_v1';
const _modelName = 'pairvi_gemini_selected_model_v1';
const _fakeKey = 'AQ.opaque-placeholder-for-widget-tests_123';
const _model = 'gemini-ui-test';

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{};
  String? failWrite;
  bool ignoreWrites = false, ignoreDeletes = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (key == failWrite) throw StateError('Simulated storage failure');
    if (ignoreWrites) return;
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (!ignoreDeletes) values.remove(key);
  }
}

class _Transport implements PairviAiTransport {
  final methods = <String>[];
  int generationStatus = 200;
  bool invalidJsonResult = false;

  @override
  Future<PairviAiHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    methods.add(method);
    expect(uri.host, 'generativelanguage.googleapis.com');
    expect(headers['x-goog-api-key'], _fakeKey);
    if (method == 'GET') {
      return PairviAiHttpResponse(
        200,
        utf8.encode(
          jsonEncode({
            'models': [
              {
                'name': 'models/$_model',
                'displayName': 'Gemini UI Test',
                'supportedGenerationMethods': ['generateContent'],
              },
              {
                'name': 'models/gemini-ui-other',
                'displayName': 'Gemini UI Other',
                'supportedGenerationMethods': ['generateContent'],
              },
            ],
          }),
        ),
      );
    }
    expect(uri.path, '/v1beta/models/$_model:generateContent');
    if (generationStatus != 200) {
      return PairviAiHttpResponse(
        generationStatus,
        utf8.encode(
          jsonEncode({
            'error': {'message': 'Do not show provider details or $_fakeKey'},
          }),
        ),
      );
    }
    return PairviAiHttpResponse(
      200,
      utf8.encode(
        jsonEncode({
          'candidates': [
            {
              'finishReason': 'STOP',
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({
                      'action': invalidJsonResult ? 'calendar' : 'register',
                      'query': '',
                      'cases': [],
                    }),
                  },
                ],
              },
            },
          ],
        }),
      ),
    );
  }
}

Finder _id(String value) => find.byKey(ValueKey(value));

Future<void> _mount(
  WidgetTester tester,
  _Store store,
  _Transport transport,
) async {
  await tester.binding.setSurfaceSize(const Size(420, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: PairviAiSettingsScreen(store: store, transport: transport),
    ),
  );
  await tester.pumpAndSettle();
}

// Larger Hindi text can move entire settings cards outside ListView's
// cache. Scroll back to a known edge before searching for an unbuilt target.
Finder _settingsScrollable() => find.descendant(
  of: _id('ai.settings.scroll'),
  matching: find.byType(Scrollable),
).first;

Future<void> _reveal(WidgetTester tester, String id) async {
  await tester.pumpAndSettle();
  final target = _id(id);
  if (target.evaluate().isEmpty) {
    final scrollable = _settingsScrollable();
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        240,
        scrollable: scrollable,
        maxScrolls: 40,
      );
    }
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String id) async {
  await _reveal(tester, id);
  expect(_id(id).hitTestable(), findsOneWidget);
  await tester.tap(_id(id));
  await tester.pumpAndSettle();
}

Future<void> _chooseModel(WidgetTester tester) async {
  await _tap(tester, 'ai.models.load');
  await _tap(tester, 'ai.model.open');
  await _tap(tester, 'ai.model.option.$_model');
}

void main() {
  testWidgets('Opaque dotted key saves offline and remains unverified', (
    tester,
  ) async {
    final store = _Store();
    final transport = _Transport();
    await _mount(tester, store, transport);
    await tester.enterText(_id('ai.key.input'), ' \u200b$_fakeKey\n');
    await _tap(tester, 'ai.key.save');
    expect(store.values[_keyName], _fakeKey);
    expect(transport.methods, isEmpty);
    expect(find.text('Key फोन में सुरक्षित है।'), findsOneWidget);
    expect(find.textContaining('Google से जाँच अभी बाकी'), findsOneWidget);
    expect(_id('ai.key.verified'), findsNothing);
    expect(tester.widget<TextField>(_id('ai.key.input')).obscureText, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Saved key is masked and clipboard is read only on explicit paste',
    (tester) async {
      final store = _Store()..values[_keyName] = _fakeKey;
      final transport = _Transport();
      var reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            reads++;
            return {'text': '  $_fakeKey  '};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _mount(tester, store, transport);
      expect(reads, 0);
      expect(tester.widget<TextField>(_id('ai.key.input')).obscureText, isTrue);
      await _tap(tester, 'ai.key.visibility');
      expect(
        tester.widget<TextField>(_id('ai.key.input')).obscureText,
        isFalse,
      );
      await _tap(tester, 'ai.key.paste');
      expect(reads, 1);
      final field = tester.widget<TextField>(_id('ai.key.input'));
      expect(field.controller!.text, _fakeKey);
      expect(field.obscureText, isTrue);
      expect(transport.methods, isEmpty);
    },
  );

  testWidgets('Oversize pasted input is not silently truncated or saved', (
    tester,
  ) async {
    final store = _Store()..values[_keyName] = _fakeKey;
    final transport = _Transport();
    await _mount(tester, store, transport);
    final oversized = 'A' * (PairviAiSettings.maxKeyLength + 1);
    await tester.enterText(_id('ai.key.input'), oversized);
    expect(
      tester.widget<TextField>(_id('ai.key.input')).controller!.text,
      oversized,
    );
    await _tap(tester, 'ai.key.save');
    expect(store.values[_keyName], _fakeKey);
    expect(find.textContaining('बहुत लंबी'), findsOneWidget);
    expect(_id('ai.key.verified'), findsNothing);
    expect(transport.methods, isEmpty);
  });

  testWidgets(
    'Model listing is not verification; real test saves selected model',
    (tester) async {
      final store = _Store()..values[_keyName] = _fakeKey;
      final transport = _Transport();
      await _mount(tester, store, transport);
      await _chooseModel(tester);
      expect(transport.methods, ['GET']);
      expect(store.values[_modelName], isNull);
      expect(_id('ai.key.verified'), findsNothing);
      await _tap(tester, 'ai.model.verify');
      expect(transport.methods, ['GET', 'POST']);
      expect(store.values[_modelName], _model);
      expect(_id('ai.key.verified'), findsOneWidget);
      expect(find.text('API Key सत्यापित है'), findsOneWidget);
      await _reveal(tester, 'ai.key.input');
      await tester.enterText(_id('ai.key.input'), 'AQ.different-test-key');
      await tester.pumpAndSettle();
      // Check the status area rather than asserting absence while it is
      // simply outside the lazy viewport.
      await _reveal(tester, 'ai-chatgpt-plan-settings');
      expect(_id('ai.key.verified'), findsNothing);
      await _reveal(tester, 'ai.models.load');
      expect(
        tester.widget<OutlinedButton>(_id('ai.models.load')).onPressed,
        isNull,
      );
      await _reveal(tester, 'ai.model.verify');
      expect(
        tester.widget<FilledButton>(_id('ai.model.verify')).onPressed,
        isNull,
      );
      expect(store.values[_keyName], _fakeKey);
    },
  );

  testWidgets(
    'Changing a model clears success without changing the saved model',
    (tester) async {
      final store = _Store()..values[_keyName] = _fakeKey;
      final transport = _Transport();
      await _mount(tester, store, transport);
      await _chooseModel(tester);
      await _tap(tester, 'ai.model.verify');
      await _tap(tester, 'ai.model.open');
      await _tap(tester, 'ai.model.option.gemini-ui-other');
      expect(_id('ai.key.verified'), findsNothing);
      expect(store.values[_modelName], _model);
      expect(transport.methods, ['GET', 'POST']);
    },
  );

  testWidgets('A stored key and model do not restore a stale green badge', (
    tester,
  ) async {
    final store = _Store()
      ..values[_keyName] = _fakeKey
      ..values[_modelName] = _model;
    final transport = _Transport();
    await _mount(tester, store, transport);
    expect(find.text('सुरक्षित मॉडल: $_model'), findsOneWidget);
    expect(_id('ai.key.verified'), findsNothing);
    expect(transport.methods, isEmpty);
  });

  testWidgets('Quota failure is distinct and does not leak provider details', (
    tester,
  ) async {
    final store = _Store()..values[_keyName] = _fakeKey;
    final transport = _Transport()..generationStatus = 429;
    await _mount(tester, store, transport);
    await _chooseModel(tester);
    await _tap(tester, 'ai.model.verify');
    expect(find.textContaining('(429)'), findsOneWidget);
    expect(find.textContaining('Do not show provider'), findsNothing);
    expect(_id('ai.key.verified'), findsNothing);
    expect(store.values[_modelName], isNull);
    expect(transport.methods, ['GET', 'POST']);
  });

  testWidgets('Incorrect structured output never shows a verified key', (
    tester,
  ) async {
    final store = _Store()..values[_keyName] = _fakeKey;
    final transport = _Transport()..invalidJsonResult = true;
    await _mount(tester, store, transport);
    await _chooseModel(tester);
    await _tap(tester, 'ai.model.verify');
    expect(
      find.textContaining('JSON परीक्षण का सही जवाब नहीं'),
      findsOneWidget,
    );
    expect(_id('ai.key.verified'), findsNothing);
    expect(store.values[_modelName], isNull);
  });

  testWidgets('Storage failure after remote test does not claim success', (
    tester,
  ) async {
    final store = _Store()
      ..values[_keyName] = _fakeKey
      ..failWrite = _modelName;
    final transport = _Transport();
    await _mount(tester, store, transport);
    await _chooseModel(tester);
    await _tap(tester, 'ai.model.verify');
    expect(find.textContaining('सुरक्षित स्टोरेज उपलब्ध नहीं'), findsOneWidget);
    expect(_id('ai.key.verified'), findsNothing);
    expect(store.values[_modelName], isNull);
    expect(store.values[_keyName], _fakeKey);
  });

  testWidgets('Deleting a key also removes model and test controls', (
    tester,
  ) async {
    final store = _Store()
      ..values[_keyName] = _fakeKey
      ..values[_modelName] = _model;
    final transport = _Transport();
    await _mount(tester, store, transport);
    await _chooseModel(tester);
    await _tap(tester, 'ai.key.remove');
    expect(store.values[_keyName], isNull);
    expect(store.values[_modelName], isNull);
    await _reveal(tester, 'ai.key.input');
    expect(
      tester.widget<TextField>(_id('ai.key.input')).controller!.text,
      isEmpty,
    );
    await _reveal(tester, 'ai.models.load');
    expect(_id('ai.model.open'), findsNothing);
    expect(
      tester.widget<OutlinedButton>(_id('ai.models.load')).onPressed,
      isNull,
    );
    await _reveal(tester, 'ai.model.verify');
    expect(tester.widget<FilledButton>(_id('ai.model.verify')).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Silent write failure preserves input and never claims saved', (
    tester,
  ) async {
    final store = _Store()..ignoreWrites = true;
    final transport = _Transport();
    await _mount(tester, store, transport);
    await tester.enterText(_id('ai.key.input'), _fakeKey);
    await _tap(tester, 'ai.key.save');
    expect(store.values[_keyName], isNull);
    expect(
      find.text('Key सुरक्षित नहीं हो सकी। फिर प्रयास करें।'),
      findsOneWidget,
    );
    expect(find.text('Key फोन में सुरक्षित है।'), findsNothing);
    expect(
      tester.widget<TextField>(_id('ai.key.input')).controller!.text,
      _fakeKey,
    );
    expect(transport.methods, isEmpty);
  });

  testWidgets('Silent delete failure keeps the saved key visible as stored', (
    tester,
  ) async {
    final store = _Store()
      ..values[_keyName] = _fakeKey
      ..ignoreDeletes = true;
    final transport = _Transport();
    await _mount(tester, store, transport);
    await _tap(tester, 'ai.key.remove');
    expect(store.values[_keyName], _fakeKey);
    expect(find.text('Key हटाई नहीं जा सकी। फिर प्रयास करें।'), findsOneWidget);
    expect(find.text('API Key और मॉडल की सेटिंग हटा दी गई।'), findsNothing);
    expect(_id('ai.key.remove'), findsOneWidget);
  });

  testWidgets('Narrow settings keep actions accessible at large system text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: PairviAiSettingsScreen(store: _Store(), transport: _Transport()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(_id('ai.key.paste')).height,
      greaterThanOrEqualTo(48),
    );
    await tester.enterText(_id('ai.key.input'), _fakeKey);
    await _tap(tester, 'ai.key.save');
    expect(tester.takeException(), isNull);
    // Feedback is pinned outside the scrollable cards and stays visible.
    expect(_id('ai.settings.status').hitTestable(), findsOneWidget);
    expect(find.textContaining('Google से जाँच अभी बाकी'), findsOneWidget);
    expect(tester.getSize(_id('ai.key.save')).height, greaterThanOrEqualTo(48));
    await tester.drag(_id('ai.settings.scroll'), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
