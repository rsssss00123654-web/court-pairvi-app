import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/universal_ai_catalog.dart';
import '../services/universal_ai_gateway.dart';

/// Offline configuration: saving never contacts a provider or tests a key.
class UniversalAiSettingsScreen extends StatefulWidget {
  const UniversalAiSettingsScreen({super.key, this.store});
  final UniversalAiVaultStore? store;
  @override
  State<UniversalAiSettingsScreen> createState() => _UniversalAiSettingsScreenState();
}

class _UniversalAiSettingsScreenState extends State<UniversalAiSettingsScreen> {
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _registry = UniversalAiProviderRegistry();
  String? _providerId;
  bool _free = false, _busy = false;
  String _status = '';
  List<UniversalAiCatalogEntry> _entries = const [];

  UniversalAiCatalog get _catalog => UniversalAiCatalog(store: widget.store);
  UniversalAiCredentialVault get _vault => widget.store == null
      ? const UniversalAiCredentialVault() : UniversalAiCredentialVault(store: widget.store!);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final entries = await _catalog.read();
      if (mounted) setState(() => _entries = entries);
    } catch (_) {
      if (mounted) setState(() => _status = 'सुरक्षित मॉडल सूची पढ़ी नहीं जा सकी।');
    }
  }

  void _detect(String value) {
    final candidate = _registry.detectUniqueKeyProvider(value.trim());
    setState(() => _providerId = candidate != null && !candidate.baseUrl.contains('{account_id}')
      ? candidate.id : null);
  }

  Future<void> _save() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final provider = _registry[_providerId ?? ''];
    if (provider == null || provider.baseUrl.contains('{account_id}')) {
      setState(() => _status = 'सेवा चुनें।');
      return;
    }
    final apiKey = _key.text.trim();
    final modelId = _model.text.trim();
    setState(() { _busy = true; _status = ''; });
    try {
      final entries = await _catalog.read();
      String? existingSlot;
      for (final slot in entries.where((entry) => entry.providerId == provider.id)
          .map((entry) => entry.credentialSlotId).toSet()) {
        if (await _vault.read(slotId: slot, provider: provider) == apiKey) {
          existingSlot = slot;
          break;
        }
      }
      final slot = existingSlot ?? 'slot_${DateTime.now().microsecondsSinceEpoch}';
      if (entries.any((entry) => entry.providerId == provider.id &&
          entry.modelId == modelId && entry.credentialSlotId == slot)) {
        throw const FormatException('duplicate');
      }
      final next = [...entries, UniversalAiCatalogEntry(providerId: provider.id,
        modelId: modelId, credentialSlotId: slot, freeConfirmed: _free)];
      // Validate all metadata before creating a credential slot.
      UniversalAiCatalog.exportEntries(next);
      if (existingSlot == null) {
        await _vault.save(slotId: slot, provider: provider, apiKey: apiKey);
      }
      await _catalog.save(next);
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

  @override
  void dispose() { _key.dispose(); _model.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final providers = _registry.all.where((item) => !item.baseUrl.contains('{account_id}')).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Universal AI मॉडल')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _key, obscureText: true, autocorrect: false,
          enableSuggestions: false, enableIMEPersonalizedLearning: false,
          maxLengthEnforcement: MaxLengthEnforcement.none,
          onChanged: _detect, decoration: const InputDecoration(labelText: 'API Key')),
        DropdownButtonFormField<String>(value: _providerId,
          decoration: const InputDecoration(labelText: 'सेवा / Provider'),
          items: [for (final item in providers)
            DropdownMenuItem(value: item.id, child: Text(item.name))],
          onChanged: _busy ? null : (value) => setState(() => _providerId = value)),
        TextField(controller: _model, autocorrect: false, enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Model ID')),
        CheckboxListTile(value: _free, onChanged: _busy ? null : (value) => setState(() => _free = value ?? false),
          title: const Text('मैंने इस मॉडल का निःशुल्क होना जाँचा है')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('सुरक्षित करें')),
        if (_status.isNotEmpty) Text(_status),
        const SizedBox(height: 12),
        if (_entries.isNotEmpty)
          SizedBox(height: 240, child: ListView.builder(itemCount: _entries.length,
            itemBuilder: (_, index) {
              final entry = _entries[index];
              return ListTile(title: Text(entry.modelId),
                subtitle: Text(_registry[entry.providerId]?.name ?? entry.providerId));
            })),
      ]),
    );
  }
}
