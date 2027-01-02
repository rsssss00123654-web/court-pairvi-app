import 'pairvi_ai.dart';
import 'pairvi_ai_fallback.dart';
import 'universal_ai_catalog.dart';
import 'universal_ai_gateway.dart';

/// Copies existing settings into the gateway without deleting legacy values
/// or making any network requests. Repeated imports reuse existing key slots.
class UniversalAiLegacyMigration {
  const UniversalAiLegacyMigration({this.legacyStore, this.vaultStore});
  final PairviAiSettingsStore? legacyStore;
  final UniversalAiVaultStore? vaultStore;

  Future<int> copy() async {
    final candidates = <({String provider, String model, String key, String? account, bool free,
      Set<UniversalAiCapability> capabilities})>[];
    const textOnly = {UniversalAiCapability.text};
    final geminiKey = await PairviAiSettings.readKey(store: legacyStore);
    final geminiModel = await PairviAiSettings.readModel(store: legacyStore);
    if (geminiKey != null && geminiModel != null) {
      candidates.add((provider: 'gemini', model: geminiModel, key: geminiKey, account: null,
        free: false, capabilities: textOnly));
    }
    for (final item in [PairviFallbackProvider.groq, PairviFallbackProvider.openRouter]) {
      final key = await PairviFallbackSettings.read(item, store: legacyStore);
      if (key == null) continue;
      final model = item == PairviFallbackProvider.openRouter
          ? await PairviFallbackSettings.readOpenRouterModel(store: legacyStore) : item.model;
      candidates.add((provider: item == PairviFallbackProvider.groq ? 'groq' : 'openrouter',
        model: model, key: key, account: null,
        free: item == PairviFallbackProvider.openRouter && model.endsWith(':free'), capabilities: textOnly));
    }
    final cloud = await PairviFallbackSettings.readCloudflare(store: legacyStore);
    if (cloud != null) {
      candidates.add((provider: 'cloudflare_workers_ai', model: PairviFallbackProvider.cloudflare.model,
        key: cloud.token, account: cloud.accountId, free: false, capabilities: textOnly));
    }
    final registry = UniversalAiProviderRegistry();
    final customStore = UniversalAiCustomProviders(store: vaultStore);
    final customDefinitions = (await customStore.read()).toList();
    var definitionsChanged = false;
    for (final legacyId in [PairviFallbackProvider.custom1, PairviFallbackProvider.custom2]) {
      final config = await PairviFallbackSettings.readCustom(legacyId, store: legacyStore);
      if (config == null) continue;
      final endpoint = config.endpoint!;
      final baseUrl = endpoint.replace(path: endpoint.path.replaceFirst(RegExp(r'/chat/completions$'), '')).toString();
      final capabilities = <UniversalAiCapability>{
        UniversalAiCapability.text,
        if (config.vision) UniversalAiCapability.vision,
        if (config.jsonMode) UniversalAiCapability.structuredOutput,
      };
      UniversalAiProviderDefinition? definition;
      for (final item in customDefinitions) {
        if (item.name == config.name && item.baseUrl == baseUrl &&
            item.protocol == UniversalAiProtocol.customOpenAiChatCompletions &&
            item.auth == UniversalAiAuth.bearer &&
            item.customRequestPath == null && item.customRequestTemplate == null &&
            item.customResponseTextPath == null) {
          definition = item;
          break;
        }
      }
      if (definition == null) {
        final stem = 'legacy_pairvi_${legacyId.name}';
        var id = stem;
        var suffix = 2;
        while (customDefinitions.any((item) => item.id == id) || registry[id] != null) {
          id = '${stem}_$suffix';
          suffix++;
        }
        definition = UniversalAiProviderDefinition(id: id, name: config.name, baseUrl: baseUrl,
          protocol: UniversalAiProtocol.customOpenAiChatCompletions, auth: UniversalAiAuth.bearer,
          modelListPath: null, capabilities: capabilities);
        customDefinitions.add(definition);
        definitionsChanged = true;
      }
      if (registry[definition.id] == null) registry.add(definition);
      candidates.add((provider: definition.id, model: config.model, key: config.apiKey,
        account: null, free: false, capabilities: capabilities));
    }
    if (definitionsChanged) await customStore.save(customDefinitions);
    final vault = vaultStore == null ? const UniversalAiCredentialVault()
        : UniversalAiCredentialVault(store: vaultStore!);
    final catalog = UniversalAiCatalog(store: vaultStore);
    var added = 0;
    if (candidates.isEmpty) return 0;
    final createdSlots = <String>[];
    try {
      await catalog.update((current) async {
        final entries = current.toList();
        for (final candidate in candidates) {
          if (candidate.model == candidate.key) continue;
          final provider = registry[candidate.provider]!;
          String? slot;
          for (final existing in entries.where((entry) => entry.providerId == candidate.provider &&
              entry.accountId == candidate.account).map((entry) => entry.credentialSlotId).toSet()) {
            if (await vault.read(slotId: existing, provider: provider, accountId: candidate.account) == candidate.key) {
              slot = existing;
              break;
            }
          }
          if (slot != null && entries.any((entry) => entry.providerId == candidate.provider &&
              entry.modelId == candidate.model && entry.credentialSlotId == slot)) continue;
          final newSlot = slot ?? 'legacy_${DateTime.now().microsecondsSinceEpoch}_$added';
          final priority = entries.fold<int>(-1, (highest, entry) =>
            entry.priority > highest ? entry.priority : highest) + 1;
          final entry = UniversalAiCatalogEntry(providerId: candidate.provider, modelId: candidate.model,
            credentialSlotId: newSlot, accountId: candidate.account, freeConfirmed: candidate.free,
            priority: priority, capabilities: candidate.capabilities);
          UniversalAiCatalog.exportEntries([...entries, entry]);
          if (slot == null) {
            createdSlots.add(newSlot);
            await vault.save(slotId: newSlot, provider: provider, apiKey: candidate.key, accountId: candidate.account);
          }
          entries.add(entry);
          added++;
        }
        return entries;
      });
    } catch (_) {
      // A catalog write can fail after key storage. Delete only slots proven
      // absent from the saved catalog, never a key linked to an existing model.
      try {
        final linked = (await catalog.read()).map((entry) => entry.credentialSlotId).toSet();
        for (final slot in createdSlots.where((slot) => !linked.contains(slot))) {
          try { await vault.remove(slot); } catch (_) { /* preserve original import error */ }
        }
      } catch (_) { /* catalog state unknown; keep keys rather than delete a linked one */ }
      rethrow;
    }
    return added;
  }
}
