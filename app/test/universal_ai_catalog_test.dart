import 'dart:convert';

import 'package:court_pairvi_register/services/universal_ai_catalog.dart';
import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements UniversalAiVaultStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async => values[name] = value;
  @override
  Future<void> delete(String name) async => values.remove(name);
}

void main() {
  const first = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
    credentialSlotId: 'one', priority: 2, freeConfirmed: true,
    capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision});
  const second = UniversalAiCatalogEntry(providerId: 'openai', modelId: 'model-a',
    credentialSlotId: 'two', priority: 1);

  test('persisted entries distinguish keys and enforce cost and capability selection', () async {
    final store = _Store();
    final catalog = UniversalAiCatalog(store: store);
    await catalog.save([first, second]);
    final saved = await catalog.read();
    expect(saved, hasLength(2));
    expect(UniversalAiCatalog.eligible(saved, capability: UniversalAiCapability.vision)
        .map((item) => item.credentialSlotId), ['one']);
    expect(UniversalAiCatalog.eligible(saved, capability: UniversalAiCapability.text,
        allowUnknownCost: true).map((item) => item.credentialSlotId), ['two', 'one']);
    expect(UniversalAiCatalog.eligible(saved, capability: UniversalAiCapability.text)
        .map((item) => item.credentialSlotId), ['one']);
  });

  test('concurrent catalog updates preserve both model changes', () async {
    final store = _Store();
    final catalog = UniversalAiCatalog(store: store);
    await Future.wait([
      catalog.update((current) async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return [...current, first];
      }),
      catalog.update((current) async => [...current, second]),
    ]);
    final saved = await catalog.read();
    expect(saved.map((entry) => entry.credentialSlotId).toSet(), {'one', 'two'});
  });

  test('export rejects duplicates and imported secrets or invalid capability names', () {
    final json = UniversalAiCatalog.exportEntries([first]);
    expect(json, isNot(contains('apiKey')));
    expect(() => UniversalAiCatalog.exportEntries([first, first]), throwsFormatException);
    final data = jsonDecode(json) as Map;
    (data['models'] as List).first['apiKey'] = 'synthetic-secret';
    expect(() => UniversalAiCatalog.importEntries(jsonEncode(data)), throwsFormatException);
    (data['models'] as List).first.remove('apiKey');
    (data['models'] as List).first['capabilities'] = ['invented'];
    expect(() => UniversalAiCatalog.importEntries(jsonEncode(data)), throwsFormatException);
  });

  test('custom providers persist without secrets and reject unsafe imports', () async {
    final store = _Store();
    final providers = UniversalAiCustomProviders(store: store);
    const custom = UniversalAiProviderDefinition(id: 'local_provider', name: 'Custom',
      baseUrl: 'https://models.example.net',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', customRequestPath: '/api/chat');
    await providers.save([custom]);
    final loaded = await providers.read();
    expect(loaded.single.endpoint('m').toString(), 'https://models.example.net/api/chat');
    expect(loaded.single.verified, isFalse);
    final json = UniversalAiCustomProviders.exportDefinitions([custom]);
    final data = jsonDecode(json) as Map;
    (data['providers'] as List).first['apiKey'] = 'synthetic-secret';
    expect(() => UniversalAiCustomProviders.importDefinitions(jsonEncode(data)), throwsFormatException);
    expect(() => UniversalAiCustomProviders.exportDefinitions([custom, custom]), throwsFormatException);
    const traversal = UniversalAiProviderDefinition(id: 'custom2', name: 'Custom',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/../models');
    expect(() => UniversalAiCustomProviders.exportDefinitions([traversal]), throwsFormatException);
    const unsafeRequest = UniversalAiProviderDefinition(id: 'custom3', name: 'Custom',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, customRequestPath: '/../chat');
    expect(() => UniversalAiCustomProviders.exportDefinitions([unsafeRequest]), throwsFormatException);
    final legacy = UniversalAiCustomProviders.importDefinitions(
      '{"version":1,"providers":[{"id":"old_custom","name":"Old","baseUrl":"https://models.example.net/v1","protocol":"customOpenAiChatCompletions","auth":"bearer","modelListPath":null}]}'
    );
    expect(legacy.single.capabilities, {UniversalAiCapability.text});
    expect(legacy.single.endpoint('m').toString(),
      'https://models.example.net/v1/chat/completions');
  });

  test('custom request endpoint edits require a credential bound to the new path', () async {
    final store = _Store();
    final vault = UniversalAiCredentialVault(store: store);
    const original = UniversalAiProviderDefinition(id: 'custom_path', name: 'Custom',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, customRequestPath: '/chat');
    const edited = UniversalAiProviderDefinition(id: 'custom_path', name: 'Custom',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, customRequestPath: '/generate');
    await vault.save(slotId: 'slot-path', provider: original, apiKey: 'synthetic-custom-key');
    expect(await vault.read(slotId: 'slot-path', provider: edited), isNull);
    expect(await vault.read(slotId: 'slot-path', provider: original), 'synthetic-custom-key');
  });

  test('custom credential header round-trips without exporting a key', () {
    const custom = UniversalAiProviderDefinition(id: 'private', name: 'Private',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.customHeader, modelListPath: null,
      customAuthHeader: 'X-Service-Key', customAuthPrefix: 'Token ');
    final exported = UniversalAiCustomProviders.exportDefinitions([custom]);
    expect(exported, isNot(contains('synthetic-private-key')));
    final loaded = UniversalAiCustomProviders.importDefinitions(exported).single;
    expect(loaded.headers('synthetic-private-key')['X-Service-Key'], 'Token synthetic-private-key');
    const unsafe = UniversalAiProviderDefinition(id: 'unsafe', name: 'Unsafe',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.customHeader, modelListPath: null, customAuthHeader: 'Host');
    expect(() => UniversalAiCustomProviders.exportDefinitions([unsafe]), throwsFormatException);
    const secretPrefix = UniversalAiProviderDefinition(id: 'unsafe', name: 'Unsafe',
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.customHeader, modelListPath: null,
      customAuthHeader: 'X-Service-Key', customAuthPrefix: 'synthetic-secret');
    expect(() => UniversalAiCustomProviders.exportDefinitions([secretPrefix]), throwsFormatException);
  });

  test('account-scoped model configuration keeps credentials bound to its account', () async {
    final store = _Store();
    final provider = UniversalAiProviderRegistry()['cloudflare_workers_ai']!;
    const account = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const other = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final vault = UniversalAiCredentialVault(store: store);
    await vault.save(slotId: 'slot1', provider: provider,
      apiKey: 'synthetic-cloudflare-token', accountId: account);
    const entry = UniversalAiCatalogEntry(providerId: 'cloudflare_workers_ai', modelId: 'model-a',
      credentialSlotId: 'slot1', accountId: account);
    final json = UniversalAiCatalog.exportEntries(const [entry]);
    expect(UniversalAiCatalog.importEntries(json).single.accountId, account);
    expect(await vault.read(slotId: 'slot1', provider: provider, accountId: other), isNull);
    expect(await vault.read(slotId: 'slot1', provider: provider, accountId: account),
      'synthetic-cloudflare-token');
  });

  test('local HTTP requires explicit loopback permission and binds credentials to origin', () async {
    const local = UniversalAiProviderDefinition(id: 'local', name: 'Local',
      baseUrl: 'http://127.0.0.1:12345/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', allowLoopbackHttp: true);
    final encoded = UniversalAiCustomProviders.exportDefinitions(const [local]);
    final restored = UniversalAiCustomProviders.importDefinitions(encoded).single;
    expect(restored.endpoint('model').toString(), 'http://127.0.0.1:12345/v1/chat/completions');
    const remote = UniversalAiProviderDefinition(id: 'remote', name: 'Remote',
      baseUrl: 'http://192.168.1.20:12345/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, allowLoopbackHttp: true);
    expect(() => UniversalAiCustomProviders.exportDefinitions(const [remote]), throwsFormatException);
    final vault = UniversalAiCredentialVault(store: _Store());
    await vault.save(slotId: 'slot1', provider: restored, apiKey: 'synthetic-local-key');
    const otherPort = UniversalAiProviderDefinition(id: 'local', name: 'Local',
      baseUrl: 'http://127.0.0.1:12346/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', allowLoopbackHttp: true);
    expect(await vault.read(slotId: 'slot1', provider: otherPort), isNull);
  });
}
