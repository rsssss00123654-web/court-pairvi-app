import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/pairvi_ai.dart';
import '../services/universal_ai_gateway.dart';
import 'chatgpt_plan_settings_screen.dart';
import 'pairvi_ai_fallback_settings.dart';
import 'pairvi_ai_policy_editor.dart';
import 'cloud_ocr_settings_screen.dart';
import 'universal_ai_settings_screen.dart';
import '../services/pairvi_ai_fusion.dart';
import '../ui/app_choices.dart';

/// Saving a credential is offline. Only an explicit successful generation
/// request can show the verified state; it is never restored from storage.
class PairviAiSettingsScreen extends StatefulWidget {
  const PairviAiSettingsScreen({super.key, this.store, this.transport, this.chatGptActions,
    this.universalStore, this.universalTransport});

  final PairviAiSettingsStore? store;
  final PairviAiTransport? transport;
  final ChatGptPlanSettingsActions? chatGptActions;
  final UniversalAiVaultStore? universalStore;
  final UniversalAiTransport? universalTransport;

  @override
  State<PairviAiSettingsScreen> createState() => _PairviAiSettingsScreenState();
}

class _PairviAiSettingsScreenState extends State<PairviAiSettingsScreen> {
  final _key = TextEditingController();
  String? _savedKey, _savedModel, _selectedModel;
  List<PairviAiModel> _models = const [];
  bool _busy = true, _obscure = true, _verified = false, _error = false;
  String _status = '';
  int? _dailyLimit;
  bool _openingChatGpt = false;

  bool get _dirty =>
      PairviAiSettings.normalizeKey(_key.text) != (_savedKey ?? '');
  bool get _canConnect => !_busy && _savedKey != null && !_dirty;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _readSaved({bool updateEditor = false}) async {
    final key = await PairviAiSettings.readKey(store: widget.store);
    final model = key == null
        ? null
        : await PairviAiSettings.readModel(store: widget.store);
    if (!mounted) return;
    if (key != _savedKey) {
      _models = const [];
      _selectedModel = null;
    }
    _savedKey = key;
    _savedModel = model;
    if (updateEditor) {
      _key.text = key ?? '';
      _obscure = true;
    }
  }

  Future<void> _load() async {
    try {
      await _readSaved(updateEditor: true);
      final limit = await PairviAiSettings.readDailyLimit(store: widget.store);
      if (mounted) _dailyLimit = limit;
    } on PairviAiException catch (e) {
      _status = e.message;
      _error = true;
    } catch (_) {
      _status = 'सुरक्षित स्टोरेज पढ़ा नहीं जा सका। फिर से खोलकर देखें।';
      _error = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _verified = false;
      _error = false;
      _status = '';
    });
    try {
      await operation();
    } on PairviAiException catch (e) {
      if (mounted) {
        _error = true;
        _status = e.message;
      }
    } catch (_) {
      if (mounted) {
        _error = true;
        _status = 'सेटिंग पूरी नहीं हो सकी। फिर प्रयास करें।';
      }
    } finally {
      if (mounted && _error) {
        // A failed secure-store write can leave only part of an operation
        // complete. Show what can actually be read, never optimistic success.
        try {
          await _readSaved();
        } catch (_) {
          if (mounted) {
            _savedKey = null;
            _savedModel = null;
            _models = const [];
            _selectedModel = null;
          }
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() => _run(() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final value = PairviAiSettings.normalizeKey(data?.text ?? '');
    if (!PairviAiSettings.validKey(value)) {
      throw const PairviAiException(
        'क्लिपबोर्ड में सही प्रारूप की Key नहीं मिली। पूरी Key कॉपी करें; उसके बीच खाली जगह न हो।',
        code: PairviAiErrorCode.invalidKeyFormat,
      );
    }
    _key.text = value;
    _obscure = true;
    _status = 'Key पेस्ट हो गई। अब इसे सुरक्षित करें।';
  });

  Future<void> _save() => _run(() async {
    final expected = PairviAiSettings.normalizeKey(_key.text);
    await PairviAiSettings.saveKey(expected, store: widget.store);
    await _readSaved();
    if (!mounted) return;
    if (_savedKey != expected) {
      throw const PairviAiException(
        'Key सुरक्षित नहीं हो सकी। फिर प्रयास करें।',
        code: PairviAiErrorCode.storage,
      );
    }
    _key.text = expected;
    _obscure = true;
    _status = 'Key फोन में सुरक्षित है। Google से जाँच अभी बाकी है।';
  });

  Future<void> _listModels() => _run(() async {
    final models = await PairviAiClient.listModels(
      _savedKey!,
      transport: widget.transport,
    );
    if (!mounted) return;
    _models = models;
    if (models.isEmpty) {
      _selectedModel = null;
      throw const PairviAiException(
        'इस Key के लिए ऐप में इस्तेमाल करने योग्य Gemini मॉडल नहीं मिला। Google project की पहुँच जाँचें।',
        code: PairviAiErrorCode.modelUnavailable,
      );
    }
    _selectedModel = models.any((model) => model.id == _savedModel)
        ? _savedModel
        : PairviAiClient.preferredModel(models);
    _status = 'मॉडल सूची मिल गई। मॉडल चुनकर जाँच पूरी करें।';
  });

  Future<void> _verify() => _run(() async {
    final model = _selectedModel!;
    final expectedKey = _savedKey!;
    await PairviAiClient.testConnection(
      expectedKey,
      model: model,
      store: widget.store,
      transport: widget.transport,
    );
    if (!mounted) return;
    await PairviAiSettings.saveModel(
      model,
      expectedKey: expectedKey,
      availableModels: _models,
      store: widget.store,
    );
    await _readSaved();
    if (!mounted) return;
    if (_savedModel != model || _savedKey != expectedKey) {
      throw const PairviAiException(
        'Google से जाँच सफल हुई, लेकिन मॉडल सुरक्षित नहीं हुआ। फिर प्रयास करें।',
        code: PairviAiErrorCode.storage,
      );
    }
    _verified = true;
    _status = 'Google ने परीक्षण का सही जवाब दिया। चुना गया मॉडल सुरक्षित है।';
  });

  Future<void> _remove() => _run(() async {
    await PairviAiSettings.removeKey(store: widget.store);
    await _readSaved(updateEditor: true);
    if (!mounted) return;
    if (_savedKey != null) {
      throw const PairviAiException(
        'Key हटाई नहीं जा सकी। फिर प्रयास करें।',
        code: PairviAiErrorCode.storage,
      );
    }
    _status = 'API Key और मॉडल की सेटिंग हटा दी गई।';
  });

  void _edited(String _) => setState(() {
    _verified = false;
    _error = false;
    _status = '';
  });

  Future<void> _openChatGpt() async {
    if (_busy || _openingChatGpt) return;
    setState(() => _openingChatGpt = true);
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => ChatGptPlanSettingsScreen(actions: widget.chatGptActions),
      ));
    } finally {
      if (mounted) setState(() => _openingChatGpt = false);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Widget _section({required String title, required List<Widget> children}) =>
      Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Pairvi AI सेटिंग्स')),
      // Keep operation results visible even when additional settings cards
      // place the end of the lazy ListView outside the viewport.
      bottomNavigationBar: _busy || _verified || _status.isNotEmpty
        ? SafeArea(top: false, child: Material(
            color: theme.colorScheme.surface,
            elevation: 3,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .32,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_busy) const LinearProgressIndicator(),
          if (_verified)
            Semantics(
              liveRegion: true,
              child: Card(
                key: const ValueKey('ai.key.verified'),
                color: theme.brightness == Brightness.dark
                    ? const Color(0xff173d2b)
                    : const Color(0xffe8f5e9),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle,
                        color: theme.brightness == Brightness.dark
                            ? const Color(0xff81c784)
                            : const Color(0xff256d32),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('API Key सत्यापित है')),
                    ],
                  ),
                ),
              ),
            ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _status,
                  key: const ValueKey('ai.settings.status'),
                  style: TextStyle(
                    color: _error ? theme.colorScheme.error : null,
                  ),
                ),
              ),
            ),
                ]),
              ),
            ),
          ))
        : null,
      body: ListView(
        key: const ValueKey('ai.settings.scroll'),
        padding: const EdgeInsets.all(12),
        children: [
          _section(
            title: '1. Gemini API Key',
            children: [
              Text(
                _savedKey == null
                    ? 'अपनी API Key पेस्ट करके फोन में सुरक्षित करें।'
                    : _dirty
                    ? 'Key में बदलाव है। आगे बढ़ने से पहले सुरक्षित करें।'
                    : 'Key फोन में सुरक्षित है।',
                key: const ValueKey('ai.key.saved-state'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('ai.key.input'),
                controller: _key,
                enabled: !_busy,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                textDirection: TextDirection.ltr,
                maxLength: PairviAiSettings.maxKeyLength,
                // Do not silently cut a pasted credential to a plausible but
                // incorrect value. The offline validator rejects oversize input.
                maxLengthEnforcement: MaxLengthEnforcement.none,
                onChanged: _edited,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  counterText: '',
                  suffixIcon: IconButton(
                    key: const ValueKey('ai.key.visibility'),
                    tooltip: _obscure ? 'Key दिखाएँ' : 'Key छिपाएँ',
                    onPressed: _busy
                        ? null
                        : () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('ai.key.paste'),
                    onPressed: _busy ? null : _paste,
                    icon: const Icon(Icons.content_paste, size: 18),
                    label: const Text('पेस्ट करें'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('ai.key.save'),
                    onPressed: _busy || _key.text.isEmpty ? null : _save,
                    icon: const Icon(Icons.lock_outline, size: 18),
                    label: const Text('Key सुरक्षित करें'),
                  ),
                  if (_savedKey != null)
                    TextButton(
                      key: const ValueKey('ai.key.remove'),
                      onPressed: _busy ? null : _remove,
                      child: const Text('Key हटाएँ'),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'सेव करने के लिए इंटरनेट जरूरी नहीं है। Key की जाँच नीचे Google से होगी।',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          _section(
            title: '2. मॉडल और जाँच',
            children: [
              if (_savedModel != null) ...[
                Text('सुरक्षित मॉडल: $_savedModel'),
                const SizedBox(height: 8),
              ],
              OutlinedButton.icon(
                key: const ValueKey('ai.models.load'),
                onPressed: _canConnect ? _listModels : null,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('उपलब्ध मॉडल देखें'),
              ),
              if (_models.isNotEmpty) ...[
                const SizedBox(height: 8),
                AppChoiceField<String>(
                  id: 'ai.model',
                  label: 'Gemini मॉडल',
                  value: _selectedModel,
                  inlineLimit: 0,
                  helperText: 'आपकी Key से मिली सूची में से चुनें।',
                  options: [
                    for (final model in _models)
                      AppChoiceOption(
                        value: model.id,
                        label: model.displayName,
                        description: model.id,
                      ),
                  ],
                  onChanged: _canConnect
                      ? (value) => setState(() {
                          _selectedModel = value;
                          _verified = false;
                          _error = false;
                          _status = '';
                        })
                      : null,
                ),
              ],
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const ValueKey('ai.model.verify'),
                onPressed:
                    _canConnect && _selectedModel != null && _models.isNotEmpty
                    ? _verify
                    : null,
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: const Text('जाँचें और मॉडल सुरक्षित करें'),
              ),
              const SizedBox(height: 4),
              Text(
                'जाँच में एक छोटा काल्पनिक निर्देश जाता है। आपका कोई केस या दस्तावेज नहीं भेजा जाता।',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          _section(
            title: '3. वैकल्पिक AI (Fallback)',
            children: [
              const Text('Gemini के बाद Groq और OpenRouter Free का विकल्प। हर सेवा को भेजने से पहले अलग अनुमति ली जाएगी।'),
              OutlinedButton.icon(
                key: const ValueKey('ai-fallback-settings'),
                onPressed: _busy ? null : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => PairviFallbackSettingsScreen(
                    store: widget.store, transport: widget.transport,
                  )),
                ),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Fallback API Keys जोड़ें'),
              ),
            ],
          ),
          _section(
            title: 'Universal AI मॉडल',
            children: [
              OutlinedButton.icon(
                key: const ValueKey('universal-ai-settings'),
                onPressed: _busy ? null : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => UniversalAiSettingsScreen(
                    store: widget.universalStore, transport: widget.universalTransport,
                    legacyStore: widget.store)),
                ),
                icon: const Icon(Icons.hub_outlined),
                label: const Text('API Key और मॉडल जोड़ें'),
              ),
            ],
          ),
          _section(
            title: 'AI कार्यप्रणाली (पूरे ऐप के लिए)',
            children: [
              const Text('यही सुरक्षित मॉडल, API Keys और AI मोड केस, डाक, साक्षी, पेशी, पैरवी कार्य और मुख्य Pairvi AI में उपयोग होते हैं। किसी एक अनुरोध का मोड अलग चुन सकते हैं।'),
              OutlinedButton.icon(
                key: const ValueKey('ai-mode-settings'),
                onPressed: _busy ? null : () async {
                  try {
                    final policy = await PairviAiPolicySettings.read(store: widget.store);
                    if (!mounted) return;
                    await Navigator.of(context).push<PairviAiPolicy>(
                      MaterialPageRoute(builder: (_) => PairviPolicyEditor(
                        initial: policy, persist: true, store: widget.store,
                      )),
                    );
                  } on PairviAiException catch (e) {
                    if (mounted) setState(() { _status = e.message; _error = true; });
                  }
                },
                icon: const Icon(Icons.tune),
                label: const Text('Single / Fallback / Combined'),
              ),
            ],
          ),
          _section(
            title: 'दस्तावेज़ पहचान (OCR)',
            children: [
              const Text('ऑफलाइन हिन्दी OCR और Google Vision की सेटिंग केस तथा डाक में साझा है। AI मॉडल का चयन ऊपर से करें।'),
              OutlinedButton.icon(
                key: const ValueKey('ai-shared-ocr-settings'),
                onPressed: _busy ? null : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const CloudOcrSettingsScreen())),
                icon: const Icon(Icons.document_scanner_outlined),
                label: const Text('OCR मॉडल और Vision API'),
              ),
            ],
          ),
          _section(
            title: '4. दैनिक AI सीमा',
            children: [
              const Text('Gemini, Groq, OpenRouter और ChatGPT के सभी प्रयास और कनेक्शन टेस्ट इसमें गिने जाते हैं।'),
              DropdownButtonFormField<int>(
                key: const ValueKey('ai-daily-limit'),
                initialValue: _dailyLimit,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'प्रति UTC दिन अनुरोध'),
                items: [
                  for (final limit in PairviAiSettings.dailyLimitOptions)
                    DropdownMenuItem(value: limit, child: Text('$limit अनुरोध')),
                ],
                onChanged: _busy || _dailyLimit == null ? null : (limit) {
                  if (limit == null) return;
                  _run(() async {
                    await PairviAiSettings.saveDailyLimit(limit, store: widget.store);
                    if (!mounted) return;
                    _dailyLimit = await PairviAiSettings.readDailyLimit(store: widget.store);
                    if (mounted) _status = 'दैनिक सीमा सुरक्षित हुई।';
                  });
                },
              ),
              const Text('यह ऐप की सुरक्षा सीमा है, मुफ्त API quota या शुल्क की गारंटी नहीं। सीमा बदलने से आज का उपयोग रीसेट नहीं होगा।'),
            ],
          ),
          _section(
            title: 'ChatGPT प्लान',
            children: [
              const Text('अपना ChatGPT अकाउंट और मॉडल जाँचकर सुरक्षित करें। फिर AI कार्यप्रणाली में ChatGPT चुनकर Pairvi AI के अनुरोध चलाएँ।'),
              OutlinedButton.icon(
                key: const ValueKey('ai-chatgpt-plan-settings'),
                onPressed: _busy || _openingChatGpt ? null : _openChatGpt,
                icon: const Icon(Icons.account_circle_outlined),
                label: const Text('ChatGPT अकाउंट और मॉडल'),
              ),
            ],
          ),
          Text(
            'मॉडल की उपलब्धता, कोटा और शुल्क आपके Google project पर निर्भर हैं। ऐप billing नहीं बदलता। फोन की साझा दैनिक AI सीमा ऊपर बदल सकते हैं; fallback प्रयास और परीक्षण भी इसमें गिने जाते हैं।',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Text(
            'Free Gemini पर व्यक्तिगत या गोपनीय न्यायालय रिकॉर्ड न भेजें। केवल काल्पनिक या पूरी तरह पहचान-रहित सामग्री प्रयोग करें।',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
