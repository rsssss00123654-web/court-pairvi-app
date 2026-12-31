import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fallback.dart';
import 'package:court_pairvi_register/services/universal_ai_catalog.dart';
import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:court_pairvi_register/services/universal_ai_legacy_migration.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements PairviAiSettingsStore, UniversalAiVaultStore {
  final values = <String, String>{};
  bool failCatalog = false;
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async {
    if (failCatalog && name == 'universal_ai_model_catalog_v1') throw StateError('storage failure');
    values[name] = value;
  }
  @override
  Future<void> delete(String name) async { values.remove(name); }
}

void main() {
  test('legacy settings import is repeatable and retains original credentials', () async {
    final store = _Store();
    await PairviFallbackSettings.save(PairviFallbackProvider.openRouter, 'synthetic-openrouter-key', store: store);
    await PairviFallbackSettings.saveOpenRouterModel('vendor/model:free', store: store);
    await PairviFallbackSettings.save(PairviFallbackProvider.cloudflare, 'synthetic-cloudflare-key',
      accountId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', store: store);
    final originals = Map<String, String>.from(store.values);
    final migration = UniversalAiLegacyMigration(legacyStore: store, vaultStore: store);
    expect(await migration.copy(), 2);
    expect(await migration.copy(), 0);
    final entries = await UniversalAiCatalog(store: store).read();
    expect(entries, hasLength(2));
    expect(entries.singleWhere((entry) => entry.providerId == 'openrouter').freeConfirmed, isTrue);
    final cloud = entries.singleWhere((entry) => entry.providerId == 'cloudflare_workers_ai');
    expect(cloud.accountId, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
    expect(cloud.freeConfirmed, isFalse);
    for (final entry in originals.entries) { expect(store.values[entry.key], entry.value); }
    expect(UniversalAiCatalog.exportEntries(entries), isNot(contains('synthetic-openrouter-key')));
  });

  test('failed import never deletes or rewrites legacy settings', () async {
    final store = _Store();
    await PairviFallbackSettings.save(PairviFallbackProvider.groq, 'synthetic-groq-legacy-key', store: store);
    final originals = Map<String, String>.from(store.values);
    store.failCatalog = true;
    await expectLater(UniversalAiLegacyMigration(legacyStore: store, vaultStore: store).copy(),
      throwsA(isA<StateError>()));
    for (final entry in originals.entries) { expect(store.values[entry.key], entry.value); }
  });
}
