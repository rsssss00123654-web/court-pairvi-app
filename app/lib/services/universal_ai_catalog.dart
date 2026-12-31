import 'dart:convert';

import '../utils/secure_settings.dart';
import 'universal_ai_gateway.dart';

/// Persisted model selection; the credential itself is never stored here.
class UniversalAiCatalogEntry {
  const UniversalAiCatalogEntry({required this.providerId, required this.modelId,
    required this.credentialSlotId, this.enabled = true, this.priority = 0,
    this.freeConfirmed = false, this.capabilities = const {UniversalAiCapability.text}});
  final String providerId, modelId, credentialSlotId;
  final bool enabled, freeConfirmed;
  final int priority;
  final Set<UniversalAiCapability> capabilities;

  Map<String, Object> toJson() => {
    'providerId': providerId, 'modelId': modelId, 'credentialSlotId': credentialSlotId,
    'enabled': enabled, 'priority': priority, 'freeConfirmed': freeConfirmed,
    'capabilities': capabilities.map((item) => item.name).toList()..sort(),
  };

  static UniversalAiCatalogEntry fromJson(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => !const {
      'providerId', 'modelId', 'credentialSlotId', 'enabled', 'priority',
      'freeConfirmed', 'capabilities',
    }.contains(key))) throw const FormatException('Invalid model configuration');
    final provider = raw['providerId'], model = raw['modelId'], slot = raw['credentialSlotId'];
    final enabled = raw['enabled'], priority = raw['priority'], free = raw['freeConfirmed'];
    final capabilities = raw['capabilities'];
    if (provider is! String || !RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(provider) ||
        model is! String || !RegExp(r'^[a-zA-Z0-9_@./:+-]{1,200}$').hasMatch(model) ||
        slot is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(slot) ||
        enabled is! bool || priority is! int || priority < 0 || priority > 1000000 ||
        free is! bool || capabilities is! List || capabilities.any((c) => c is! String)) {
      throw const FormatException('Invalid model configuration');
    }
    final parsed = <UniversalAiCapability>{};
    for (final name in capabilities) {
      final matches = UniversalAiCapability.values.where((item) => item.name == name);
      if (matches.length != 1 || !parsed.add(matches.single)) {
        throw const FormatException('Invalid model capabilities');
      }
    }
    return UniversalAiCatalogEntry(providerId: provider, modelId: model,
      credentialSlotId: slot, enabled: enabled, priority: priority,
      freeConfirmed: free, capabilities: Set.unmodifiable(parsed));
  }
}

/// Stores model metadata separately from encrypted credential slots.
/// Import/export contains no API keys and never provisions credentials.
class UniversalAiCatalog {
  UniversalAiCatalog({this.store});
  final UniversalAiVaultStore? store;
  static const _key = 'universal_ai_model_catalog_v1';
  static const maxEncodedBytes = 1000000;

  Future<String?> _read() => store?.read(_key) ?? SecureSettings.read(_key);
  Future<void> _write(String value) => store?.write(_key, value) ?? SecureSettings.write(_key, value);

  static String exportEntries(List<UniversalAiCatalogEntry> entries) {
    final result = jsonEncode({'version': 1, 'models': entries.map((item) => item.toJson()).toList()});
    // Round-trip validation rejects duplicate targets and malformed entries.
    importEntries(result);
    return result;
  }

  static List<UniversalAiCatalogEntry> importEntries(String json) {
    if (utf8.encode(json).length > maxEncodedBytes) throw const FormatException('Catalog too large');
    final raw = jsonDecode(json);
    if (raw is! Map || raw.length != 2 || raw['version'] != 1 || raw['models'] is! List) {
      throw const FormatException('Invalid model catalog');
    }
    final entries = <UniversalAiCatalogEntry>[];
    final seen = <String>{};
    for (final item in raw['models'] as List) {
      final entry = UniversalAiCatalogEntry.fromJson(item);
      final id = jsonEncode([entry.providerId, entry.modelId, entry.credentialSlotId]);
      if (!seen.add(id)) throw const FormatException('Duplicate model selection');
      entries.add(entry);
    }
    return List.unmodifiable(entries);
  }

  Future<List<UniversalAiCatalogEntry>> read() async {
    final json = await _read();
    return json == null ? const [] : importEntries(json);
  }

  Future<void> save(List<UniversalAiCatalogEntry> entries) => _write(exportEntries(entries));

  static List<UniversalAiCatalogEntry> eligible(List<UniversalAiCatalogEntry> entries, {
    required UniversalAiCapability capability, bool allowUnknownCost = false,
  }) {
    final result = entries.where((entry) => entry.enabled &&
      entry.capabilities.contains(capability) && (allowUnknownCost || entry.freeConfirmed)).toList();
    result.sort((a, b) => a.priority.compareTo(b.priority));
    return List.unmodifiable(result);
  }
}
