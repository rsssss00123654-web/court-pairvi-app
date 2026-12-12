import 'package:flutter/material.dart';

import '../services/chatgpt_plan_service.dart';
import '../services/pairvi_ai.dart';
import 'chatgpt_plan_settings_screen.dart';

/// Plain conversation, intentionally separate from case mutation and OCR.
/// History stays in memory; only the explicitly consented messages leave the phone.
class ChatGptConversationScreen extends StatefulWidget {
  const ChatGptConversationScreen({super.key});

  @override
  State<ChatGptConversationScreen> createState() => _ChatGptConversationScreenState();
}

class _ChatGptConversationScreenState extends State<ChatGptConversationScreen> {
  final _input = TextEditingController();
  final _history = <Map<String, String>>[];
  ChatGptPlanSelection? _selection;
  PairviAiCancellation? _cancel;
  bool _busy = true;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final selection = await ChatGptPlanSelection.read();
      if (!mounted) return;
      if (_selection != null && (selection == null || !_selection!.sameAs(selection))) {
        _history.clear();
        _input.clear();
      }
      _selection = selection;
      _status = selection == null ? 'पहले ChatGPT अकाउंट और मॉडल जाँचकर सुरक्षित करें।' : '';
    } on PairviAiException catch (e) {
      _selection = null;
      _status = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settings() async {
    if (_busy) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => const ChatGptPlanSettingsScreen()));
    if (!mounted) return;
    setState(() => _busy = true);
    await _load();
  }

  Future<void> _send() async {
    if (_busy || _selection == null) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final selected = _selection!;
    final messages = [
      for (final item in _history) Map<String, String>.of(item),
      {'role': 'user', 'content': text},
    ];
    if (messages.length > 24 ||
        messages.fold<int>(0, (n, m) => n + m['content']!.length) > 32000) {
      setState(() => _status = 'बातचीत की सीमा पूरी हुई। नई बातचीत शुरू करें।');
      return;
    }
    setState(() => _busy = true);
    final cancellation = PairviAiCancellation();
    _cancel = cancellation;
    try {
      final allowed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('ChatGPT को संदेश भेजें?'),
        content: Text('मॉडल: ${selected.model}\nइस संदेश और ${_history.length} पिछले संदेशों को OpenAI भेजा जाएगा। केवल काल्पनिक या पहचान-रहित सामग्री भेजें। यह आपके ChatGPT प्लान की उपयोग सीमा में गिना जाएगा।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('भेजें')),
        ],
      ));
      if (allowed != true || !mounted || cancellation.isCancelled) return;
      setState(() => _status = 'जवाब प्राप्त किया जा रहा है…');
      final answer = await ChatGptPlanService.instance.chat(selected, messages,
        cancellation: cancellation);
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _history.addAll([messages.last, {'role': 'assistant', 'content': answer}]);
        _input.clear();
        _status = '';
      });
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _status = e.message);
    } catch (_) {
      if (mounted) setState(() => _status = 'ChatGPT जवाब प्राप्त नहीं हुआ।');
    } finally {
      _cancel = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('ChatGPT बातचीत'),
      actions: [
        IconButton(tooltip: 'नई बातचीत', onPressed: _busy ? null : () => setState(() {
          _history.clear();
          _input.clear();
          _status = '';
        }), icon: const Icon(Icons.edit_square)),
        IconButton(tooltip: 'ChatGPT सेटिंग्स', onPressed: _busy ? null : _settings,
          icon: const Icon(Icons.settings_outlined)),
      ],
    ),
    body: SafeArea(child: Column(children: [
      Padding(padding: const EdgeInsets.all(8),
        child: Text(_selection?.model ?? 'ChatGPT कनेक्शन आवश्यक है')),
      if (_selection == null)
        OutlinedButton(onPressed: _busy ? null : _settings, child: const Text('ChatGPT सेटिंग्स')),
      Expanded(child: ListView(padding: const EdgeInsets.all(12), children: [
        const Text('सामान्य प्रश्न पूछें। ऐप रिकॉर्ड में बदलाव के लिए Pairvi AI इस्तेमाल करें। बातचीत केवल इस स्क्रीन की मेमोरी में रहती है।'),
        for (final message in _history)
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(message['role'] == 'user' ? 'आप' : 'ChatGPT',
                style: Theme.of(context).textTheme.titleSmall),
              SelectableText(message['content']!),
            ],
          ))),
        if (_status.isNotEmpty)
          Semantics(liveRegion: true, child: Text(_status)),
        if (_busy) const LinearProgressIndicator(),
      ])),
      Padding(padding: const EdgeInsets.all(8), child: Row(children: [
        Expanded(child: TextField(controller: _input, enabled: !_busy && _selection != null,
          maxLength: 8000, minLines: 1, maxLines: 4,
          decoration: const InputDecoration(labelText: 'संदेश लिखें', counterText: ''))),
        IconButton(tooltip: _busy ? 'रोकें' : 'भेजें',
          onPressed: _busy ? (_cancel == null ? null : () => _cancel?.cancel())
              : _selection == null ? null : _send,
          icon: Icon(_busy ? Icons.stop : Icons.send_outlined)),
      ])),
    ])),
  );
}
