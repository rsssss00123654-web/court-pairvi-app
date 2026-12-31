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
    final candidates = <({String provider, String model, String key, String? account, bool free})>[];
    final geminiKey = await PairviAiSettings.readKey(store: legacyStore);
    final geminiModel = await PairviAiSettings.readModel(store: legacyStore);
    if (geminiKey != null && geminiModel != null) {
      candidates.add((provider: 'gemini', model: geminiModel, key: geminiKey, account: null, free: false));
    }
    for (final item in [PairviFallbackProvider.groq, PairviFallbackProvider.openRouter]) {
      final key = await PairviFallbackSettings.read(item, store: legacyStore);
      if (key == null) continue;
      final model = item == PairviFallbackProvider.openRouter
          ? await PairviFallbackSettings.readOpenRouterModel(store: legacyStore) : item.model;
      candidates.add((provider: item == PairviFallbackProvider.groq ? 'groq' : 'openrouter',
        model: model, key: key, account: null,
        free: item == PairviFallbackProvider.openRouter && model.endsWith(':free')));
    }
    final cloud = await PairviFallbackSettings.readCloudflare(store: legacyStore);
    if (cloud != null) {
      candidates.add((provider: 'cloudflare_workers_ai', model: PairviFallbackProvider.cloudflare.model,
        key: cloud.token, account: cloud.accountId, free: false));
    }
    final registry = UniversalAiProviderRegistry();
    final vault = vaultStore == null ? const UniversalAiCredentialVault()
        : UniversalAiCredentialVault(store: vaultStore!);
    final catalog = UniversalAiCatalog(store: vaultStore);
    var added = 0;
    if (candidates.isEmpty) return 0;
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
          credentialSlotId: newSlot, accountId: candidate.account, freeConfirmed: candidate.free, priority: priority);
        UniversalAiCatalog.exportEntries([...entries, entry]);
        if (slot == null) {
          await vault.save(slotId: newSlot, provider: provider, apiKey: candidate.key, accountId: candidate.account);
        }
        entries.add(entry);
        added++;
      }
      return entries;
    });
    return added;
  }
}
