import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/ai_spending_budget.dart';
import '../services/universal_ai_catalog.dart';
import '../services/universal_ai_gateway.dart';
import '../services/universal_ai_usage.dart';
import '../services/universal_ai_legacy_migration.dart';
import '../services/pairvi_ai.dart';

class _UniversalAiPairviSettingsStore implements PairviAiSettingsStore {
  const _UniversalAiPairviSettingsStore(this.store);
  final UniversalAiVaultStore store;
  @override Future<String?> read(String key) => store.read(key);
  @override Future<void> write(String key, String value) => store.write(key, value);
  @override Future<void> delete(String key) => store.delete(key);
}

/// Offline configuration: saving never contacts a provider or tests a key.
class UniversalAiSettingsScreen extends StatefulWidget {
  const UniversalAiSettingsScreen({super.key, this.store, this.transport, this.legacyStore});
  final UniversalAiVaultStore? store;
  final UniversalAiTransport? transport;
  final PairviAiSettingsStore? legacyStore;
  @override
  State<UniversalAiSettingsScreen> createState() => _UniversalAiSettingsScreenState();
}

class _UniversalAiSettingsScreenState extends State<UniversalAiSettingsScreen> {
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _accountId = TextEditingController();
  final _customId = TextEditingController(), _customName = TextEditingController();
  final _customUrl = TextEditingController(), _customModels = TextEditingController();
  final _customRequestPath = TextEditingController();
  final _customRequestTemplate = TextEditingController();
  final _customResponseTextPath = TextEditingController();
  final _customModelItemsPath = TextEditingController();
  final _customModelIdPath = TextEditingController();
  final _customModelNamePath = TextEditingController();
  final _customModelCapabilitiesPath = TextEditingController();
  final _customHeader = TextEditingController();
  final _providerImportJson = TextEditingController();
  final _dailySpending = TextEditingController();
  final _monthlySpending = TextEditingController();
  UniversalAiProviderRegistry _registry = UniversalAiProviderRegistry();
  UniversalAiProtocol _protocol = UniversalAiProtocol.customOpenAiChatCompletions;
  UniversalAiAuth _auth = UniversalAiAuth.bearer;
  String _customPrefix = '';
  String? _providerId;
  bool _free = false, _busy = true;
  bool _allowLoopbackHttp = false;
  String _status = '';
  Timer? _autoDiscoveryTimer;
  List<UniversalAiCatalogEntry> _entries = const [];
  List<UniversalAiProviderDefinition> _customProviders = const [];
  String? _editingCustomId;
  List<UniversalAiModelDefinition> _models = const [];
  List<UniversalAiUsageEntry> _usage = const [];
  Map<String, String> _healthStatuses = const {};
  int _dailyRequestLimit = 50;

  UniversalAiCatalog get _catalog => UniversalAiCatalog(store: widget.store);
  UniversalAiCredentialVault get _vault => widget.store == null
      ? const UniversalAiCredentialVault() : UniversalAiCredentialVault(store: widget.store!);
  PairviAiSettingsStore? get _settingsStore => widget.store == null
      ? null : _UniversalAiPairviSettingsStore(widget.store!);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final registry = UniversalAiProviderRegistry();
      final customProviders = await UniversalAiCustomProviders(store: widget.store).read();
      for (final provider in customProviders) {
        registry.add(provider);
      }
      final entries = (await _catalog.read()).toList()
        ..sort((left, right) => left.priority.compareTo(right.priority));
      List<UniversalAiUsageEntry> usage = const [];
      try { usage = await UniversalAiUsage(store: widget.store).read(); } catch (_) { /* keep existing statistics untouched */ }
      final health = UniversalAiHealth(store: widget.store);
      await health.restore();
      final healthStatuses = <String, String>{};
      for (final entry in entries) {
        final provider = registry[entry.providerId];
        if (provider == null) continue;
        String endpoint;
        try { endpoint = provider.rootUri(accountId: entry.accountId).toString(); }
        catch (_) { continue; }
        final targetKey = UniversalAiTarget(providerId: entry.providerId,
          modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key;
        if (!health.credentialAvailable(jsonEncode([endpoint, entry.credentialSlotId]))) {
          healthStatuses[targetKey] = 'Key को provider ने अस्वीकार किया';
        } else if (!health.available(endpoint)) {
          healthStatuses[targetKey] = 'Provider cooldown सक्रिय';
        }
      }
      final dailyLimit = await PairviAiSettings.readDailyLimit(store: _settingsStore);
      try {
        final spending = await AiSpendingBudget(store: _vault.store).limits();
        if (mounted) {
          _dailySpending.text = '${spending.daily}';
          _monthlySpending.text = '${spending.monthly}';
        }
      } catch (_) {
        // Keep the fields empty on a ledger error; never overwrite its data.
      }
      if (mounted) setState(() { _entries = entries; _registry = registry;
        _customProviders = customProviders; _usage = usage; _dailyRequestLimit = dailyLimit;
        _healthStatuses = healthStatuses; });
    } catch (_) {
      if (mounted) setState(() => _status = 'सुरक्षित मॉडल सूची पढ़ी नहीं जा सकी।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveCustom() async {
    if (_busy) return;
    setState(() { _busy = true; _status = ''; });
    try {
      final definitions = await UniversalAiCustomProviders(store: widget.store).read();
      final path = _customModels.text.trim();
      final provider = UniversalAiProviderDefinition(id: _customId.text.trim(),
        name: _customName.text.trim(), baseUrl: _customUrl.text.trim(),
        protocol: _protocol, auth: _auth, modelListPath: path.isEmpty ? null : path,
        customRequestPath: _protocol == UniversalAiProtocol.customOpenAiChatCompletions &&
            _customRequestPath.text.trim().isNotEmpty ? _customRequestPath.text.trim() : null,
        customRequestTemplate: _protocol == UniversalAiProtocol.customOpenAiChatCompletions &&
            _customRequestTemplate.text.trim().isNotEmpty ? _customRequestTemplate.text.trim() : null,
        customResponseTextPath: _protocol == UniversalAiProtocol.customOpenAiChatCompletions &&
            _customResponseTextPath.text.trim().isNotEmpty ? _customResponseTextPath.text.trim() : null,
        modelListItemsPath: _customModelItemsPath.text.trim().isEmpty ? null : _customModelItemsPath.text.trim(),
        modelIdPath: _customModelIdPath.text.trim().isEmpty ? null : _customModelIdPath.text.trim(),
        modelNamePath: _customModelNamePath.text.trim().isEmpty ? null : _customModelNamePath.text.trim(),
        modelCapabilitiesPath: _customModelCapabilitiesPath.text.trim().isEmpty ? null : _customModelCapabilitiesPath.text.trim(),
        customAuthHeader: _auth == UniversalAiAuth.customHeader ? _customHeader.text.trim() : null,
        customAuthPrefix: _auth == UniversalAiAuth.customHeader ? _customPrefix : '',
        allowLoopbackHttp: _allowLoopbackHttp);
      final updated = [...definitions];
      final editingId = _editingCustomId;
      if (editingId != null) {
        final index = updated.indexWhere((item) => item.id == editingId);
        if (index < 0 || provider.id != editingId) throw const FormatException('Provider changed');
        updated[index] = provider;
      } else {
        updated.add(provider);
      }
      await UniversalAiCustomProviders(store: widget.store).save(updated);
      final registry = UniversalAiProviderRegistry();
      for (final item in updated) { registry.add(item); }
      if (!mounted) return;
      _key.clear();
      _customId.clear(); _customName.clear(); _customUrl.clear(); _customModels.clear();
      _customRequestPath.clear(); _customHeader.clear();
      _customRequestTemplate.clear(); _customResponseTextPath.clear();
      _customModelItemsPath.clear(); _customModelIdPath.clear(); _customModelNamePath.clear();
      _customModelCapabilitiesPath.clear();
      setState(() { _registry = registry; _customProviders = updated; _providerId = provider.id;
        _editingCustomId = null; _status = 'सेवा सुरक्षित हुई।'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'सेवा सुरक्षित नहीं हुई। ID, HTTPS URL और endpoint जाँचें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _editCustom(UniversalAiProviderDefinition provider) {
    setState(() {
      _editingCustomId = provider.id;
      _customId.text = provider.id;
      _customName.text = provider.name;
      _customUrl.text = provider.baseUrl;
      _customModels.text = provider.modelListPath ?? '';
      _customRequestPath.text = provider.customRequestPath ?? '';
      _customRequestTemplate.text = provider.customRequestTemplate ?? '';
      _customResponseTextPath.text = provider.customResponseTextPath ?? '';
      _customModelItemsPath.text = provider.modelListItemsPath ?? '';
      _customModelIdPath.text = provider.modelIdPath ?? '';
      _customModelNamePath.text = provider.modelNamePath ?? '';
      _customModelCapabilitiesPath.text = provider.modelCapabilitiesPath ?? '';
      _customHeader.text = provider.customAuthHeader ?? '';
      _customPrefix = provider.customAuthPrefix;
      _protocol = provider.protocol;
      _auth = provider.auth;
      _allowLoopbackHttp = provider.allowLoopbackHttp;
    });
  }

  Future<void> _copyLegacy() async {
    if (_busy) return;
    setState(() { _busy = true; _status = ''; });
    try {
      final count = await UniversalAiLegacyMigration(legacyStore: widget.legacyStore,
        vaultStore: widget.store).copy();
      final entries = (await _catalog.read()).toList()
        ..sort((left, right) => left.priority.compareTo(right.priority));
      if (mounted) setState(() { _entries = entries; _status = '$count पुरानी मॉडल सेटिंग जोड़ी गईं।'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'पुरानी सेटिंग आयात नहीं हुई। मौजूदा सेटिंग सुरक्षित है।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importCustomProviders() async {
    if (_busy) return;
    setState(() { _busy = true; _status = ''; });
    try {
      final imported = UniversalAiCustomProviders.importDefinitions(_providerImportJson.text.trim());
      final next = [..._customProviders, ...imported];
      final encoded = UniversalAiCustomProviders.exportDefinitions(next);
      final checked = UniversalAiCustomProviders.importDefinitions(encoded);
      await UniversalAiCustomProviders(store: widget.store).save(checked);
      final registry = UniversalAiProviderRegistry();
      for (final provider in checked) { registry.add(provider); }
      _providerImportJson.clear();
      if (mounted) setState(() { _customProviders = checked; _registry = registry;
        _status = '${imported.length} provider configuration आयात हुईं। API keys आयात नहीं होतीं।'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'Provider JSON अमान्य है या ID पहले से मौजूद है। मौजूदा API keys नहीं बदलीं।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportCustomProviders() async {
    final json = UniversalAiCustomProviders.exportDefinitions(_customProviders);
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Provider config export'),
      content: SizedBox(width: 560, child: SingleChildScrollView(child: SelectableText(json))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('बंद करें')),
        FilledButton(onPressed: () async {
          await Clipboard.setData(ClipboardData(text: json));
          if (ctx.mounted) Navigator.pop(ctx);
          if (mounted) setState(() => _status = 'Credential-free provider config कॉपी हुआ।');
        }, child: const Text('कॉपी करें')),
      ],
    ));
  }

  UniversalAiCatalogEntry _copy(UniversalAiCatalogEntry entry, {bool? enabled, int? priority}) =>
    UniversalAiCatalogEntry(providerId: entry.providerId, modelId: entry.modelId,
      credentialSlotId: entry.credentialSlotId, enabled: enabled ?? entry.enabled,
      priority: priority ?? entry.priority, freeConfirmed: entry.freeConfirmed,
      capabilities: entry.capabilities, accountId: entry.accountId);

  Future<void> _changeModel(UniversalAiCatalogEntry item, String action) async {
    if (_busy) return;
    if (action == 'remove_key') {
      await _removeCredentialSlot(item);
      return;
    }
    setState(() { _busy = true; _status = ''; });
    try {
      final ordered = await _catalog.update((current) async {
      final entries = current.toList()
        ..sort((left, right) => left.priority.compareTo(right.priority));
      final index = entries.indexWhere((entry) => entry.providerId == item.providerId &&
        entry.modelId == item.modelId && entry.credentialSlotId == item.credentialSlotId);
      if (index < 0) throw const FormatException('Model changed');
      if (action == 'toggle') {
        entries[index] = _copy(entries[index], enabled: !entries[index].enabled);
      } else if (action == 'remove') {
        // A credential may be shared by other models or an in-flight task.
        // Remove only this model; never silently delete the key slot.
        entries.removeAt(index);
      } else {
        final destination = index + (action == 'up' ? -1 : 1);
        if (destination >= 0 && destination < entries.length) {
          final entry = entries.removeAt(index);
          entries.insert(destination, entry);
        }
      }
      return [for (var i = 0; i < entries.length; i++) _copy(entries[i], priority: i)];
      });
      if (mounted) setState(() { _entries = ordered; _status = 'मॉडल सूची सुरक्षित हुई।'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'मॉडल सूची सुरक्षित नहीं हुई।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeCredentialSlot(UniversalAiCatalogEntry item) async {
    final linkedCount = _entries.where((entry) => entry.credentialSlotId == item.credentialSlotId).length;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('API Key हटाएँ?'),
      content: Text('इस Key से जुड़े $linkedCount मॉडल और सुरक्षित Key हटेंगे। दूसरे Key slots नहीं बदलेंगे।'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द')),
        FilledButton(key: const ValueKey('universal-remove-key-confirm'),
          onPressed: () => Navigator.pop(ctx, true), child: const Text('Key हटाएँ')),
      ],
    ));
    if (!mounted || confirmed != true || _busy) return;
    setState(() { _busy = true; _status = ''; });
    var credentialRestored = true;
    try {
      final linked = _entries.where((entry) => entry.credentialSlotId == item.credentialSlotId).toList();
      final provider = _registry[item.providerId];
      final savedKey = provider == null ? null : await _vault.read(slotId: item.credentialSlotId,
        provider: provider, accountId: item.accountId);
      late final List<UniversalAiCatalogEntry> next;
      try {
        await _vault.remove(item.credentialSlotId);
        next = await _catalog.update((current) async => current
          .where((entry) => entry.credentialSlotId != item.credentialSlotId).toList());
      } catch (_) {
        // Restore the still-bound credential if secure deletion or the catalog
        // write fails, so a partial key lifecycle operation does not strand
        // configured models without a usable key.
        if (savedKey != null && provider != null) {
          try {
            await _vault.save(slotId: item.credentialSlotId, provider: provider,
              apiKey: savedKey, accountId: item.accountId);
          } catch (_) { credentialRestored = false; }
        }
        rethrow;
      }
      var healthCleaned = true;
      try {
        final health = UniversalAiHealth(store: widget.store);
        await health.restore();
        for (final entry in linked) {
          final linkedProvider = _registry[entry.providerId];
          if (linkedProvider == null) continue;
          health.resetCredential(jsonEncode([linkedProvider.rootUri(accountId: entry.accountId).toString(),
            item.credentialSlotId]));
        }
        await health.persist();
      } catch (_) {
        healthCleaned = false;
      }
      if (mounted) setState(() { _entries = next; _status = healthCleaned
        ? 'API Key और उससे जुड़े मॉडल हटाए गए।'
        : 'API Key और मॉडल हटाए गए; health status साफ नहीं हो सका।'; });
    } catch (_) {
      if (mounted) setState(() => _status = credentialRestored
        ? 'API Key नहीं हटाई गई; मॉडल सूची सुरक्षित है।'
        : 'Key सुरक्षित रूप से restore नहीं हो सकी; मॉडल हटाकर Key फिर जोड़ें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _detect(String value) {
    final candidate = _registry.detectUniqueKeyProvider(value.trim());
    _autoDiscoveryTimer?.cancel();
    setState(() {
      _models = const [];
      _providerId = candidate?.id;
    });
    // A pasted, uniquely recognized key may discover models from that
    // provider's documented list endpoint. Ambiguous keys are never probed.
    final key = value.trim();
    if (candidate?.modelListPath != null && RegExp(r'^[!-~]{12,4096}$').hasMatch(key)) {
      _autoDiscoveryTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && !_busy && _key.text.trim() == key && _providerId == candidate!.id) {
          _discover();
        }
      });
    }
  }

  Future<void> _discover() async {
    _autoDiscoveryTimer?.cancel();
    final provider = _registry[_providerId ?? ''];
    final apiKey = _key.text.trim();
    if (provider == null || !RegExp(r'^[!-~]{12,4096}$').hasMatch(apiKey)) {
      setState(() => _status = 'पहले सेवा और मान्य API Key चुनें।');
      return;
    }
    setState(() { _busy = true; _status = ''; _models = const []; });
    try {
      final models = await const UniversalAiGateway().discoverModels(provider: provider,
        apiKey: apiKey, transport: widget.transport ?? const UniversalAiIoTransport(),
        accountId: provider.baseUrl.contains('{account_id}') ? _accountId.text.trim() : null);
      if (mounted) setState(() { _models = models; _status = '${models.length} मॉडल मिले।'; });
    } on UniversalAiException catch (error) {
      final message = switch (error.statusCode) {
        401 => 'API Key स्वीकार नहीं हुई।',
        403 => 'इस Key को मॉडल सूची की अनुमति नहीं है।',
        404 => 'मॉडल सूची का endpoint उपलब्ध नहीं है।',
        429 => 'सेवा की अनुरोध सीमा पूरी हुई। बाद में पुनः प्रयास करें।',
        _ => 'मॉडल सूची नहीं मिली; Model ID स्वयं लिखें।',
      };
      if (mounted) setState(() => _status = message);
    } catch (_) {
      if (mounted) setState(() => _status = 'मॉडल सूची नहीं मिली; Model ID स्वयं लिखें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sends one minimal, non-document request only after the user explicitly
  /// taps API test. Providers without a verified model-list endpoint can still
  /// be checked with a manually supplied model ID.
  Future<void> _testConnection() async {
    if (_busy) return;
    _autoDiscoveryTimer?.cancel();
    final provider = _registry[_providerId ?? ''];
    final apiKey = _key.text.trim();
    final modelId = _model.text.trim();
    if (provider == null || modelId.isEmpty ||
        !RegExp(r'^[!-~]{12,4096}$').hasMatch(apiKey)) {
      setState(() => _status = 'सेवा, API Key और Model ID भरें।');
      return;
    }
    if (!_free) {
      setState(() => _status = 'API test के लिए मॉडल का निःशुल्क होना पुष्टि करें।');
      return;
    }
    final accountId = provider.baseUrl.contains('{account_id}')
        ? _accountId.text.trim() : null;
    setState(() { _busy = true; _status = ''; });
    try {
      await const UniversalAiGateway().execute(
        provider: provider,
        apiKey: apiKey,
        request: UniversalAiRequest(model: modelId,
          instruction: 'Reply with OK only.', prompt: 'Reply with OK only.'),
        transport: widget.transport ?? const UniversalAiIoTransport(),
        accountId: accountId,
        timeout: const Duration(seconds: 20),
        maxResponseBytes: 64000,
        beforeAttempt: () => PairviAiSettings.reserveRequest(store: _settingsStore),
        reserveCost: () => AiSpendingBudget(store: _vault.store).reserve(0),
        reconcileCost: (reservation, usage) =>
            AiSpendingBudget(store: _vault.store).reconcile(reservation, 0),
      );
      // A successful user-initiated test revalidates only the exact saved
      // provider/model/key slot that supplied the same typed key.
      final endpoint = provider.rootUri(accountId: accountId).toString();
      final health = UniversalAiHealth(store: widget.store);
      await health.restore();
      final revalidatedTargets = <String>{};
      for (final entry in await _catalog.read()) {
        if (entry.providerId != provider.id || entry.modelId != modelId ||
            entry.accountId != accountId) continue;
        final savedKey = await _vault.read(slotId: entry.credentialSlotId,
          provider: provider, accountId: accountId);
        if (savedKey == apiKey) {
          health.resetCredential(jsonEncode([endpoint, entry.credentialSlotId]));
          revalidatedTargets.add(UniversalAiTarget(providerId: entry.providerId,
            modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key);
        }
      }
      await health.persist();
      if (mounted) setState(() {
        _healthStatuses = Map.of(_healthStatuses)..removeWhere((key, _) => revalidatedTargets.contains(key));
        _status = 'API connection सफल है।';
      });
    } on UniversalAiException catch (error) {
      if (mounted) setState(() => _status = switch (error.statusCode) {
        401 => 'API Key स्वीकार नहीं हुई।',
        403 => 'इस Key को चुने model की अनुमति नहीं है।',
        404 => 'Endpoint या Model ID उपलब्ध नहीं है।',
        429 => 'Provider की rate limit या quota लागू है।',
        _ => 'API connection सफल नहीं हुआ: ${error.message}',
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'API connection सफल नहीं हुआ। Provider और Model ID जाँचें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final provider = _registry[_providerId ?? ''];
    if (provider == null) {
      setState(() => _status = 'सेवा चुनें।');
      return;
    }
    final apiKey = _key.text.trim();
    final modelId = _model.text.trim();
    if (apiKey.isNotEmpty && modelId == apiKey) {
      setState(() => _status = 'Model ID में API Key न भरें।');
      return;
    }
    final accountId = provider.baseUrl.contains('{account_id}') ? _accountId.text.trim() : null;
    UniversalAiModelDefinition? discoveredModel;
    for (final candidate in _models) {
      if (candidate.id == modelId) { discoveredModel = candidate; break; }
    }
    final modelCapabilities = discoveredModel?.capabilities ?? const {UniversalAiCapability.text};
    setState(() { _busy = true; _status = ''; });
    try {
      final next = await _catalog.update((entries) async {
        String? existingSlot;
        for (final slot in entries.where((entry) => entry.providerId == provider.id && entry.accountId == accountId)
            .map((entry) => entry.credentialSlotId).toSet()) {
          if (await _vault.read(slotId: slot, provider: provider, accountId: accountId) == apiKey) {
            existingSlot = slot;
            break;
          }
        }
        final slot = existingSlot ?? 'slot_${DateTime.now().microsecondsSinceEpoch}';
        if (entries.any((entry) => entry.providerId == provider.id &&
            entry.modelId == modelId && entry.credentialSlotId == slot)) {
          throw const FormatException('duplicate');
        }
        final ordered = entries.toList()..sort((left, right) => left.priority.compareTo(right.priority));
        final updated = [for (var i = 0; i < ordered.length; i++) _copy(ordered[i], priority: i),
          UniversalAiCatalogEntry(providerId: provider.id, modelId: modelId,
            credentialSlotId: slot, freeConfirmed: _free, priority: ordered.length,
            capabilities: modelCapabilities, accountId: accountId)];
        // Validate metadata before creating a credential slot. A failed catalog
        // write can leave only an unreachable secure slot, never lose old data.
        UniversalAiCatalog.exportEntries(updated);
        if (existingSlot == null) {
          await _vault.save(slotId: slot, provider: provider, apiKey: apiKey, accountId: accountId);
        }
        return updated;
      });
      if (!mounted) return;
      _key.clear();
      _model.clear();
      setState(() { _entries = next; _free = false; _status = 'मॉडल सुरक्षित हुआ।'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'सेटिंग सुरक्षित नहीं हुई। Key, मॉडल और duplicate जाँचें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setDailyRequestLimit(int? value) async {
    if (value == null || _busy) return;
    setState(() { _busy = true; _status = ''; });
    try {
      await PairviAiSettings.saveDailyLimit(value, store: _settingsStore);
      if (mounted) setState(() { _dailyRequestLimit = value; _status = 'दैनिक AI अनुरोध सीमा सुरक्षित हुई।'; });
    } catch (_) {
      if (mounted) setState(() => _status = 'दैनिक AI अनुरोध सीमा सुरक्षित नहीं हुई।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveSpendingLimits() async {
    if (_busy) return;
    final daily = int.tryParse(_dailySpending.text.trim());
    final monthly = int.tryParse(_monthlySpending.text.trim());
    if (daily == null || monthly == null || daily < 0 || monthly < 0 ||
        daily > 1000000000000 || monthly > 1000000000000) {
      setState(() => _status = 'खर्च सीमा के लिए मान्य पूर्ण संख्या भरें।');
      return;
    }
    setState(() { _busy = true; _status = ''; });
    try {
      await AiSpendingBudget(store: _vault.store).setLimits(daily: daily, monthly: monthly);
      if (mounted) setState(() => _status = 'खर्च सीमा सुरक्षित हुई।');
    } catch (_) {
      if (mounted) setState(() => _status = 'खर्च सीमा सुरक्षित नहीं हुई।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _autoDiscoveryTimer?.cancel();
    _key.dispose(); _model.dispose(); _accountId.dispose(); _customId.dispose(); _customName.dispose();
    _customUrl.dispose(); _customModels.dispose(); _customRequestPath.dispose();
    _customRequestTemplate.dispose(); _customResponseTextPath.dispose();
    _customModelItemsPath.dispose(); _customModelIdPath.dispose(); _customModelNamePath.dispose();
    _customModelCapabilitiesPath.dispose();
    _dailySpending.dispose(); _monthlySpending.dispose();
    _customHeader.dispose(); _providerImportJson.dispose(); super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final providers = _registry.all;
    return Scaffold(
      appBar: AppBar(title: const Text('Universal AI मॉडल')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(key: const ValueKey('universal-ai-key'), controller: _key, enabled: !_busy, obscureText: true, autocorrect: false,
          enableSuggestions: false, enableIMEPersonalizedLearning: false,
          maxLengthEnforcement: MaxLengthEnforcement.none,
          onChanged: _detect, decoration: const InputDecoration(labelText: 'API Key')),
        DropdownButtonFormField<String>(value: _providerId,
          decoration: const InputDecoration(labelText: 'सेवा / Provider'),
          items: [for (final item in providers)
            DropdownMenuItem(value: item.id, child: Text(item.name))],
          onChanged: _busy ? null : (value) => setState(() { _providerId = value; _models = const []; })),
        if (_registry[_providerId ?? '']?.baseUrl.contains('{account_id}') == true)
          TextField(key: const ValueKey('universal-ai-account'), controller: _accountId, enabled: !_busy,
            autocorrect: false, enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Cloudflare Account ID')),
        OutlinedButton(onPressed: _busy ? null : _discover, child: const Text('उपलब्ध मॉडल देखें')),
        if (_models.isNotEmpty)
          SizedBox(height: 180, child: ListView.builder(itemCount: _models.length,
            itemBuilder: (_, index) => ListTile(title: Text(_models[index].displayName),
              subtitle: Text('${_models[index].id}\n${_capabilityLabel(_models[index].capabilities)}'),
              isThreeLine: true,
              onTap: () => setState(() => _model.text = _models[index].id)))),
        TextField(key: const ValueKey('universal-ai-model'), controller: _model, enabled: !_busy, autocorrect: false, enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Model ID')),
        OutlinedButton(key: const ValueKey('universal-ai-test-connection'),
          onPressed: _busy ? null : _testConnection, child: const Text('API connection test')),
        DropdownButtonFormField<int>(value: _dailyRequestLimit, isExpanded: true,
          decoration: const InputDecoration(labelText: 'दैनिक AI अनुरोध सीमा (इस डिवाइस पर)'),
          items: [for (final limit in PairviAiSettings.dailyLimitOptions)
            DropdownMenuItem(value: limit, child: Text('$limit'))],
          onChanged: _busy ? null : _setDailyRequestLimit),
        ExpansionTile(title: const Text('Universal AI खर्च सीमा'), children: [
          const Text('एक ही मुद्रा की दस लाखवीं इकाई में सीमा भरें। यह सीमा अभी निःशुल्क Universal AI बैच और API जाँच पर लागू है।'),
          TextField(key: const ValueKey('ai-daily-spending'), controller: _dailySpending,
            enabled: !_busy, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'दैनिक सीमा')),
          TextField(key: const ValueKey('ai-monthly-spending'), controller: _monthlySpending,
            enabled: !_busy, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'मासिक सीमा')),
          OutlinedButton(onPressed: _busy ? null : _saveSpendingLimits,
            child: const Text('खर्च सीमा सुरक्षित करें')),
        ]),
        CheckboxListTile(value: _free, onChanged: _busy ? null : (value) => setState(() => _free = value ?? false),
          title: const Text('मैंने इस मॉडल का निःशुल्क होना जाँचा है')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('सुरक्षित करें')),
        if (_status.isNotEmpty) Text(_status),
        OutlinedButton(onPressed: _busy ? null : _copyLegacy,
          child: const Text('पुरानी API सेटिंग आयात करें')),
        ExpansionTile(title: const Text('Advanced: Custom Provider'), children: [
          TextField(key: const ValueKey('universal-custom-id'), controller: _customId,
            enabled: !_busy && _editingCustomId == null,
            decoration: const InputDecoration(labelText: 'Provider ID')),
          TextField(key: const ValueKey('universal-custom-name'), controller: _customName, enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Provider नाम')),
          TextField(key: const ValueKey('universal-custom-url'), controller: _customUrl,
            enabled: !_busy && _editingCustomId == null,
            decoration: const InputDecoration(labelText: 'HTTPS Base URL')),
          DropdownButton<UniversalAiProtocol>(value: _protocol, isExpanded: true,
            items: [for (final protocol in UniversalAiProtocol.values)
              DropdownMenuItem(value: protocol, child: Text(protocol.name))],
            onChanged: _busy || _editingCustomId != null ? null
              : (value) => setState(() => _protocol = value ?? _protocol)),
          DropdownButton<UniversalAiAuth>(value: _auth, isExpanded: true,
            items: [for (final auth in UniversalAiAuth.values)
              DropdownMenuItem(value: auth, child: Text(auth.name))],
            onChanged: _busy || _editingCustomId != null ? null
              : (value) => setState(() => _auth = value ?? _auth)),
          if (_protocol == UniversalAiProtocol.customOpenAiChatCompletions)
            TextField(key: const ValueKey('universal-custom-request-path'),
              controller: _customRequestPath, enabled: !_busy, autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Chat request path (वैकल्पिक)', hintText: '/chat/completions')),
          if (_protocol == UniversalAiProtocol.customOpenAiChatCompletions) ...[
            TextField(key: const ValueKey('universal-custom-request-template'),
              controller: _customRequestTemplate, enabled: !_busy, minLines: 2, maxLines: 5,
              autocorrect: false, enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'REST request JSON mapping (वैकल्पिक)',
                helperText: r'Use ${model}, ${instruction}, ${prompt}, ${jsonSchema} as complete JSON values. Credentials stay in the Key field.')),
            TextField(key: const ValueKey('universal-custom-response-path'),
              controller: _customResponseTextPath, enabled: !_busy, autocorrect: false,
              decoration: const InputDecoration(labelText: 'Response text JSON Pointer (वैकल्पिक)',
                hintText: '/result/text')),
          ],
          if (_auth == UniversalAiAuth.customHeader) ...[
            TextField(controller: _customHeader, enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Credential header name')),
            DropdownButton<String>(value: _customPrefix, isExpanded: true,
              items: const [
                DropdownMenuItem(value: '', child: Text('Key only')),
                DropdownMenuItem(value: 'Bearer ', child: Text('Bearer')),
                DropdownMenuItem(value: 'Token ', child: Text('Token')),
              ], onChanged: _busy ? null : (value) => setState(() => _customPrefix = value ?? '')),
          ],
          TextField(key: const ValueKey('universal-custom-model-list-path'), controller: _customModels, enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Model list path (वैकल्पिक)')),
          TextField(key: const ValueKey('universal-custom-model-items-path'),
            controller: _customModelItemsPath, enabled: !_busy, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Model list items JSON Pointer (वैकल्पिक)', hintText: '/data')),
          TextField(key: const ValueKey('universal-custom-model-id-path'),
            controller: _customModelIdPath, enabled: !_busy, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Model ID JSON Pointer (वैकल्पिक)', hintText: '/id')),
          TextField(key: const ValueKey('universal-custom-model-name-path'),
            controller: _customModelNamePath, enabled: !_busy, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Model name JSON Pointer (वैकल्पिक)', hintText: '/name')),
          TextField(key: const ValueKey('universal-custom-model-capabilities-path'),
            controller: _customModelCapabilitiesPath, enabled: !_busy, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Capabilities JSON Pointer (वैकल्पिक)',
              helperText: 'Exact UniversalAiCapability names in a JSON array; model names are never used to guess.')),
          CheckboxListTile(value: _allowLoopbackHttp,
            title: const Text('इसी फोन के loopback पर HTTP की अनुमति'),
            onChanged: _busy ? null : (value) => setState(() => _allowLoopbackHttp = value ?? false)),
          OutlinedButton(onPressed: _busy ? null : _saveCustom,
            child: Text(_editingCustomId == null ? 'सेवा जोड़ें' : 'सेवा अपडेट करें')),
          OutlinedButton(onPressed: _busy ? null : _exportCustomProviders,
            child: const Text('Provider config export करें')),
          TextField(key: const ValueKey('universal-provider-import-json'),
            controller: _providerImportJson, enabled: !_busy, minLines: 2, maxLines: 6,
            autocorrect: false, enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Credential-free provider JSON आयात')),
          OutlinedButton(onPressed: _busy ? null : _importCustomProviders,
            child: const Text('Provider config import करें')),
          for (final provider in _customProviders)
            ListTile(key: ValueKey('universal-custom-provider-${provider.id}'),
              title: Text(provider.name), subtitle: Text(provider.baseUrl),
              trailing: IconButton(tooltip: 'सेवा संपादित करें', icon: const Icon(Icons.edit_outlined),
                onPressed: _busy ? null : () => _editCustom(provider))),
        ]),
        const SizedBox(height: 12),
        if (_entries.isNotEmpty)
          SizedBox(height: 240, child: ListView.builder(itemCount: _entries.length,
            itemBuilder: (_, index) {
              final entry = _entries[index];
              final healthStatus = _healthStatuses[UniversalAiTarget(providerId: entry.providerId,
                modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key];
              final stats = _usage.where((item) => item.providerId == entry.providerId &&
                item.modelId == entry.modelId && item.credentialSlotId == entry.credentialSlotId).firstOrNull;
              return ListTile(title: Text(entry.modelId),
                subtitle: Text('${_registry[entry.providerId]?.name ?? entry.providerId} · ${entry.enabled ? "चालू" : "बंद"}'
                  '${stats == null ? "" : "\nअनुरोध ${stats.requests} · सफल ${stats.successes} · असफल ${stats.failures} · प्रमाण-जाँच पास ${stats.validatedResponsePercent}% · औसत ${stats.averageLatencyMs.round()} ms"}'
                  '${stats == null || stats.reviewedFields == 0 ? "" : " · समीक्षा में रखा ${stats.reviewAcceptancePercent}% (${stats.acceptedFields}/${stats.reviewedFields})"}'
                  '${stats == null || stats.tokenizedRequests == 0 ? "" : " · Tokens ${stats.inputTokens + stats.outputTokens}"}'
                  '${stats == null || (stats.requestsRemaining == null && stats.tokensRemaining == null) ? "" : "\nProvider रिपोर्ट: ${stats.requestsRemaining == null ? "" : "${stats.requestsRemaining} अनुरोध शेष"}${stats.tokensRemaining == null ? "" : "${stats.requestsRemaining == null ? "" : " · "}${stats.tokensRemaining} tokens शेष"}"}'
                  '${healthStatus == null ? "" : "\n$healthStatus"}'),
                trailing: PopupMenuButton<String>(key: ValueKey('universal-model-menu-$index'), enabled: !_busy,
                  onSelected: (action) => _changeModel(entry, action), itemBuilder: (_) => [
                    PopupMenuItem(value: 'toggle', child: Text(entry.enabled ? 'बंद करें' : 'चालू करें')),
                    const PopupMenuItem(value: 'up', child: Text('प्राथमिकता बढ़ाएँ')),
                    const PopupMenuItem(value: 'down', child: Text('प्राथमिकता घटाएँ')),
                    const PopupMenuItem(value: 'remove', child: Text('मॉडल हटाएँ')),
                    const PopupMenuItem(value: 'remove_key', child: Text('इस API Key और जुड़े मॉडल हटाएँ')),
                  ]));
            })),
      ]),
    );
  }
}

String _capabilityLabel(Set<UniversalAiCapability>? capabilities) {
  if (capabilities == null) return 'क्षमता की पुष्टि उपलब्ध नहीं';
  const labels = {
    UniversalAiCapability.text: 'Text',
    UniversalAiCapability.vision: 'Vision',
    UniversalAiCapability.structuredOutput: 'Structured output',
    UniversalAiCapability.reasoning: 'Reasoning',
    UniversalAiCapability.embeddings: 'Embeddings',
    UniversalAiCapability.semanticSearch: 'Semantic search',
    UniversalAiCapability.reranking: 'Reranking',
    UniversalAiCapability.speechToText: 'Speech-to-text',
    UniversalAiCapability.textToSpeech: 'Text-to-speech',
    UniversalAiCapability.translation: 'Translation',
    UniversalAiCapability.pdf: 'PDF',
  };
  return capabilities.isEmpty ? 'प्रदाता ने क्षमता नहीं बताई'
      : capabilities.map((item) => labels[item]!).join(' · ');
}
