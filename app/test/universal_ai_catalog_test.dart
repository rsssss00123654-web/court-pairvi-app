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
      baseUrl: 'https://models.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models');
    await providers.save([custom]);
    final loaded = await providers.read();
    expect(loaded.single.endpoint('m').toString(), 'https://models.example.net/v1/chat/completions');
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
  });
}
