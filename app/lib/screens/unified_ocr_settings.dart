import 'package:flutter/material.dart';
import '../services/unified_ocr.dart';
import 'pairvi_ai_settings_screen.dart';
import 'pairvi_ai_policy_editor.dart';
import '../services/pairvi_ai_fusion.dart';

class UnifiedOcrSettingsCard extends StatefulWidget {
  const UnifiedOcrSettingsCard({super.key});
  @override
  State<UnifiedOcrSettingsCard> createState() => _UnifiedOcrSettingsCardState();
}

class _UnifiedOcrSettingsCardState extends State<UnifiedOcrSettingsCard> {
  UnifiedOcrMode _mode = UnifiedOcrMode.offline;
  bool _busy = true;
  String _message = '';
  @override
  void initState() {
    super.initState();
    _load();
  }
  Future<void> _load() async {
    final mode = await UnifiedOcrSettings.read();
    if (mounted) setState(() { _mode = mode; _busy = false; });
  }
  Future<void> _save(UnifiedOcrMode mode) async {
    if (_busy) return;
    setState(() { _busy = true; _message = ''; });
    try {
      await UnifiedOcrSettings.save(mode);
      if (mounted) setState(() { _mode = mode; _message = 'पूरे ऐप का OCR मोड सुरक्षित।'; });
    } catch (_) {
      if (mounted) setState(() => _message = 'OCR मोड सुरक्षित नहीं हुआ।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseModels() async {
    if (_busy) return;
    setState(() { _busy = true; _message = ''; });
    try {
      final policy = await PairviAiPolicySettings.read().timeout(const Duration(seconds: 3));
      if (!mounted) return;
      final selected = await Navigator.of(context).push<PairviAiPolicy>(MaterialPageRoute(
        builder: (_) => PairviPolicyEditor(initial: policy, persist: true, ocrProvidersOnly: true)));
      if (mounted && selected != null) setState(() => _message = 'चुने OCR AI मॉडल सुरक्षित।');
    } catch (_) {
      if (mounted) setState(() => _message = 'AI मॉडल सेटिंग नहीं खुली। फिर कोशिश करें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('दस्तावेज़ कैसे पढ़ें?', style: Theme.of(context).textTheme.titleMedium),
      const Text('एक विकल्प चुनें। पहली बार मोड सुरक्षित करने के बाद केस, डाक और साझा AI फोटो/PDF पहचान में यही लागू होगा।'),
      for (final mode in UnifiedOcrMode.values)
        ListTile(
          key: ValueKey('unified-ocr-' + mode.name),
          contentPadding: EdgeInsets.zero,
          leading: Icon(_mode == mode ? Icons.radio_button_checked : Icons.radio_button_off),
          title: Text(mode.label),
          subtitle: Text(mode.description),
          selected: _mode == mode,
          enabled: !_busy,
          onTap: _busy ? null : () => _save(mode),
        ),
      if (_busy) const LinearProgressIndicator(),
      if (_message.isNotEmpty) Text(_message),
      TextButton.icon(onPressed: _busy ? null : _chooseModels,
        icon: const Icon(Icons.tune), label: const Text('OCR के AI मॉडल चुनें')),
      TextButton.icon(onPressed: _busy ? null : () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const PairviAiSettingsScreen())),
        icon: const Icon(Icons.key), label: const Text('API Key / AI सेटिंग्स')),
      const Text('ऑनलाइन भेजने से पहले अनुमति ली जाएगी। असहमति वाले मान मूल से जाँचें।'),
    ]),
  ));
}
