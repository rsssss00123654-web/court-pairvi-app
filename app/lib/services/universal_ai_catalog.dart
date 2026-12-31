import 'dart:async';
import 'dart:convert';

import '../utils/secure_settings.dart';
import 'universal_ai_gateway.dart';

/// Persisted model selection; the credential itself is never stored here.
class UniversalAiCatalogEntry {
  const UniversalAiCatalogEntry({required this.providerId, required this.modelId,
    required this.credentialSlotId, this.enabled = true, this.priority = 0,
    this.freeConfirmed = false, this.capabilities = const {UniversalAiCapability.text},
    this.accountId});
  final String providerId, modelId, credentialSlotId;
  final bool enabled, freeConfirmed;
  final int priority;
  final Set<UniversalAiCapability> capabilities;
  final String? accountId;

  Map<String, Object> toJson() => {
    'providerId': providerId, 'modelId': modelId, 'credentialSlotId': credentialSlotId,
    'enabled': enabled, 'priority': priority, 'freeConfirmed': freeConfirmed,
    'capabilities': capabilities.map((item) => item.name).toList()..sort(),
    if (accountId != null) 'accountId': accountId!,
  };

  static UniversalAiCatalogEntry fromJson(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => !const {
      'providerId', 'modelId', 'credentialSlotId', 'enabled', 'priority',
      'freeConfirmed', 'capabilities', 'accountId',
    }.contains(key))) throw const FormatException('Invalid model configuration');
    final provider = raw['providerId'], model = raw['modelId'], slot = raw['credentialSlotId'];
    final enabled = raw['enabled'], priority = raw['priority'], free = raw['freeConfirmed'];
    final capabilities = raw['capabilities'];
    final accountId = raw['accountId'];
    if (provider is! String || !RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(provider) ||
        model is! String || !RegExp(r'^[a-zA-Z0-9_@./:+-]{1,200}$').hasMatch(model) ||
        slot is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(slot) ||
        enabled is! bool || priority is! int || priority < 0 || priority > 1000000 ||
        free is! bool || capabilities is! List || capabilities.any((c) => c is! String) ||
        (accountId != null && (accountId is! String || !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(accountId)))) {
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
      freeConfirmed: free, capabilities: Set.unmodifiable(parsed), accountId: accountId as String?);
  }
}

/// Stores model metadata separately from encrypted credential slots.
/// Import/export contains no API keys and never provisions credentials.
class UniversalAiCatalog {
  UniversalAiCatalog({this.store});
  final UniversalAiVaultStore? store;
  static const _key = 'universal_ai_model_catalog_v1';
  static const maxEncodedBytes = 1000000;
  static Future<void>? _updateTail;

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

  Future<T> _locked<T>(Future<T> Function() operation) async {
    final previous = _updateTail;
    final done = Completer<void>();
    final pending = done.future;
    _updateTail = pending;
    if (previous != null) await previous;
    try { return await operation(); } finally {
      done.complete();
      if (identical(_updateTail, pending)) _updateTail = null;
    }
  }

  Future<void> save(List<UniversalAiCatalogEntry> entries) =>
      _locked(() => _write(exportEntries(entries)));

  /// Read-modify-write within this isolate, so simultaneous settings pages
  /// do not silently overwrite each other's model changes.
  Future<List<UniversalAiCatalogEntry>> update(
      Future<List<UniversalAiCatalogEntry>> Function(List<UniversalAiCatalogEntry>) transform) =>
    _locked(() async {
      final current = await read();
      final next = await transform(current);
      await _write(exportEntries(next));
      return List.unmodifiable(next);
    });

  static List<UniversalAiCatalogEntry> eligible(List<UniversalAiCatalogEntry> entries, {
    required UniversalAiCapability capability, bool allowUnknownCost = false,
  }) {
    final result = entries.where((entry) => entry.enabled &&
      entry.capabilities.contains(capability) && (allowUnknownCost || entry.freeConfirmed)).toList();
    result.sort((a, b) => a.priority.compareTo(b.priority));
    return List.unmodifiable(result);
  }
}

/// Custom provider definitions are configuration only. Credentials live in
/// separate endpoint-bound vault slots and are never part of this document.
class UniversalAiCustomProviders {
  UniversalAiCustomProviders({this.store});
  final UniversalAiVaultStore? store;
  static const _key = 'universal_ai_custom_providers_v1';

  static String exportDefinitions(List<UniversalAiProviderDefinition> definitions) {
    final registry = UniversalAiProviderRegistry();
    final entries = <Map<String, Object?>>[];
    for (final item in definitions) {
      registry.add(item);
      item.headers('synthetic-config-validation');
      if (item.additionalHeaders.isNotEmpty || item.name.trim().isEmpty || item.name.length > 80 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(item.name)) {
        throw const FormatException('Invalid custom provider configuration');
      }
      if ((item.customRequestTemplate != null || item.customResponseTextPath != null) &&
          item.protocol != UniversalAiProtocol.customOpenAiChatCompletions) {
        throw const FormatException('REST mapping requires the custom Chat protocol');
      }
      if (item.customRequestTemplate != null) {
        UniversalAiProtocolAdapter.validateCustomRequestTemplate(item.customRequestTemplate!);
      }
      if (item.customResponseTextPath != null &&
          (item.customResponseTextPath!.length > 500 ||
           !item.customResponseTextPath!.startsWith('/'))) {
        throw const FormatException('Invalid custom response mapping');
      }
      for (final path in [item.modelListItemsPath, item.modelIdPath, item.modelNamePath,
          item.modelCapabilitiesPath]) {
        if (path != null && (path.length > 500 || !path.startsWith('/'))) {
          throw const FormatException('Invalid model-list response mapping');
        }
      }
      item.endpoint('synthetic_model');
      if (item.modelListPath != null &&
          (!RegExp(r'^/[A-Za-z0-9_./-]+$').hasMatch(item.modelListPath!) ||
           item.modelListPath!.split('/').any((segment) => segment == '.' || segment == '..'))) {
        throw const FormatException('Invalid model-list path');
      }
      entries.add({'id': item.id, 'name': item.name, 'baseUrl': item.baseUrl,
        'protocol': item.protocol.name, 'auth': item.auth.name, 'modelListPath': item.modelListPath,
        if (item.customRequestPath != null) 'customRequestPath': item.customRequestPath!,
        if (item.customRequestTemplate != null) 'customRequestTemplate': item.customRequestTemplate!,
        if (item.customResponseTextPath != null) 'customResponseTextPath': item.customResponseTextPath!,
        if (item.modelListItemsPath != null) 'modelListItemsPath': item.modelListItemsPath!,
        if (item.modelIdPath != null) 'modelIdPath': item.modelIdPath!,
        if (item.modelNamePath != null) 'modelNamePath': item.modelNamePath!,
        if (item.modelCapabilitiesPath != null) 'modelCapabilitiesPath': item.modelCapabilitiesPath!,
        'capabilities': item.capabilities.map((capability) => capability.name).toList()..sort(),
        if (item.allowLoopbackHttp) 'allowLoopbackHttp': true,
        if (item.auth == UniversalAiAuth.customHeader) ...{
          'customAuthHeader': item.customAuthHeader, 'customAuthPrefix': item.customAuthPrefix,
        }});
    }
    final result = jsonEncode({'version': 1, 'providers': entries});
    if (utf8.encode(result).length > UniversalAiCatalog.maxEncodedBytes) {
      throw const FormatException('Provider configuration too large');
    }
    return result;
  }

  static List<UniversalAiProviderDefinition> importDefinitions(String json) {
    if (utf8.encode(json).length > UniversalAiCatalog.maxEncodedBytes) {
      throw const FormatException('Provider configuration too large');
    }
    final raw = jsonDecode(json);
    if (raw is! Map || raw.length != 2 || raw['version'] != 1 || raw['providers'] is! List) {
      throw const FormatException('Invalid provider configuration');
    }
    final definitions = <UniversalAiProviderDefinition>[];
    for (final value in raw['providers'] as List) {
      if (value is! Map || value.length < 6 || value.length > 17 || value.keys.any((key) => !const {
        'id', 'name', 'baseUrl', 'protocol', 'auth', 'modelListPath', 'customRequestPath', 'customRequestTemplate', 'customResponseTextPath', 'modelListItemsPath', 'modelIdPath', 'modelNamePath', 'modelCapabilitiesPath', 'customAuthHeader', 'customAuthPrefix', 'allowLoopbackHttp', 'capabilities',
      }.contains(key)) || value['id'] is! String || value['name'] is! String ||
          value['baseUrl'] is! String || value['protocol'] is! String || value['auth'] is! String ||
          !const {'id', 'name', 'baseUrl', 'protocol', 'auth', 'modelListPath'}.every(value.containsKey) ||
          (value['modelListPath'] != null && value['modelListPath'] is! String) ||
          (value['customRequestPath'] != null && value['customRequestPath'] is! String) ||
          (value['customRequestTemplate'] != null && value['customRequestTemplate'] is! String) ||
          (value['customResponseTextPath'] != null && value['customResponseTextPath'] is! String) ||
          (value['modelListItemsPath'] != null && value['modelListItemsPath'] is! String) ||
          (value['modelIdPath'] != null && value['modelIdPath'] is! String) ||
          (value['modelNamePath'] != null && value['modelNamePath'] is! String) ||
          (value['modelCapabilitiesPath'] != null && value['modelCapabilitiesPath'] is! String) ||
          (value.containsKey('allowLoopbackHttp') && value['allowLoopbackHttp'] is! bool) ||
          (value.containsKey('capabilities') && (value['capabilities'] is! List ||
            (value['capabilities'] as List).any((capability) => capability is! String))) ||
          (value.containsKey('customAuthHeader') && value['customAuthHeader'] is! String) ||
          (value.containsKey('customAuthPrefix') && value['customAuthPrefix'] is! String)) {
        throw const FormatException('Invalid provider configuration');
      }
      final protocols = UniversalAiProtocol.values.where((v) => v.name == value['protocol']);
      final auth = UniversalAiAuth.values.where((v) => v.name == value['auth']);
      if (protocols.length != 1 || auth.length != 1) {
        throw const FormatException('Invalid provider protocol');
      }
      if ((value['customRequestPath'] != null || value['customRequestTemplate'] != null ||
           value['customResponseTextPath'] != null) &&
          protocols.single != UniversalAiProtocol.customOpenAiChatCompletions) {
        throw const FormatException('Custom REST mapping requires the custom Chat protocol');
      }
      if ((auth.single == UniversalAiAuth.customHeader) !=
          (value.containsKey('customAuthHeader') && value.containsKey('customAuthPrefix')) ||
          value.containsKey('customAuthHeader') != value.containsKey('customAuthPrefix')) {
        throw const FormatException('Invalid custom authentication configuration');
      }
      final capabilities = <UniversalAiCapability>{};
      for (final name in (value['capabilities'] as List? ?? const ['text'])) {
        final match = UniversalAiCapability.values.where((item) => item.name == name);
        if (match.length != 1 || !capabilities.add(match.single)) {
          throw const FormatException('Invalid provider capabilities');
        }
      }
      definitions.add(UniversalAiProviderDefinition(id: value['id'] as String,
        name: value['name'] as String, baseUrl: value['baseUrl'] as String,
        protocol: protocols.single, auth: auth.single, modelListPath: value['modelListPath'] as String?,
        customRequestPath: value['customRequestPath'] as String?,
        customRequestTemplate: value['customRequestTemplate'] as String?,
        customResponseTextPath: value['customResponseTextPath'] as String?,
        modelListItemsPath: value['modelListItemsPath'] as String?,
        modelIdPath: value['modelIdPath'] as String?,
        modelNamePath: value['modelNamePath'] as String?,
        modelCapabilitiesPath: value['modelCapabilitiesPath'] as String?,
        customAuthHeader: value['customAuthHeader'] as String?,
        customAuthPrefix: value['customAuthPrefix'] as String? ?? '', capabilities: Set.unmodifiable(capabilities),
        allowLoopbackHttp: value['allowLoopbackHttp'] as bool? ?? false));
    }
    exportDefinitions(definitions); // Revalidate endpoints and uniqueness.
    return List.unmodifiable(definitions);
  }

  Future<List<UniversalAiProviderDefinition>> read() async {
    final json = await (store?.read(_key) ?? SecureSettings.read(_key));
    return json == null ? const [] : importDefinitions(json);
  }

  Future<void> save(List<UniversalAiProviderDefinition> definitions) {
    final json = exportDefinitions(definitions);
    return store?.write(_key, json) ?? SecureSettings.write(_key, json);
  }
}
