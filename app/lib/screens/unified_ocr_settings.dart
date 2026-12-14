import 'package:flutter/material.dart';
import '../services/unified_ocr.dart';
import 'pairvi_ai_settings_screen.dart';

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
      TextButton.icon(onPressed: _busy ? null : () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const PairviAiSettingsScreen())),
        icon: const Icon(Icons.tune), label: const Text('कौन से AI मॉडल इस्तेमाल हों?')),
      const Text('ऑनलाइन भेजने से पहले अनुमति ली जाएगी। असहमति वाले मान मूल से जाँचें।'),
    ]),
  ));
}
