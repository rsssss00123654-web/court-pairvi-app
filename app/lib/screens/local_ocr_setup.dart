import 'package:flutter/material.dart';
import '../services/local_ocr.dart';

/// Explicit model preparation. Never starts a scan, uploads a letter, or
/// treats an accepted download request as completed installation.
class LocalOcrSetup extends StatefulWidget {
  const LocalOcrSetup({super.key});
  @override
  State<LocalOcrSetup> createState() => _LocalOcrSetupState();
}

class _LocalOcrSetupState extends State<LocalOcrSetup> {
  bool _busy = false;
  bool? _ready;
  String _message = '';

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check({bool download = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _message = ''; });
    try {
      final ready = download
          ? await LocalOcrService.requestDownload()
          : await LocalOcrService.status();
      if (!mounted) return;
      setState(() {
        _ready = ready;
        _message = ready ? 'हिन्दी/अंग्रेजी मॉडल तैयार है।'
          : download ? 'मॉडल डाउनलोड का अनुरोध भेजा गया। पूरा होने के बाद स्थिति फिर जाँचें।'
          : 'मॉडल अभी तैयार नहीं है। एक बार इंटरनेट से तैयार करें।';
      });
    } on LocalOcrException catch (e) {
      if (mounted) setState(() { _ready = null; _message = e.message; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('ऑफलाइन हिन्दी OCR', style: Theme.of(context).textTheme.titleMedium),
        const Text('पहली बार Google Play Services से मॉडल डाउनलोड होगा। उसके बाद फोटो की पहचान फोन पर होगी; API Key जरूरी नहीं।'),
        if (_busy) const LinearProgressIndicator(),
        if (_message.isNotEmpty) Text(_message),
        Wrap(spacing: 8, children: [
          if (_ready != true)
            FilledButton.tonalIcon(
              key: const ValueKey('local-ocr-download'),
              onPressed: _busy ? null : () => _check(download: true),
              icon: const Icon(Icons.download_outlined), label: const Text('मॉडल तैयार करें')),
          TextButton.icon(
            key: const ValueKey('local-ocr-status'),
            onPressed: _busy ? null : () => _check(),
            icon: const Icon(Icons.refresh), label: const Text('स्थिति जाँचें')),
        ]),
        const Text('धुंधले या हस्तलिखित पत्र में गलत पहचान हो सकती है। मूल देखकर सुधारें या अलग से OCR/AI विकल्प चुनें।'),
      ]),
    ),
  );
}
