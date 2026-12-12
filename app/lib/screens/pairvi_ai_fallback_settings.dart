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
        const Text('Gemini → Groq → OpenRouter Free. Key न होने पर सेवा छोड़ दी जाएगी। हर वैकल्पिक सेवा को भेजने से पहले अलग अनुमति ली जाएगी।'),
        const SizedBox(height: 8),
        const Text('Groq: टेक्स्ट के लिए GPT-OSS, फोटो/PDF के लिए Qwen (कुल 3 पृष्ठ तक)। OpenRouter: टेक्स्ट और समर्थित फोटो। वास्तविक गोपनीय न्यायालय रिकॉर्ड मुफ्त AI सेवाओं पर न भेजें।'),
        for (final provider in PairviFallbackProvider.values)
          _ProviderCard(provider: provider, store: store, transport: transport),
        const Text('OpenRouter में केवल मुफ्त मॉडल और ZDR / डेटा संग्रह निषेध की शर्त माँगी जाती है। उपयुक्त मॉडल न मिलने पर अनुरोध असफल हो सकता है। Groq खाते की billing और डेटा नीति जाँचें। ऐप मुफ्त quota की गारंटी नहीं देता।'),
        const SizedBox(height: 8),
        const Text('सभी AI अनुरोध, fallback प्रयास और परीक्षण AI सेटिंग्स में चुनी साझा दैनिक सीमा में गिने जाते हैं। Key कभी GitHub में न डालें।'),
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
      if (mounted) _configured = key != null;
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
    await PairviFallbackSettings.save(widget.provider, _editor.text, store: widget.store);
    if (!mounted) return;
    _editor.clear();
    _configured = true;
    _status = 'Key सुरक्षित हुई। कनेक्शन जाँच अभी बाकी है।';
  });

  Future<void> _remove() => _run(() async {
    _verified = false;
    await PairviFallbackSettings.remove(widget.provider, store: widget.store);
    if (!mounted) return;
    _editor.clear();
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
        instruction: 'मुकदमा संख्या 123/2026', caseOnly: true,
        store: widget.store, transport: widget.transport, cancellation: token,
      );
      if (result.action != PairviAiAction.caseDraft ||
          !result.cases.any((c) => c.fields.any((f) =>
              f.value == '123/2026'))) {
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
          Text(widget.provider.model),
          if (widget.provider == PairviFallbackProvider.groq)
            const Text('Vision: ${PairviFallbackProvider.groqVisionModel}'),
          Text(_configured ? 'Key सुरक्षित है' : 'Key नहीं जोड़ी गई'),
          const SizedBox(height: 8),
          TextField(
            key: ValueKey('fallback-key-${widget.provider.name}'),
            controller: _editor,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'नई API Key पेस्ट करें'),
            onChanged: (_) => setState(() { _verified = false; }),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: ValueKey('fallback-save-${widget.provider.name}'),
                onPressed: _busy || _editor.text.trim().isEmpty ? null : _save,
                child: const Text('सुरक्षित करें')),
              OutlinedButton(
                key: ValueKey('fallback-test-${widget.provider.name}'),
                onPressed: _busy || !_configured || _editor.text.isNotEmpty ? null : _verify,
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
