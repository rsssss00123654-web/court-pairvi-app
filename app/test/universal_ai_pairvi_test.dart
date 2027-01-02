import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/universal_ai_catalog.dart';
import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:court_pairvi_register/services/universal_ai_pairvi.dart';
import 'package:court_pairvi_register/services/universal_ai_usage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _Transport implements UniversalAiTransport {
  _Transport(this.content, {this.status = 200, this.usage});
  final String content;
  final int status;
  final Map<String, Object?>? usage;
  int calls = 0;
  Uri? uri;
  Map<String, dynamic>? payload;
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    uri = endpoint;
    calls++;
    payload = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    return UniversalAiHttpResponse(status, utf8.encode(jsonEncode({
      'choices': [{'finish_reason': 'stop', 'message': {'content': content}}],
      if (usage != null) 'usage': usage,
    })));
  }
}

class _Vault implements UniversalAiVaultStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async { values[name] = value; }
  @override
  Future<void> delete(String name) async { values.remove(name); }
}

class _CohereTransport implements UniversalAiTransport {
  final payloads = <Map<String, dynamic>>[];
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    payloads.add(jsonDecode(utf8.decode(body)) as Map<String, dynamic>);
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}], 'people': []},
    ]});
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({'finish_reason': 'COMPLETE',
      'message': {'content': [{'type': 'text', 'text': content}]}})));
  }
}

class _ProviderFallbackTransport implements UniversalAiTransport {
  final hosts = <String>[];
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    hosts.add(endpoint.host);
    if (endpoint.host == 'api.openai.com') return const UniversalAiHttpResponse(429, []);
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0},
      ], 'people': []},
    ]});
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({
      'choices': [{'finish_reason': 'stop', 'message': {'content': content}}],
    })));
  }
}

class _CredentialScopedTransport implements UniversalAiTransport {
  final keyIds = <String>[];
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    final key = headers['Authorization'] ?? '';
    keyIds.add(key);
    if (key == 'Bearer synthetic-invalid-key') return const UniversalAiHttpResponse(401, []);
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}],
       'people': []},
    ]});
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({'choices': [
      {'finish_reason': 'stop', 'message': {'content': content}},
    ]})));
  }
}

class _DelayedTransport implements UniversalAiTransport {
  _DelayedTransport(this.content);
  final String content;
  final release = Completer<void>();
  int calls = 0;
  final authorizations = <String?>[];
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    calls++;
    authorizations.add(headers['Authorization']);
    await release.future;
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({'choices': [
      {'finish_reason': 'stop', 'message': {'content': content}},
    ]})));
  }
}

void main() {
  test('follow-up sends bounded history and accepts only operator evidence', () async {
    final provider = UniversalAiProviderRegistry()['openai']!;
    final registry = UniversalAiProviderRegistry();
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-openai-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
      credentialSlotId: 'key1');
    final target = UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
      credentialSlotId: entry.credentialSlotId);
    final history = [PairviAiHistoryTurn(instruction: 'मुकदमा संख्या 123/2026',
      plan: const PairviAiPlan(PairviAiAction.caseDraft))];
    final request = UniversalAiPairviBridge.textRequest(model: 'model-a',
      instruction: 'इसे फिर दिखाओ', caseOnly: true, history: history);
    expect(request.prompt, contains('मुकदमा संख्या 123/2026'));
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0},
        {'key': 'crime_no', 'value': '999/2026', 'evidence': '999/2026', 'page': 0},
      ], 'people': []},
    ]});
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'इसे फिर दिखाओ',
      caseOnly: true, transport: _Transport(content), store: _Store(), history: history);
    expect(result.selected!.cases.single.value('case_no'), '123/2026');
    expect(result.selected!.cases.single.value('crime_no'), isEmpty);
  });

  test('vision prompt construction does not encode document bytes twice', () {
    final attachment = PairviAiAttachment(name: 'image.png', bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/png', pages: 1);
    final promptOnly = PairviAiClient.requestBody('फोटो पढ़ें', caseOnly: true,
      attachments: [attachment], encodeAttachmentBytes: false);
    final legacy = PairviAiClient.requestBody('फोटो पढ़ें', caseOnly: true,
      attachments: [attachment]);
    expect(jsonEncode(promptOnly['contents']), isNot(contains('inlineData')));
    expect(jsonEncode(legacy['contents']), contains('inlineData'));
    expect(promptOnly['systemInstruction'], legacy['systemInstruction']);
    final request = UniversalAiPairviBridge.textRequest(model: 'vision', instruction: 'फोटो पढ़ें',
      caseOnly: true, attachments: [attachment]);
    expect(request.documents.single.bytes, orderedEquals([1, 2, 3]));
  });

  test('direct vision routes document bytes and validates global page evidence', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-openai-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'vision-model',
      credentialSlotId: 'key1', capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision});
    final target = UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
      credentialSlotId: entry.credentialSlotId);
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 1}], 'people': []},
    ]});
    final attachment = PairviAiAttachment(name: 'image.png', bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/png', pages: 1);
    final transport = _Transport(content);
    final outcome = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'फोटो पढ़ें', caseOnly: true,
      transport: transport, store: _Store(), attachments: [attachment]);
    expect(transport.calls, 1);
    expect(jsonEncode(transport.payload), contains('data:image/png;base64,AQID'));
    expect(outcome.selected!.cases.single.value('case_no'), '123/2026');
    expect(outcome.selected!.cases.single.fields.single.page, 1);
  });

  test('PDF cannot be sent when model capability is not enabled', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final vault = UniversalAiCredentialVault(store: _Vault());
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-openai-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'text-model',
      credentialSlotId: 'key1');
    final target = UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
      credentialSlotId: entry.credentialSlotId);
    final attachment = PairviAiAttachment(name: 'file.pdf', bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'application/pdf', pages: 1);
    final transport = _Transport('{}');
    await expectLater(UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'दस्तावेज़ पढ़ें', caseOnly: true,
      transport: transport, store: _Store(), attachments: [attachment]), throwsArgumentError);
    expect(transport.calls, 0);
  });

  test('batch accepts a paid model without pricing configuration', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-openai-key');
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}], 'people': []},
    ]});
    final transport = _Transport(content);
    const paid = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'paid-model',
      credentialSlotId: 'key1');
    final target = UniversalAiTarget(providerId: paid.providerId, modelId: paid.modelId,
      credentialSlotId: paid.credentialSlotId);
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: [paid], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(paid.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'test', caseOnly: true,
      transport: transport, store: _Store());
    expect(transport.calls, 1);
    expect(result.results, hasLength(1), reason: '${result.results}');
    expect(result.results.single.target.key, target.key);
  });

  test('text extraction uses the court decoder and drops unsupported evidence', () async {
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0},
        {'key': 'crime_no', 'value': '999/2026', 'evidence': '999/2026', 'page': 0},
      ], 'people': []},
    ]});
    final transport = _Transport(content);
    final store = _Store();
    final plan = await const UniversalAiPairviBridge().propose(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      model: 'model-a', instruction: 'मुकदमा संख्या 123/2026', caseOnly: true,
      transport: transport, store: store,
    );
    expect(plan.cases.single.value('case_no'), '123/2026');
    expect(plan.cases.single.value('crime_no'), isEmpty);
    expect(transport.uri?.host, 'api.openai.com');
    expect(store.values.values.any((value) => value.endsWith(':1')), isTrue);
  });

  test('universal request keeps Dak and witness form-specific extraction rules', () {
    final dak = UniversalAiPairviBridge.textRequest(model: 'model-a',
      instruction: 'साक्षी सम्मन डाक', caseOnly: true, form: PairviAiForm.dak);
    expect(dak.instruction, contains('Receiving form: dak'));
    expect(dak.instruction, contains('dak_category'));
    expect(dak.instruction, contains('Return an empty people array.'));
    final witness = UniversalAiPairviBridge.textRequest(model: 'model-a',
      instruction: 'साक्षी का नाम दर्ज करें', caseOnly: true, form: PairviAiForm.witness);
    expect(witness.instruction, contains('Receiving form: witness'));
    expect(witness.instruction, contains('witness'));
  });

  test('batch requests native JSON only for an explicitly capable Cohere model', () async {
    final provider = UniversalAiProviderRegistry()['cohere']!;
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-cohere-key');
    final transport = _CohereTransport();
    for (final structured in [false, true]) {
      final entry = UniversalAiCatalogEntry(providerId: 'cohere', modelId: 'model-a',
        credentialSlotId: 'key1', freeConfirmed: true, capabilities: {
          UniversalAiCapability.text, if (structured) UniversalAiCapability.structuredOutput,
        });
      final target = UniversalAiTarget(providerId: entry.providerId,
        modelId: entry.modelId, credentialSlotId: entry.credentialSlotId);
      final outcome = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
        entries: [entry], registry: UniversalAiProviderRegistry(), vault: vault,
        approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
        mode: UniversalAiExecutionMode.single, instruction: 'मुकदमा संख्या 123/2026',
        caseOnly: true, transport: transport, store: _Store());
      expect(outcome.successCount, 1);
    }
    expect(transport.payloads.first.containsKey('response_format'), isFalse);
    expect(transport.payloads.last['response_format'], {'type': 'json_object'});
  });

  test('navigation output is rejected for case-only forms', () async {
    final transport = _Transport(jsonEncode({'action': 'register', 'query': '', 'cases': []}));
    await expectLater(const UniversalAiPairviBridge().propose(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      model: 'model-a', instruction: 'मुकदमा संख्या 123/2026', caseOnly: true,
      transport: transport, store: _Store(),
    ), throwsA(isA<PairviAiException>()));
  });

  test('batch binds selection to approval and skips cooling-down provider after 429', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final vault = UniversalAiCredentialVault(store: _Vault());
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-key-12345');
    const entries = [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'key1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'key1', freeConfirmed: true),
    ];
    final approved = {for (final entry in entries)
      UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
        credentialSlotId: entry.credentialSlotId).key: provider.endpoint(entry.modelId).toString()};
    final transport = _Transport('', status: 429);
    final batch = UniversalAiPairviBatch(health: UniversalAiHealth());
    final result = await batch.run(entries: entries,
      registry: registry, vault: vault, approvedDestinations: approved,
      mode: UniversalAiExecutionMode.fallback, instruction: 'case 123/2026',
      caseOnly: true, transport: transport, store: _Store());
    expect(result.failureCount, 2);
    expect(transport.calls, 3);
    final cooled = await batch.run(entries: entries,
      registry: registry, vault: vault, approvedDestinations: approved,
      mode: UniversalAiExecutionMode.single, instruction: 'case 123/2026',
      caseOnly: true, transport: transport, store: _Store());
    expect(cooled.failureCount, 1);
    expect(transport.calls, 3);
    await expectLater(batch.run(entries: entries,
      registry: registry, vault: vault, approvedDestinations: const {},
      mode: UniversalAiExecutionMode.single, instruction: 'case 123/2026',
      caseOnly: true, transport: transport, store: _Store()),
      throwsArgumentError);
    expect(transport.calls, 3);
  });

  test('parallel batch runs multiple models with individually validated text', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-key-12345');
    const entries = [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'key1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'key1', freeConfirmed: true),
    ];
    final approved = {for (final entry in entries)
      UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
        credentialSlotId: entry.credentialSlotId).key: provider.endpoint(entry.modelId).toString()};
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0},
        {'key': 'crime_no', 'value': '999/2026', 'evidence': '999/2026', 'page': 0},
      ], 'people': []},
    ]});
    final transport = _Transport(content, usage: const {'prompt_tokens': 11, 'completion_tokens': 7});
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(entries: entries,
      registry: registry, vault: vault, approvedDestinations: approved,
      mode: UniversalAiExecutionMode.parallel, instruction: 'case 123/2026',
      caseOnly: true, transport: transport, store: _Store());
    expect(result.successCount, 2);
    expect(transport.calls, 2);
    expect(result.selected!.cases.single.value('case_no'), '123/2026');
    expect(result.selected!.cases.single.value('crime_no'), isEmpty);
    final usage = await UniversalAiUsage(store: storage).read();
    expect(usage, hasLength(2));
    expect(usage.every((item) => item.requests == 1 && item.successes == 1), isTrue);
    expect(usage.every((item) => item.inputTokens == 11 && item.outputTokens == 7 &&
      item.tokenizedRequests == 1), isTrue);
  });

  test('one provider can run selected models with independent key slots', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-invalid-key');
    await vault.save(slotId: 'key2', provider: provider, apiKey: 'synthetic-valid-key');
    const entries = [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'key1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'key2', freeConfirmed: true),
    ];
    final approved = {for (final entry in entries)
      UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
        credentialSlotId: entry.credentialSlotId).key: provider.endpoint(entry.modelId).toString()};
    final transport = _CredentialScopedTransport();
    final outcome = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: entries, registry: registry, vault: vault, approvedDestinations: approved,
      mode: UniversalAiExecutionMode.fallback, instruction: 'case 123/2026', caseOnly: true,
      transport: transport, store: _Store());
    expect(transport.keyIds, ['Bearer synthetic-invalid-key', 'Bearer synthetic-valid-key']);
    expect(outcome.failureCount, 1);
    expect(outcome.selected!.cases.single.value('case_no'), '123/2026');
  });

  test('identical concurrent batch submissions share one provider request', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final storage = _Vault();
    final vault = UniversalAiCredentialVault(store: storage);
    await vault.save(slotId: 'dedupe-key', provider: provider, apiKey: 'synthetic-dedupe-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-dedupe',
      credentialSlotId: 'dedupe-key', freeConfirmed: true);
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-dedupe',
      credentialSlotId: 'dedupe-key');
    final transport = _DelayedTransport(jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}],
       'people': []},
    ]}));
    final batch = UniversalAiPairviBatch(health: UniversalAiHealth());
    final settingsStore = _Store();
    Future<UniversalAiExecutionOutcome<PairviAiPlan>> submit() => batch.run(
      entries: const [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'duplicate check 123/2026',
      caseOnly: true, transport: transport, store: settingsStore);
    final first = submit();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final second = submit();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(transport.calls, 1);
    transport.release.complete();
    final results = await Future.wait([first, second]);
    expect(results.every((result) => result.successCount == 1), isTrue);
    expect(transport.calls, 1);
    expect((await UniversalAiUsage(store: storage).read()).single.requests, 1);
  });

  test('deduplication does not share cancellation between independent submissions', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final vault = UniversalAiCredentialVault(store: _Vault());
    await vault.save(slotId: 'slot-a', provider: provider, apiKey: 'synthetic-openai-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
      credentialSlotId: 'slot-a');
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'slot-a');
    final transport = _DelayedTransport(jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}], 'people': []},
    ]}));
    final batch = UniversalAiPairviBatch(health: UniversalAiHealth(store: vault.store));
    final settings = _Store();
    final firstToken = UniversalAiRunCancellation(), secondToken = UniversalAiRunCancellation();
    Future<UniversalAiExecutionOutcome<PairviAiPlan>> submit(UniversalAiRunCancellation token) => batch.run(
      entries: const [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'case 123/2026', caseOnly: true,
      transport: transport, store: settings, cancellation: token);
    final first = submit(firstToken), second = submit(secondToken);
    for (var attempt = 0; attempt < 100 && transport.calls < 2; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    firstToken.cancel();
    transport.release.complete();
    expect((await first).successCount, 0);
    expect((await second).successCount, 1);
    expect(transport.calls, 2);
  });

  test('deduplication isolates independent vaults and request-limit stores', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final firstVault = UniversalAiCredentialVault(store: _Vault());
    final secondVault = UniversalAiCredentialVault(store: _Vault());
    await firstVault.save(slotId: 'same-slot', provider: provider, apiKey: 'synthetic-first-key');
    await secondVault.save(slotId: 'same-slot', provider: provider, apiKey: 'synthetic-second-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-dedupe',
      credentialSlotId: 'same-slot', freeConfirmed: true);
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-dedupe',
      credentialSlotId: 'same-slot');
    final transport = _DelayedTransport(jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [{'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0}],
       'people': []},
    ]}));
    final batch = UniversalAiPairviBatch(health: UniversalAiHealth());
    Future<UniversalAiExecutionOutcome<PairviAiPlan>> submit(
        UniversalAiCredentialVault vault, PairviAiSettingsStore settingsStore) => batch.run(
      entries: const [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, instruction: 'duplicate check 123/2026',
      caseOnly: true, transport: transport, store: settingsStore);
    final firstSettings = _Store();
    final first = submit(firstVault, firstSettings);
    final second = submit(secondVault, firstSettings);
    final third = submit(firstVault, _Store());
    for (var attempt = 0; attempt < 100 && transport.calls < 3; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(transport.calls, 3);
    expect(transport.authorizations.toSet(), {'Bearer synthetic-first-key', 'Bearer synthetic-second-key'});
    transport.release.complete();
    expect((await Future.wait([first, second, third])).every((result) => result.successCount == 1), isTrue);
  });

  test('usage storage reads old entries and records only provider-reported tokens', () async {
    final store = _Vault();
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-x', credentialSlotId: 'key1');
    store.values['universal_ai_usage_v1'] = jsonEncode({'version': 1, 'stats': [
      {'providerId': 'openai', 'modelId': 'old-model', 'credentialSlotId': 'key1',
       'requests': 1, 'successes': 1, 'failures': 0, 'totalLatencyMs': 12},
    ]});
    final usage = UniversalAiUsage(store: store);
    expect((await usage.read()).single.inputTokens, 0);
    await usage.record(target, success: true, latency: const Duration(milliseconds: 20),
      tokens: const UniversalAiTokenUsage(inputTokens: 13, outputTokens: 5),
      quota: const UniversalAiQuotaSnapshot(requestLimit: 100, requestsRemaining: 87,
        tokenLimit: 50000, tokensRemaining: 42000));
    final entries = await usage.read();
    final current = entries.singleWhere((entry) => entry.modelId == 'model-x');
    expect(current.inputTokens, 13);
    expect(current.outputTokens, 5);
    expect(current.tokenizedRequests, 1);
    expect(current.requestLimit, 100);
    expect(current.requestsRemaining, 87);
    expect(current.tokenLimit, 50000);
    expect(current.tokensRemaining, 42000);
    expect(current.quotaObservedAtUtc, isNotNull);
    await usage.recordReview(target, reviewed: 3, accepted: 2);
    final reviewed = (await usage.read()).singleWhere((entry) => entry.modelId == 'model-x');
    expect(reviewed.reviewedFields, 3);
    expect(reviewed.acceptedFields, 2);
    expect(reviewed.reviewAcceptancePercent, 67);
    await usage.record(target, success: true, latency: const Duration(milliseconds: 10));
    final afterNextRequest = (await usage.read()).singleWhere((entry) => entry.modelId == 'model-x');
    expect(afterNextRequest.reviewedFields, 3);
    expect(afterNextRequest.acceptedFields, 2);
  });

  test('provider-linked review history rejects invalid or absent-target feedback', () async {
    final store = _Vault();
    final usage = UniversalAiUsage(store: store);
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-x', credentialSlotId: 'key1');
    await expectLater(usage.recordReview(target, reviewed: 1, accepted: 2), throwsArgumentError);
    await usage.recordReview(target, reviewed: 2, accepted: 1);
    expect(await usage.read(), isEmpty);
  });

  test('429 falls back only to another approved provider', () async {
    final registry = UniversalAiProviderRegistry();
    final openai = registry['openai']!, groq = registry['groq']!;
    final vault = UniversalAiCredentialVault(store: _Vault());
    await vault.save(slotId: 'key1', provider: openai, apiKey: 'synthetic-openai-key');
    await vault.save(slotId: 'key2', provider: groq, apiKey: 'synthetic-groq-key-1');
    const entries = [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'key1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'key1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'groq', modelId: 'model-c',
        credentialSlotId: 'key2', freeConfirmed: true),
    ];
    final approved = {for (final entry in entries)
      UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
        credentialSlotId: entry.credentialSlotId).key:
          registry[entry.providerId]!.endpoint(entry.modelId).toString()};
    final transport = _ProviderFallbackTransport();
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: entries, registry: registry, vault: vault, approvedDestinations: approved,
      mode: UniversalAiExecutionMode.fallback, instruction: 'case 123/2026',
      caseOnly: true, transport: transport, store: _Store());
    expect(result.selected!.cases.single.value('case_no'), '123/2026');
    expect(transport.hosts, ['api.openai.com', 'api.openai.com', 'api.openai.com', 'api.groq.com']);
  });

  test('unavailable cloud returns a separate offline local parsing result', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final vault = UniversalAiCredentialVault(store: _Vault());
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-openai-key');
    const entry = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
      credentialSlotId: 'key1', freeConfirmed: true);
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'key1');
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: const [entry], registry: registry, vault: vault,
      approvedDestinations: {target.key: provider.endpoint(entry.modelId).toString()},
      mode: UniversalAiExecutionMode.single, caseOnly: true, form: PairviAiForm.task,
      instruction: 'कार्य: पत्र तैयार करें\nप्राथमिकता: उच्च\nनियत तारीख: १५/१२/२०२६',
      transport: _Transport('', status: 503), store: _Store());
    expect(result.failureCount, 1);
    expect(result.offline!.cases.single.value('task_title'), 'पत्र तैयार करें');
    expect(result.selected, isNull);
  });

  test('offline-only text parsing sends no requests', () async {
    final transport = _Transport('');
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: const [], registry: UniversalAiProviderRegistry(),
      vault: UniversalAiCredentialVault(store: _Vault()), approvedDestinations: const {},
      mode: UniversalAiExecutionMode.single, caseOnly: true, form: PairviAiForm.task,
      instruction: 'कार्य: पत्र तैयार करें\nप्राथमिकता: उच्च\nनियत तारीख: १५/१२/२०२६',
      transport: transport, store: _Store());
    expect(result.offline!.cases.single.value('task_title'), 'पत्र तैयार करें');
    expect(transport.calls, 0);
  });

  test('combined batch routes validated outputs to identity-based consensus', () async {
    final registry = UniversalAiProviderRegistry();
    final provider = registry['openai']!;
    final vault = UniversalAiCredentialVault(store: _Vault());
    await vault.save(slotId: 'key1', provider: provider, apiKey: 'synthetic-key-12345');
    const entries = [
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
        credentialSlotId: 'key1', freeConfirmed: true),
      UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-b',
        credentialSlotId: 'key1', freeConfirmed: true),
    ];
    final approved = {for (final entry in entries)
      UniversalAiTarget(providerId: entry.providerId, modelId: entry.modelId,
        credentialSlotId: entry.credentialSlotId).key: provider.endpoint(entry.modelId).toString()};
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'cnr', 'value': 'UPXX010012342026', 'evidence': 'UPXX010012342026', 'page': 0},
      ], 'people': []},
    ]});
    final result = await UniversalAiPairviBatch(health: UniversalAiHealth()).run(
      entries: entries, registry: registry, vault: vault, approvedDestinations: approved,
      mode: UniversalAiExecutionMode.combined, instruction: 'CNR UPXX010012342026',
      caseOnly: true, transport: _Transport(content), store: _Store());
    expect(result.successCount, 2);
    expect(result.combined!.cases, hasLength(1));
    expect(result.combined!.cases.single.value('cnr'), 'UPXX010012342026');
  });
}
