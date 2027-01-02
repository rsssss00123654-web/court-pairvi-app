import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/screens/universal_ai_settings_screen.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/universal_ai_catalog.dart';
import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:court_pairvi_register/services/universal_ai_usage.dart';
import 'package:court_pairvi_register/services/ocr_ai_evidence.dart';
import 'package:court_pairvi_register/services/unified_ocr.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements UniversalAiVaultStore, PairviAiSettingsStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async { values[key] = value; }
  @override
  Future<void> delete(String key) async { values.remove(key); }
}

class _FailCredentialDeleteStore extends _Store {
  bool failNextRecordDelete = true;
  @override
  Future<void> delete(String key) async {
    if (key.startsWith('universal_ai_bound_credential_v4_') && failNextRecordDelete) {
      failNextRecordDelete = false;
      throw StateError('synthetic secure-store failure');
    }
    await super.delete(key);
  }
}

class _Transport implements UniversalAiTransport {
  int calls = 0;
  int postCalls = 0;
  String? bodyText;
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    calls++;
    if (method == 'POST') postCalls++;
    if (method == 'POST') bodyText = utf8.decode(body);
    final text = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0},
      ], 'people': []},
    ]});
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({
      'choices': [{'finish_reason': 'stop', 'message': {'content': text}}],
    })));
  }
}

class _VisionTransport implements UniversalAiTransport {
  int calls = 0;
  String? bodyText;
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    calls++;
    bodyText = utf8.decode(body);
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026',
        'evidence': '123/2026', 'page': 1}], 'people': []},
    ]});
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({'choices': [
      {'finish_reason': 'stop', 'message': {'content': content}},
    ]})));
  }
}

class _ReplacementTransport implements UniversalAiTransport {
  final models = <String>[];
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    final request = jsonDecode(utf8.decode(body)) as Map;
    final model = request['model'] as String;
    models.add(model);
    final extracted = model == 'broken-model' ? '{}' : jsonEncode({
      'action': 'caseDraft', 'query': '', 'cases': [
        {'fields': [{'key': 'case_no', 'value': '123/2026',
          'evidence': '123/2026', 'page': 0}], 'people': []},
      ],
    });
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({
      'choices': [{'finish_reason': 'stop', 'message': {'content': extracted}}],
    })));
  }
}

class _DiscoveryTransport implements UniversalAiTransport {
  Uri? destination;
  String? method;
  int calls = 0;
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    calls++;
    this.method = method;
    destination = endpoint;
    if (method == 'POST') {
      return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({'choices': [
        {'finish_reason': 'stop', 'message': {'content': jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
          {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}], 'people': []},
        ]})}},
      ]})));
    }
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({
      'data': [{'id': 'model-discovered', 'architecture': {
        'input_modalities': ['text', 'image'], 'output_modalities': ['text'],
      }}],
    })));
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 300));
      return;
    }
  }
  expect(finder, findsWidgets);
}

Future<void> _revealSettingsItem(WidgetTester tester, Finder item) async {
  if (item.evaluate().isEmpty) {
    await tester.scrollUntilVisible(item, 300,
      scrollable: find.descendant(of: find.byType(ListView).first,
        matching: find.byType(Scrollable)).first);
  }
  await tester.ensureVisible(item);
}

Future<void> _openAdvancedIfClosed(WidgetTester tester) async {
  if (find.byKey(const ValueKey('universal-provider-import-json')).evaluate().isNotEmpty) return;
  final header = find.text('Advanced: Custom Provider');
  await tester.ensureVisible(header);
  await tester.tap(header);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('manual provider remains selected when an unrecognized key is entered', (tester) async {
    final store = _Store();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')), 'synthetic-manual-key');
    await tester.enterText(find.byKey(const ValueKey('universal-ai-model')), 'test-model');
    await tester.ensureVisible(find.text('सुरक्षित करें'));
    await tester.tap(find.text('सुरक्षित करें'));
    await tester.pumpAndSettle();
    final entries = await UniversalAiCatalog(store: store).read();
    expect(entries, hasLength(1));
    expect(entries.single.providerId, 'openai');
  });

  testWidgets('settings saves detected provider and manual model without a network call', (tester) async {
    final store = _Store();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    final key = 'sk-or-v1-${List.filled(64, 'a').join()}';
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')), key);
    await tester.enterText(find.byKey(const ValueKey('universal-ai-model')), 'test-model');
    await tester.tap(find.text('सुरक्षित करें'));
    await tester.pumpAndSettle();
    final entries = await UniversalAiCatalog(store: store).read();
    expect(entries, hasLength(1));
    expect(entries.single.providerId, 'openrouter');
    expect(entries.single.modelId, 'test-model');
    expect(await UniversalAiCredentialVault(store: store).read(
      slotId: entries.single.credentialSlotId, provider: UniversalAiProviderRegistry()['openrouter']!), key);
  });

  testWidgets('API connection test uses only the chosen provider and model', (tester) async {
    final store = _Store();
    final transport = _Transport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(
      store: store, transport: transport)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')),
      'sk-or-v1-${List.filled(64, 'a').join()}');
    await tester.enterText(find.byKey(const ValueKey('universal-ai-model')), 'model-test');
    final testButton = find.byKey(const ValueKey('universal-ai-test-connection'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(transport.postCalls, 1);
    expect(transport.bodyText, contains('model-test'));
    expect(transport.bodyText, contains('Reply with OK only.'));
    expect(transport.bodyText, isNot(contains('123/2026')));
    await tester.ensureVisible(find.text('सुरक्षित करें'));
    await tester.pumpAndSettle();
    expect(find.text('API connection सफल है।'), findsOneWidget);
    expect(await UniversalAiCatalog(store: store).read(), isEmpty);
  });

  testWidgets('successful API test clears rejection only for the exact saved key slot', (tester) async {
    final store = _Store();
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-test',
      credentialSlotId: 'slot-recheck');
    final provider = UniversalAiProviderRegistry()['openai']!;
    const key = 'synthetic-openai-key';
    await UniversalAiCredentialVault(store: store).save(slotId: entry.credentialSlotId,
      provider: provider, apiKey: key);
    await UniversalAiCatalog(store: store).save([entry]);
    final credentialId = jsonEncode([provider.rootUri().toString(), entry.credentialSlotId]);
    final before = UniversalAiHealth(store: store);
    await before.restore();
    before.invalidateCredential(credentialId);
    await before.persist();
    final transport = _Transport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store, transport: transport)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')), key);
    final providerDropdown = find.byType(DropdownButtonFormField<String>);
    await tester.tap(providerDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-model')), entry.modelId);
    final testButton = find.byKey(const ValueKey('universal-ai-test-connection'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    final after = UniversalAiHealth(store: store);
    await after.restore();
    expect(after.credentialAvailable(credentialId), isTrue);
    expect(transport.calls, 1);
  });

  testWidgets('selected universal model runs only after destination consent', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'slot1', freeConfirmed: true),
    ]);
    final transport = _Transport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'मुकदमा संख्या 123/2026');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    expect(transport.calls, 0);
    expect(find.text('चुने मॉडल: 0 / 1 · अधिकतम 3 साथ में'), findsOneWidget);
    expect(find.textContaining('api.openai.com'), findsOneWidget);
    final firstTarget = find.byKey(const ValueKey('universal-ai-target-0'));
    await tester.ensureVisible(firstTarget);
    final firstCheckbox = find.descendant(of: firstTarget, matching: find.byType(Checkbox));
    await tester.tap(firstCheckbox);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<CheckboxListTile>(firstTarget).value, isTrue);
    expect(find.text('चुने मॉडल: 1 / 1 · अधिकतम 3 साथ में'), findsOneWidget);
    await tester.ensureVisible(find.text('चुने मॉडल को पाठ भेजें'));
    await tester.tap(find.text('चुने मॉडल को पाठ भेजें'));
    await _waitFor(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.calls, 1);
    expect(find.textContaining('123/2026'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-review-field-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-review-confirm')));
    await tester.pumpAndSettle();
    final modelUsage = (await UniversalAiUsage(store: store).read()).single;
    expect(modelUsage.reviewedFields, 1);
    expect(modelUsage.acceptedFields, 1);
  });

  testWidgets('paid model is selectable without pricing configuration', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'slot1'),
    ]);
    final transport = _Transport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'मुकदमा संख्या 123/2026');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    expect(find.textContaining('model-a'), findsWidgets);
    expect(transport.calls, 0);
    final target = find.byKey(const ValueKey('universal-ai-target-0'));
    await tester.tap(find.descendant(of: target, matching: find.byType(Checkbox)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('चुने मॉडल को पाठ भेजें'));
    await _waitFor(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.calls, 1);
    expect(transport.bodyText, contains('model-a'));
  });

  testWidgets('parallel picker can select all models and cap network concurrency', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'slot1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'slot1', freeConfirmed: true),
    ]);
    final transport = _Transport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'मुकदमा संख्या 123/2026');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    await tester.tap(find.byKey(const ValueKey('universal-ai-mode')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Parallel').last);
    await tester.pump(const Duration(milliseconds: 250));
    final selectAll = find.byKey(const ValueKey('universal-ai-select-all'));
    await tester.ensureVisible(selectAll);
    await tester.tap(find.descendant(of: selectAll, matching: find.byType(Checkbox)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<CheckboxListTile>(find.byKey(const ValueKey('universal-ai-target-0'))).value, isTrue);
    expect(tester.widget<CheckboxListTile>(find.byKey(const ValueKey('universal-ai-target-1'))).value, isTrue);
    await tester.tap(find.byKey(const ValueKey('universal-ai-concurrency')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('2').last);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('चुने मॉडल: 2 / 2 · अधिकतम 2 साथ में'), findsOneWidget);
    await tester.ensureVisible(find.text('चुने मॉडल को पाठ भेजें'));
    await tester.tap(find.text('चुने मॉडल को पाठ भेजें'));
    await _waitFor(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.calls, 2);
    expect(find.textContaining('123/2026'), findsWidgets);
  });

  testWidgets('parallel failure uses a reserve model only after explicit destination consent', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'broken-model',
        credentialSlotId: 'slot1', freeConfirmed: true, priority: 0),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'replacement-model',
        credentialSlotId: 'slot1', freeConfirmed: true, priority: 1),
    ]);
    final transport = _ReplacementTransport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'मुकदमा संख्या 123/2026');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    await tester.tap(find.byKey(const ValueKey('universal-ai-mode')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Parallel').last);
    await tester.pump(const Duration(milliseconds: 250));
    final primary = find.byKey(const ValueKey('universal-ai-target-0'));
    await tester.tap(find.descendant(of: primary, matching: find.byType(Checkbox)));
    await tester.pump(const Duration(milliseconds: 100));
    final replacementConsent = find.byKey(const ValueKey('universal-ai-parallel-replacements'));
    expect(replacementConsent, findsOneWidget);
    await tester.ensureVisible(replacementConsent);
    await tester.tap(find.descendant(of: replacementConsent, matching: find.byType(Checkbox)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(transport.models, isEmpty);
    await tester.ensureVisible(find.text('चुने मॉडल को पाठ भेजें'));
    await tester.tap(find.text('चुने मॉडल को पाठ भेजें'));
    await _waitFor(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.models, ['broken-model', 'replacement-model']);
    expect(find.textContaining('123/2026'), findsWidgets);
  });

  testWidgets('model discovery contacts only the explicitly selected provider', (tester) async {
    final store = _Store();
    final transport = _DiscoveryTransport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store, transport: transport)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')), 'sk-or-v1-${List.filled(64, 'a').join()}');
    await tester.tap(find.text('उपलब्ध मॉडल देखें'));
    await tester.pumpAndSettle();
    expect(transport.method, 'GET');
    expect(transport.destination?.host, 'openrouter.ai');
    expect(transport.destination?.path, '/api/v1/models/user');
    expect(find.text('model-discovered'), findsWidgets);
    await tester.tap(find.ancestor(of: find.text('model-discovered'), matching: find.byType(ListTile)).first);
    await tester.ensureVisible(find.text('सुरक्षित करें'));
    await tester.tap(find.text('सुरक्षित करें'));
    await tester.pumpAndSettle();
    final models = await UniversalAiCatalog(store: store).read();
    expect(models.single.capabilities, {
      UniversalAiCapability.text, UniversalAiCapability.vision,
    });
  });

  testWidgets('a uniquely detected provider discovers models after key setup', (tester) async {
    final store = _Store();
    final transport = _DiscoveryTransport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store, transport: transport)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')),
      'sk-or-v1-${List.filled(64, 'b').join()}');
    await _waitFor(tester, find.text('model-discovered'));
    expect(transport.calls, 1);
    expect(transport.method, 'GET');
    expect(transport.destination?.host, 'openrouter.ai');
    expect(find.text('model-discovered'), findsWidgets);
  });

  testWidgets('daily AI request safety limit is stored with the existing secure settings store', (tester) async {
    final store = _Store();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    final limit = find.byType(DropdownButtonFormField<int>);
    await tester.ensureVisible(limit);
    await tester.tap(limit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('100').last);
    await tester.pumpAndSettle();
    expect(await PairviAiSettings.readDailyLimit(store: store), 100);
  });

  testWidgets('settings shows persisted provider key rejection health', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
      credentialSlotId: 'slot-health');
    await UniversalAiCatalog(store: store).save([entry]);
    final health = UniversalAiHealth(store: store);
    await health.restore();
    health.invalidateCredential(jsonEncode([provider.rootUri().toString(), entry.credentialSlotId]));
    await health.persist();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await _revealSettingsItem(tester, find.text('model-a'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Key को provider ने अस्वीकार किया'), findsOneWidget);
  });

  testWidgets('custom provider is persisted without sending an existing key', (tester) async {
    final store = _Store();
    final transport = _DiscoveryTransport();
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store, transport: transport)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('universal-ai-key')), 'synthetic-previous-key');
    await tester.ensureVisible(find.text('Advanced: Custom Provider'));
    await tester.tap(find.text('Advanced: Custom Provider'));
    await tester.pumpAndSettle();
    final customId = find.byKey(const ValueKey('universal-custom-id'));
    final customName = find.byKey(const ValueKey('universal-custom-name'));
    final customUrl = find.byKey(const ValueKey('universal-custom-url'));
    await tester.ensureVisible(customId);
    await tester.enterText(customId, 'private_ai');
    await tester.ensureVisible(customName);
    await tester.enterText(customName, 'Private AI');
    await tester.ensureVisible(customUrl);
    await tester.enterText(customUrl, 'https://ai.example.test/v1');
    final modelEndpoint = find.byKey(const ValueKey('universal-custom-model-list-path'));
    await tester.ensureVisible(modelEndpoint);
    await tester.enterText(modelEndpoint, '/models');
    final requestPath = find.byKey(const ValueKey('universal-custom-request-path'));
    await tester.ensureVisible(requestPath);
    await tester.enterText(requestPath, '/custom/chat');
    final requestMapping = find.byKey(const ValueKey('universal-custom-request-template'));
    await tester.ensureVisible(requestMapping);
    await tester.enterText(requestMapping, jsonEncode({
      'deployment': r'${model}', 'input': r'${prompt}', 'policy': r'${instruction}',
    }));
    final responseMapping = find.byKey(const ValueKey('universal-custom-response-path'));
    await tester.ensureVisible(responseMapping);
    await tester.enterText(responseMapping, '/result/text');
    await tester.ensureVisible(find.byKey(const ValueKey('universal-custom-model-items-path')));
    await tester.enterText(find.byKey(const ValueKey('universal-custom-model-items-path')), '/payload/items');
    await tester.ensureVisible(find.byKey(const ValueKey('universal-custom-model-id-path')));
    await tester.enterText(find.byKey(const ValueKey('universal-custom-model-id-path')), '/key');
    await tester.ensureVisible(find.text('सेवा जोड़ें'));
    await tester.tap(find.text('सेवा जोड़ें'));
    await tester.pumpAndSettle();
    final definitions = await UniversalAiCustomProviders(store: store).read();
    expect(definitions.single.baseUrl, 'https://ai.example.test/v1');
    expect(definitions.single.endpoint('model-x').path, '/v1/custom/chat');
    expect(definitions.single.customResponseTextPath, '/result/text');
    expect(definitions.single.customRequestTemplate, contains(r'${model}'));
    expect(definitions.single.modelListItemsPath, '/payload/items');
    expect(definitions.single.modelIdPath, '/key');
    expect(transport.destination, isNull);
    await _openAdvancedIfClosed(tester);
    final customTile = find.byKey(const ValueKey('universal-custom-provider-private_ai'));
    await tester.ensureVisible(customTile);
    final edit = find.descendant(of: customTile, matching: find.byTooltip('सेवा संपादित करें'));
    expect(edit, findsOneWidget);
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final editedName = find.byKey(const ValueKey('universal-custom-name'));
    await tester.ensureVisible(editedName);
    await tester.enterText(editedName, 'Private AI Edited');
    await tester.ensureVisible(find.text('सेवा अपडेट करें'));
    await tester.tap(find.text('सेवा अपडेट करें'));
    await tester.pumpAndSettle();
    expect((await UniversalAiCustomProviders(store: store).read()).single.name, 'Private AI Edited');
    await tester.drag(find.byType(ListView).first, const Offset(0, 800));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('universal-ai-key'))).controller!.text, isEmpty);
  });

  testWidgets('custom provider import and export use credential-free JSON', (tester) async {
    final store = _Store();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await _openAdvancedIfClosed(tester);
    final json = jsonEncode({'version': 1, 'providers': [{
      'id': 'imported_ai', 'name': 'Imported AI', 'baseUrl': 'https://imported.example.test/v1',
      'protocol': 'customOpenAiChatCompletions', 'auth': 'bearer', 'modelListPath': '/models',
    }]});
    final input = find.byKey(const ValueKey('universal-provider-import-json'));
    await tester.ensureVisible(input);
    await tester.enterText(input, json);
    await tester.ensureVisible(find.text('Provider config import करें'));
    await tester.tap(find.text('Provider config import करें'));
    await tester.pumpAndSettle();
    expect((await UniversalAiCustomProviders(store: store).read()).single.id, 'imported_ai');
    await tester.ensureVisible(find.text('Advanced: Custom Provider'));
    await tester.tap(find.text('Advanced: Custom Provider'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Provider config export करें'));
    await tester.tap(find.text('Provider config export करें'));
    await tester.pumpAndSettle();
    expect(find.text('Imported AI'), findsOneWidget);
    expect(find.textContaining('apiKey'), findsNothing);
  });

  testWidgets('model settings persist enablement and priority without deleting credentials', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    final vault = UniversalAiCredentialVault(store: store);
    await vault.save(slotId: 'slot1', provider: provider, apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'slot1', priority: 0),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b', credentialSlotId: 'slot1', priority: 1),
    ]);
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    final second = find.byKey(const ValueKey('universal-model-menu-1'));
    await _revealSettingsItem(tester, second);
    await tester.tap(second);
    await tester.pumpAndSettle();
    await tester.tap(find.text('प्राथमिकता बढ़ाएँ'));
    await tester.pumpAndSettle();
    var entries = await UniversalAiCatalog(store: store).read();
    expect(entries.first.modelId, 'model-b');
    await tester.tap(find.byKey(const ValueKey('universal-model-menu-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('बंद करें'));
    await tester.pumpAndSettle();
    entries = await UniversalAiCatalog(store: store).read();
    expect(entries.first.enabled, isFalse);
    expect(await vault.read(slotId: 'slot1', provider: provider), 'synthetic-key-12345');
  });

  testWidgets('API key removal deletes only its linked catalog models and secure slot', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    final vault = UniversalAiCredentialVault(store: store);
    await vault.save(slotId: 'shared-slot', provider: provider, apiKey: 'synthetic-shared-key');
    await vault.save(slotId: 'keep-slot', provider: provider, apiKey: 'synthetic-keep-key');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'shared-slot', priority: 0),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'shared-slot', priority: 1),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-keep',
        credentialSlotId: 'keep-slot', priority: 2),
    ]);
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('universal-model-menu-0'));
    await _revealSettingsItem(tester, menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('इस API Key और जुड़े मॉडल हटाएँ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('universal-remove-key-confirm')));
    await tester.pumpAndSettle();
    final remaining = await UniversalAiCatalog(store: store).read();
    expect(remaining.map((entry) => entry.modelId), ['model-keep']);
    expect(await vault.read(slotId: 'shared-slot', provider: provider), isNull);
    expect(await vault.read(slotId: 'keep-slot', provider: provider), 'synthetic-keep-key');
  });

  testWidgets('failed API key deletion preserves configured models and restores its key', (tester) async {
    final store = _FailCredentialDeleteStore();
    final provider = UniversalAiProviderRegistry()['openai']!;
    final vault = UniversalAiCredentialVault(store: store);
    await vault.save(slotId: 'shared-slot', provider: provider, apiKey: 'synthetic-shared-key');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'shared-slot'),
    ]);
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: UniversalAiSettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await _revealSettingsItem(tester, find.byKey(const ValueKey('universal-model-menu-0')));
    await tester.tap(find.byKey(const ValueKey('universal-model-menu-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('इस API Key और जुड़े मॉडल हटाएँ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('universal-remove-key-confirm')));
    await tester.pumpAndSettle();
    expect((await UniversalAiCatalog(store: store).read()).single.modelId, 'model-a');
    expect(await vault.read(slotId: 'shared-slot', provider: provider), 'synthetic-shared-key');
    expect(find.text('API Key नहीं हटाई गई; मॉडल सूची सुरक्षित है।'), findsOneWidget);
  });

  testWidgets('document bytes reach a selected vision model only after consent', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'vision-a', credentialSlotId: 'slot1',
        capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision}),
    ]);
    final evidence = OcrAiEvidence.fromDraft(PrintedOcrParser.parseAlternatives([
      ['मुकदमा संख्या: 123/2026'],
    ]), form: PairviAiForm.caseDraft);
    final attachment = PairviAiAttachment(name: 'scan.png', bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/png', pages: 1);
    final transport = _VisionTransport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport,
      initialAttachments: [attachment], initialOcrEvidence: evidence,
      initialOcrMode: UnifiedOcrMode.combined)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'दस्तावेज़ पढ़ें');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    expect(transport.calls, 0);
    final direct = find.byKey(const ValueKey('universal-ai-send-documents'));
    await tester.tap(find.descendant(of: direct, matching: find.byType(Checkbox)));
    await tester.pump(const Duration(milliseconds: 100));
    final model = find.byKey(const ValueKey('universal-ai-target-0'));
    await tester.ensureVisible(model);
    await tester.tap(find.descendant(of: model, matching: find.byType(Checkbox)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(transport.calls, 0);
    await tester.tap(find.text('चुने मॉडल को दस्तावेज़ भेजें'));
    await _waitFor(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.calls, 1);
    expect(transport.bodyText, contains('data:image/png;base64,AQID'));
  });

  testWidgets('oversized OCR cannot silently become a text-only request', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'vision-a', credentialSlotId: 'slot1',
        capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision}),
    ]);
    final text = 'मुकदमा संख्या: 123/2026\n${List.filled(12500, 'x').join()}';
    final evidence = OcrAiEvidence.fromDraft(OcrDraft(const [], text), form: PairviAiForm.caseDraft);
    expect(evidence.hasText, isTrue);
    expect(evidence.instruction('दस्तावेज़ पढ़ें', withAttachments: false), isNull);
    final attachment = PairviAiAttachment(name: 'scan.png', bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/png', pages: 1);
    final transport = _VisionTransport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport,
      initialAttachments: [attachment], initialOcrEvidence: evidence,
      initialOcrMode: UnifiedOcrMode.combined)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'दस्तावेज़ पढ़ें');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    final direct = find.byKey(const ValueKey('universal-ai-send-documents'));
    expect(tester.widget<CheckboxListTile>(direct).value, isTrue);
    expect(find.text('चुने मॉडल को दस्तावेज़ भेजें'), findsOneWidget);
    expect(transport.calls, 0);
  });

  testWidgets('document flow sends OCR text only after endpoint consent', (tester) async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['openai']!;
    await UniversalAiCredentialVault(store: store).save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-key-12345');
    await UniversalAiCatalog(store: store).save(const [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'slot1', freeConfirmed: true),
    ]);
    final evidence = OcrAiEvidence.fromDraft(PrintedOcrParser.parseAlternatives([
      ['मुकदमा संख्या: 123/2026'],
    ]), form: PairviAiForm.caseDraft);
    final attachment = PairviAiAttachment(name: 'scan.png', bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/png', pages: 1);
    final transport = _Transport();
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: PairviAiScreen(caseOnly: true,
      settingsStore: store, universalStore: store, universalTransport: transport,
      initialAttachments: [attachment], initialOcrEvidence: evidence,
      initialOcrMode: UnifiedOcrMode.combined)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-universal-review')));
    await tester.enterText(find.byKey(const ValueKey('pairvi-ai-input')), 'दस्तावेज़ की समीक्षा करें');
    await tester.ensureVisible(find.byKey(const ValueKey('pairvi-ai-send')));
    await tester.tap(find.byKey(const ValueKey('pairvi-ai-send')));
    await _waitFor(tester, find.text('पाठ भेजने के मॉडल चुनें'));
    expect(transport.calls, 0);
    expect(find.textContaining('केवल निकाला हुआ OCR पाठ'), findsOneWidget);
    await tester.tap(find.textContaining('OpenAI · model-a'));
    await tester.ensureVisible(find.text('चुने मॉडल को पाठ भेजें'));
    await tester.tap(find.text('चुने मॉडल को पाठ भेजें'));
    await _waitFor(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.calls, 1);
    expect(transport.bodyText, contains('123/2026'));
    expect(transport.bodyText, isNot(contains('inlineData')));
    expect(transport.bodyText, isNot(contains('data:image')));
  });
}
