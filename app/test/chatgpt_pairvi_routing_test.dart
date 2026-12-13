import 'dart:convert';

import 'package:court_pairvi_register/screens/pairvi_ai_policy_editor.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/services/chatgpt_plan_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fusion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _instruction = 'कृपया यह शब्द समझें: नमूना';
const _selection = ChatGptPlanSelection('oaiapp_widget', 'model-a');

class _Store implements PairviAiSettingsStore {
  _Store(PairviAiPolicy policy) {
    values['pairvi_ai_execution_policy_v1'] = jsonEncode(policy.toJson());
    values[ChatGptPlanSelection.storageKey] = jsonEncode({
      'id': _selection.id,
      'model': _selection.model,
    });
    values['pairvi_chatgpt_profiles_v1'] = jsonEncode([
      {
        'client_id': _selection.id,
        'subject': 'synthetic-subject',
        'id_token': 'synthetic-id-token',
        'access_token': 'synthetic-access-token',
        'scope': 'openid resource.invoke chatgpt.tokens.use.direct',
        'expires_at': DateTime.now().add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      },
    ]);
  }

  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _Responses {
  final requests = <Map<String, dynamic>>[];

  Future<String> send(String method, Uri uri, {
    String? bearer,
    Map<String, String>? form,
    Map<String, dynamic>? payload,
    PairviAiCancellation? cancellation,
  }) async {
    expect(method, 'POST');
    expect(uri.toString(), 'https://api.openai.com/v1/responses');
    expect(bearer, 'synthetic-access-token');
    cancellation?.throwIfCancelled();
    requests.add(payload!);
    final proposal = jsonEncode({
      'action': 'caseDraft',
      'query': '',
      'cases': [
        {
          'fields': [
            {'key': 'court', 'value': 'नमूना', 'evidence': 'नमूना', 'page': 0},
          ],
          'people': [],
        },
      ],
    });
    return 'data: ${jsonEncode({'type': 'response.output_text.delta', 'delta': proposal})}\n\n'
        'data: ${jsonEncode({'type': 'response.completed'})}\n\n';
  }
}

Future<void> _until(WidgetTester tester, Finder finder) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsWidgets);
}

Future<void> _open(
  WidgetTester tester,
  _Store store,
  _Responses responses,
) async {
  await tester.binding.setSurfaceSize(const Size(600, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    home: PairviAiScreen(
      settingsStore: store,
      chatGptService: ChatGptPlanService(store: store, transport: responses.send),
    ),
  ));
  await tester.pump();
  await tester.enterText(
    find.byKey(const ValueKey('pairvi-ai-input')),
    _instruction,
  );
  await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
  await _until(tester, find.byKey(const ValueKey('pairvi-ai-upload-consent')));
}

Future<void> _approve(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('pairvi-ai-upload-confirm')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  final modes = <String, PairviAiPolicy>{
    'single': const PairviAiPolicy(
      mode: PairviAiMode.single,
      single: PairviAiProvider.chatgpt,
    ),
    'fallback': const PairviAiPolicy(),
    'sequential combined': const PairviAiPolicy(
      mode: PairviAiMode.combined,
      combined: [PairviAiProvider.chatgpt],
    ),
    'parallel combined': const PairviAiPolicy(
      mode: PairviAiMode.combined,
      combined: [PairviAiProvider.chatgpt],
      parallel: true,
    ),
  };

  for (final entry in modes.entries) {
    testWidgets('${entry.key} routes the saved ChatGPT model after consent', (tester) async {
      final store = _Store(entry.value);
      final responses = _Responses();
      await _open(tester, store, responses);
      expect(responses.requests, isEmpty);
      final dialog = find.byKey(const ValueKey('pairvi-ai-upload-consent'));
      expect(find.descendant(of: dialog, matching: find.text('ChatGPT (plan)')), findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.text('ChatGPT मॉडल: model-a')), findsOneWidget);

      await _approve(tester);
      await _until(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
      expect(responses.requests, hasLength(1));
      expect(responses.requests.single['model'], 'model-a');
      expect(responses.requests.single['store'], isFalse);
      expect(responses.requests.single['stream'], isTrue);
      expect(jsonEncode(responses.requests.single['input']), contains(_instruction));
      expect(store.values['pairvi_ai_daily_count_v1'], endsWith(':1'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('explicit text review uses saved ChatGPT instead of local parser', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _Store(modes['single']!);
    final responses = _Responses();
    const text = 'न्यायालय: नमूना';
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(
      caseOnly: true, initialInstruction: text, preferAiReview: true,
      settingsStore: store,
      chatGptService: ChatGptPlanService(store: store, transport: responses.send),
    )));
    await tester.pump();
    expect(responses.requests, isEmpty);
    expect(tester.widget<FilterChip>(find.byKey(
      const ValueKey('pairvi-ai-explicit-review'))).selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _until(tester, find.byKey(const ValueKey('pairvi-ai-upload-consent')));
    expect(responses.requests, isEmpty);
    await _approve(tester);
    await _until(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(responses.requests, hasLength(1));
    expect(responses.requests.single['model'], 'model-a');
    expect(jsonEncode(responses.requests.single['input']), contains(text));
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed model during consent cannot send using the old approval', (tester) async {
    final store = _Store(modes['single']!);
    final responses = _Responses();
    await _open(tester, store, responses);
    await store.write(ChatGptPlanSelection.storageKey,
        jsonEncode({'id': _selection.id, 'model': 'model-b'}));
    await _approve(tester);
    await _until(tester, find.byKey(const ValueKey('pairvi-ai-retry-1')));
    expect(responses.requests, isEmpty);
    expect(store.values['pairvi_ai_daily_count_v1'], isNull);
    expect(find.byKey(const ValueKey('pairvi-ai-proposal-1-0')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChatGPT is selectable in the request mode editor', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _Store(const PairviAiPolicy(mode: PairviAiMode.single));
    await tester.pumpWidget(MaterialApp(home: PairviPolicyEditor(
      initial: const PairviAiPolicy(mode: PairviAiMode.single),
      persist: false,
      store: store,
    )));
    final chatGpt = find.byWidgetPredicate((widget) =>
        widget is RadioListTile<PairviAiProvider> && widget.value == PairviAiProvider.chatgpt);
    await tester.scrollUntilVisible(chatGpt, 200);
    await tester.tap(chatGpt);
    await tester.pump();
    expect(tester.widget<RadioListTile<PairviAiProvider>>(chatGpt).groupValue,
        PairviAiProvider.chatgpt);
    // An unsaved request override must not change the saved default policy.
    expect((await PairviAiPolicySettings.read(store: store)).single,
        PairviAiProvider.gemini);
    expect(tester.takeException(), isNull);
  });
}
