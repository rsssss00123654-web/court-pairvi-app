import 'package:flutter/material.dart';

import '../services/pairvi_ai.dart';
import '../services/pairvi_ai_fallback.dart';

class PairviFallbackSettingsScreen extends StatelessWidget {
  const PairviFallbackSettingsScreen({super.key, this.store, this.transport});
  final PairviAiSettingsStore? store;
  final PairviAiTransport? transport;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fallback AI सेटिंग्स')),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        const Text('Gemini, Groq, OpenRouter और Cloudflare की उपलब्ध Keys जोड़ें।'),
        const SizedBox(height: 8),
        const Text('Groq और Cloudflare: फोटो/PDF (कुल 3 पृष्ठ तक)। OpenRouter: टेक्स्ट और समर्थित फोटो।'),
        for (final provider in PairviFallbackProvider.values)
          if (provider.isCustom)
            _CustomProviderCard(provider: provider, store: store, transport: transport)
          else
            _ProviderCard(provider: provider, store: store, transport: transport),
        const Text('हर AI का सेवा कोटा अलग है। ऐप की दैनिक सीमा AI सेटिंग्स में बदल सकते हैं।'),
      ],
    ),
  );
}

class _ProviderCard extends StatefulWidget {
  const _ProviderCard({required this.provider, this.store, this.transport});
  final PairviFallbackProvider provider;
  final PairviAiSettingsStore? store;
  final PairviAiTransport? transport;

  @override
  State<_ProviderCard> createState() => _ProviderCardState();
}

class _ProviderCardState extends State<_ProviderCard> {
  final _editor = TextEditingController();
  final _account = TextEditingController();
  final _modelEditor = TextEditingController();
  String _savedModel = PairviFallbackSettings.automaticOpenRouterModel;
  bool _customModel = false;
  bool get _isOpenRouter => widget.provider == PairviFallbackProvider.openRouter;
  String get _selectedModel => _customModel
      ? _modelEditor.text.trim() : PairviFallbackSettings.automaticOpenRouterModel;
  bool get _isCloudflare => widget.provider == PairviFallbackProvider.cloudflare;
  bool _busy = true;
  bool _configured = false;
  bool _verified = false;
  String _status = '';
  PairviAiCancellation? _testCancellation;

  @override
  void initState() {
    super.initState();
    _run(() async {
      final key = await PairviFallbackSettings.read(widget.provider, store: widget.store);
      if (!mounted) return;
      _configured = key != null;
      if (_isOpenRouter) {
        final saved = await PairviFallbackSettings.readOpenRouterModel(store: widget.store);
        if (!mounted) return;
        _savedModel = saved;
        _customModel = saved != PairviFallbackSettings.automaticOpenRouterModel;
        _modelEditor.text = _customModel ? saved : '';
      }
      if (_isCloudflare) {
        final saved = await PairviFallbackSettings.readCloudflare(store: widget.store);
        if (mounted && saved != null) _account.text = saved.accountId;
      }
    });
  }

  Future<void> _run(Future<void> Function() task) async {
    if (!mounted) return;
    setState(() { _busy = true; _status = ''; });
    try {
      await task();
    } on PairviAiException catch (e) {
      if (mounted) _status = e.message;
    } catch (_) {
      if (mounted) _status = 'सेटिंग या अनुरोध पूरा नहीं हुआ।';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    _verified = false;
    await PairviFallbackSettings.save(widget.provider, _editor.text, store: widget.store,
      accountId: _isCloudflare ? _account.text : null);
    if (!mounted) return;
    _editor.clear();
    _configured = true;
    _status = 'Key सुरक्षित हुई। कनेक्शन जाँच अभी बाकी है।';
  });

  Future<void> _saveModel() => _run(() async {
    _verified = false;
    final model = _selectedModel;
    await PairviFallbackSettings.saveOpenRouterModel(model, store: widget.store);
    if (!mounted) return;
    _savedModel = model;
    _status = 'मॉडल सुरक्षित हुआ।';
  });

  Future<void> _remove() => _run(() async {
    _verified = false;
    await PairviFallbackSettings.remove(widget.provider, store: widget.store);
    if (!mounted) return;
    _editor.clear();
    _account.clear();
    _configured = false;
    _status = 'Key हटाई गई।';
  });

  Future<void> _verify() => _run(() async {
    _verified = false;
    final key = await PairviFallbackSettings.read(widget.provider, store: widget.store);
    if (!mounted || key == null) return;
    final token = PairviAiCancellation();
    _testCancellation = token;
    try {
      // Synthetic data only. No actual cases, conversation history or files.
      final result = await PairviFallbackClient.propose(
        provider: widget.provider, apiKey: key,
        instruction: 'Extract a case draft with case_no from the following synthetic text: मुकदमा संख्या 123/2026. Return action caseDraft, query empty, one record with the exact case number and its evidence on page 0, and no people. Return only JSON.', caseOnly: true,
        store: widget.store, transport: widget.transport, cancellation: token,
      );
      if (result.action != PairviAiAction.caseDraft ||
          !result.cases.any((c) => c.value('case_no') == '123/2026')) {
        throw const PairviAiException('मॉडल ने परीक्षण का अपेक्षित उत्तर नहीं दिया।');
      }
      if (mounted) {
        _verified = true;
        _status = 'काल्पनिक टेस्ट सफल रहा।';
      }
    } finally {
      _testCancellation = null;
    }
  });

  @override
  void dispose() {
    _testCancellation?.cancel();
    _editor.dispose();
    _account.dispose();
    _modelEditor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 8),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.provider.label, style: Theme.of(context).textTheme.titleMedium),
          Text(_isOpenRouter ? _savedModel : widget.provider.model),
          if (_isOpenRouter) ...[
            RadioListTile<bool>(
              title: const Text('Automatic Free'),
              value: false, groupValue: _customModel,
              onChanged: _busy ? null : (v) => setState(() {
                _customModel = false; _verified = false;
              }),
            ),
            RadioListTile<bool>(
              title: const Text('अपना मुफ्त मॉडल (Model ID)'),
              value: true, groupValue: _customModel,
              onChanged: _busy ? null : (v) => setState(() {
                _customModel = true; _verified = false;
              }),
            ),
            if (_customModel) TextField(
              key: const ValueKey('openrouter-model-id'),
              controller: _modelEditor,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'OpenRouter Model ID (:free)',
                helperText: 'फोटो के लिए Vision समर्थित मॉडल चुनें।',
              ),
              onChanged: (_) => setState(() { _verified = false; }),
            ),
            OutlinedButton(
              key: const ValueKey('openrouter-save-model'),
              onPressed: _busy || _selectedModel == _savedModel ||
                  !PairviFallbackSettings.validOpenRouterModel(_selectedModel)
                  ? null : _saveModel,
              child: const Text('मॉडल सुरक्षित करें'),
            ),
          ],
          if (widget.provider == PairviFallbackProvider.groq)
            const Text('Vision: ${PairviFallbackProvider.groqVisionModel}'),
          Text(_configured ? 'Key सुरक्षित है' : 'Key नहीं जोड़ी गई'),
          const SizedBox(height: 8),
          if (_isCloudflare) TextField(
            key: const ValueKey('cloudflare-account-id'),
            controller: _account,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Cloudflare Account ID'),
            onChanged: (_) => setState(() { _verified = false; }),
          ),
          TextField(
            key: ValueKey('fallback-key-${widget.provider.name}'),
            controller: _editor,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: _isCloudflare ? 'Workers AI API Token पेस्ट करें' : 'नई API Key पेस्ट करें'),
            onChanged: (_) => setState(() { _verified = false; }),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: ValueKey('fallback-save-${widget.provider.name}'),
                onPressed: _busy || _editor.text.trim().isEmpty || (_isCloudflare && !PairviFallbackSettings.validAccountId(_account.text.trim())) ? null : _save,
                child: const Text('सुरक्षित करें')),
              OutlinedButton(
                key: ValueKey('fallback-test-${widget.provider.name}'),
                onPressed: _busy || !_configured || _editor.text.isNotEmpty || (_isOpenRouter && _selectedModel != _savedModel) ? null : _verify,
                child: const Text('टेस्ट करें')),
              TextButton(
                key: ValueKey('fallback-remove-${widget.provider.name}'),
                onPressed: _busy || !_configured ? null : _remove,
                child: const Text('Key हटाएँ')),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_verified) const Row(children: [
            Icon(Icons.check_circle_outline),
            SizedBox(width: 8),
            Text('कनेक्शन सत्यापित'),
          ]),
          if (_status.isNotEmpty) Semantics(liveRegion: true, child: Text(_status)),
        ],
      ),
    ),
  );
}

class _CustomProviderCard extends StatefulWidget {
  const _CustomProviderCard({required this.provider, this.store, this.transport});
  final PairviFallbackProvider provider;
  final PairviAiSettingsStore? store;
  final PairviAiTransport? transport;
  @override
  State<_CustomProviderCard> createState() => _CustomProviderCardState();
}

class _CustomProviderCardState extends State<_CustomProviderCard> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  PairviCustomAiConfig? _saved;
  PairviAiCancellation? _cancel;
  bool _vision = false, _json = false, _busy = true, _verified = false;
  String _message = '';

  @override
  void initState() {
    super.initState();
    _run(() async {
      final config = await PairviFallbackSettings.readCustom(widget.provider, store: widget.store);
      if (!mounted || config == null) return;
      _saved = config;
      _name.text = config.name;
      _url.text = config.baseUrl;
      _model.text = config.model;
      _vision = config.vision;
      _json = config.jsonMode;
    });
  }

  Future<void> _run(Future<void> Function() task) async {
    if (!mounted) return;
    setState(() { _busy = true; _message = ''; _verified = false; });
    try {
      await task();
    } on PairviAiException catch (e) {
      if (mounted) _message = e.message;
    } catch (_) {
      if (mounted) _message = 'Custom AI अनुरोध पूरा नहीं हुआ।';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  PairviCustomAiConfig get _draft => PairviCustomAiConfig(
    name: _name.text.trim(), baseUrl: _url.text.trim(),
    model: _model.text.trim(), apiKey: _key.text.trim().isNotEmpty
        ? _key.text.trim()
        : (_url.text.trim() == _saved?.baseUrl ? _saved?.apiKey ?? '' : ''),
    vision: _vision, jsonMode: _json);
  bool get _unchanged => _saved != null && _draft.sameAs(_saved!);

  Future<void> _save() => _run(() async {
    final config = _draft;
    await PairviFallbackSettings.saveCustom(widget.provider, config, store: widget.store);
    if (!mounted) return;
    _saved = config;
    _key.clear();
    _message = 'सेटिंग सुरक्षित हुई।';
  });

  Future<void> _remove() => _run(() async {
    await PairviFallbackSettings.remove(widget.provider, store: widget.store);
    if (!mounted) return;
    _saved = null;
    _key.clear();
    _message = 'Custom AI हटाया गया।';
  });

  Future<void> _test() => _run(() async {
    final config = _saved;
    if (config == null) return;
    final cancel = PairviAiCancellation();
    _cancel = cancel;
    try {
      final result = await PairviFallbackClient.propose(
        provider: widget.provider, apiKey: config.apiKey, expectedCustom: config,
        instruction: 'Extract a case draft with case_no from the following synthetic text: मुकदमा संख्या 123/2026. Return action caseDraft, query empty, one record with the exact case number and its evidence on page 0, and no people. Return only JSON.', caseOnly: true,
        store: widget.store, transport: widget.transport, cancellation: cancel);
      if (result.action != PairviAiAction.caseDraft ||
          !result.cases.any((c) => c.value('case_no') == '123/2026')) {
        throw const PairviAiException('मॉडल ने अपेक्षित केस नंबर नहीं लौटाया।');
      }
      if (mounted) {
        _verified = true;
        _message = 'काल्पनिक टेक्स्ट और फॉर्म JSON का परीक्षण सफल। Vision अलग से जाँचें।';
      }
    } finally {
      _cancel = null;
    }
  });

  void _preset() => setState(() {
    _name.text = 'BluesMinds';
    _url.text = 'https://api.bluesminds.com/v1';
    _model.text = 'nvidia/nemotron-3-ultra-550b-a55b';
    _key.clear();
    _vision = false; _json = false; _verified = false;
  });

  Widget _field(TextEditingController c, String label, {bool secret = false}) => TextField(
    key: ValueKey('custom-${widget.provider.name}-$label'),
    controller: c, enabled: !_busy, obscureText: secret,
    autocorrect: false, enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
    onChanged: (_) => setState(() => _verified = false));

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 8),
    child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.provider.label, style: Theme.of(context).textTheme.titleMedium),
        OutlinedButton(onPressed: _busy ? null : _preset, child: const Text('BluesMinds preset')),
        _field(_name, 'Provider Name'),
        _field(_url, 'HTTPS Base URL'),
        _field(_model, 'Model ID'),
        _field(_key, 'API Key', secret: true),
        Text(_saved == null ? 'Key नहीं जोड़ी गई' : 'Key सुरक्षित है। URL बदलने पर नई Key दें।'),
        SwitchListTile(value: _vision, title: const Text('Vision + Text'),
          subtitle: const Text('बंद: केवल टेक्स्ट; चालू: समर्थित फोटो/PDF (3 पृष्ठ तक)'),
          onChanged: _busy ? null : (v) => setState(() { _vision = v; _verified = false; })),
        SwitchListTile(value: _json, title: const Text('Native JSON Mode'),
          onChanged: _busy ? null : (v) => setState(() { _json = v; _verified = false; })),
        const Text('Custom API का शुल्क, उपलब्धता और डेटा नीति provider पर निर्भर है।'),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: _busy || !_draft.valid || _unchanged ? null : _save,
            child: const Text('सुरक्षित करें')),
          OutlinedButton(onPressed: _busy || !_unchanged ? null : _test,
            child: const Text('टेस्ट करें')),
          TextButton(onPressed: _busy || _saved == null ? null : _remove,
            child: const Text('हटाएँ')),
        ]),
        if (_busy) const LinearProgressIndicator(),
        if (_verified) const Icon(Icons.check_circle_outline),
        if (_message.isNotEmpty) Semantics(liveRegion: true, child: Text(_message)),
      ],
    )),
  );

  @override
  void dispose() {
    _cancel?.cancel();
    _name.dispose(); _url.dispose(); _model.dispose(); _key.dispose();
    super.dispose();
  }
}
