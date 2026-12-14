import 'package:flutter/material.dart';

import '../services/pairvi_ai.dart';
import '../services/pairvi_ai_fusion.dart';

/// Shared policy editor: used for saved defaults and one-request overrides.
class PairviPolicyEditor extends StatefulWidget {
  const PairviPolicyEditor({super.key, required this.initial, required this.persist,
    this.store, this.ocrProvidersOnly = false});
  final PairviAiPolicy initial;
  final bool persist;
  final bool ocrProvidersOnly;
  final PairviAiSettingsStore? store;
  @override
  State<PairviPolicyEditor> createState() => _PairviPolicyEditorState();
}

class _PairviPolicyEditorState extends State<PairviPolicyEditor> {
  late PairviAiPolicy _policy = widget.initial;
  bool _busy = false;
  String _error = '';

  String get _selection => _policy.mode == PairviAiMode.combined && _policy.parallel
      ? 'parallel' : _policy.mode.name;

  void _select(String? value) {
    if (value == null) return;
    final mode = value == 'parallel'
        ? PairviAiMode.combined : PairviAiMode.values.byName(value);
    setState(() => _policy = _policy.copyWith(
      mode: mode,
      parallel: value == 'parallel',
    ));
  }

  Widget _modeTile(String value, String title, String subtitle) => RadioListTile<String>(
    key: ValueKey('ai-mode-$value'),
    value: value,
    groupValue: _selection,
    onChanged: _busy ? null : _select,
    title: Text(title),
    subtitle: Text(subtitle),
  );

  Future<void> _save() async {
    setState(() { _busy = true; _error = ''; });
    try {
      if (widget.persist) {
        await PairviAiPolicySettings.save(_policy, store: widget.store);
      }
      if (mounted) Navigator.pop(context, _policy);
    } catch (_) {
      if (mounted) setState(() { _busy = false; _error = 'AI मोड सुरक्षित नहीं हुआ।'; });
    }
  }

  void _move(int index, int delta) {
    final order = _policy.order.toList();
    final next = index + delta;
    if (next < 0 || next >= order.length) return;
    final item = order.removeAt(index);
    order.insert(next, item);
    setState(() => _policy = _policy.copyWith(order: order));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.ocrProvidersOnly ? 'OCR के AI मॉडल' : widget.persist ? 'AI कार्यप्रणाली' : 'इस अनुरोध का AI मोड')),
    body: ListView(padding: const EdgeInsets.all(12), children: [
      const Text('सामान्य स्थानीय काम फोन पर ही रहेंगे। चुना मोड केवल cloud AI के लिए है।'),
      if (!widget.ocrProvidersOnly) ...[
      _modeTile('single', 'Single AI · एक AI',
        'केवल एक चुनी हुई AI सेवा।'),
      _modeTile('fallback', 'Automatic Fallback',
        'अनुमत समस्या होने पर चुने क्रम में अगले उपलब्ध AI का प्रयास।'),
      _modeTile('combined', 'Sequential Combined',
        'चुने हुए AI एक-एक करके काम करेंगे और उनके परिणाम फोन पर मिलेंगे।'),
      _modeTile('parallel', 'Parallel Combined',
        'एक साथ अधिकतम ${PairviAiParallel.maxConcurrent} AI; बाकी अगली बारी में। परिणामों का स्थानीय मिलान।'),
      const Divider(),
      if (_policy.mode == PairviAiMode.single)
        for (final p in PairviAiProvider.values)
          RadioListTile<PairviAiProvider>(
            value: p, groupValue: _policy.single,
            onChanged: _busy ? null : (v) {
              if (v != null) setState(() => _policy = _policy.copyWith(single: v));
            },
            title: Text(p.label),
          ),
      if (_policy.mode == PairviAiMode.fallback)
        for (var i = 0; i < _policy.order.length; i++)
          ListTile(
            title: Text('${i + 1}. ${_policy.order[i].label}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'ऊपर', onPressed: _busy || i == 0 ? null : () => _move(i, -1),
                icon: const Icon(Icons.arrow_upward)),
              IconButton(tooltip: 'नीचे', onPressed: _busy || i == _policy.order.length - 1 ? null : () => _move(i, 1),
                icon: const Icon(Icons.arrow_downward)),
            ]),
          ),
      ],
      if (widget.ocrProvidersOnly || _policy.mode == PairviAiMode.combined) ...[
        Text('संयुक्त AI चुनें (${_policy.combined.length})',
          style: Theme.of(context).textTheme.titleMedium),
        for (final p in PairviAiProvider.values)
          CheckboxListTile(
            key: ValueKey('ai-combined-${p.name}'),
            value: _policy.combined.contains(p),
            onChanged: _busy ? null : (checked) {
              final next = _policy.combined.toSet();
              if (checked == true) {
                next.add(p);
              } else if (next.length > 1) {
                next.remove(p);
              }
              setState(() => _policy = _policy.copyWith(combined: [
                for (final provider in PairviAiProvider.values)
                  if (next.contains(provider)) provider,
              ]));
            },
            title: Text(p.label),
          ),
        if (!widget.ocrProvidersOnly) SwitchListTile(
          key: const ValueKey('ai-deep-verify'),
          value: _policy.deepVerify,
          onChanged: _busy ? null : (v) => setState(() => _policy = _policy.copyWith(deepVerify: v)),
          title: const Text('Deep Verification'),
          subtitle: const Text('विरोधाभास होने पर मूल स्रोत की एक अतिरिक्त स्वतंत्र जाँच; अलग अनुमति और एक अतिरिक्त अनुरोध।'),
        ),
        const Text('टेक्स्ट-केवल Custom AI दस्तावेज़ के निकाले गए पाठ की अतिरिक्त समीक्षा कर सकते हैं। यह स्वतंत्र OCR प्रमाण नहीं है।'),
        const Text('सहमति प्रमाण नहीं है। विवादित फ़ील्ड स्वतः नहीं चुने जाएँगे। अलग पहचान वाले रिकॉर्ड नहीं मिलेंगे।'),
      ],
      if (widget.ocrProvidersOnly) const Text('ये मॉडल Smart Auto, Combined और Parallel OCR में उपलब्ध रहेंगे। API Key और सामान्य AI मोड नहीं बदलेंगे।'),
      const SizedBox(height: 12),
      const Text('हर cloud प्रयास दैनिक सीमा में गिना जाएगा। केवल पहचान-रहित सामग्री भेजें। उपलब्धता और शुल्क खाते पर निर्भर हैं।'),
      if (_error.isNotEmpty) Text(_error),
      const SizedBox(height: 12),
      FilledButton(key: const ValueKey('ai-mode-save'), onPressed: _busy ? null : _save,
        child: Text(widget.ocrProvidersOnly ? 'मॉडल सुरक्षित करें' : widget.persist ? 'डिफॉल्ट सुरक्षित करें' : 'इस अनुरोध के लिए चुनें')),
    ]),
  );
}
