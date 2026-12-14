import 'package:flutter/material.dart';
import '../services/local_ocr.dart';

/// Check the bundled client and optionally run real local recognition on a
/// synthetic sample. No document selection, API key, download or upload.
class LocalOcrSetup extends StatefulWidget {
  const LocalOcrSetup({super.key});
  @override
  State<LocalOcrSetup> createState() => _LocalOcrSetupState();
}

class _LocalOcrSetupState extends State<LocalOcrSetup> {
  bool _busy = false;
  bool? _ready;
  bool? _testPassed;
  String _message = '';
  String? _recognized;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check({bool test = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true; _message = '';
      _testPassed = null; _recognized = null;
    });
    try {
      if (test) {
        final result = await LocalOcrService.selfTest();
        if (!mounted) return;
        setState(() {
          _ready = true;
          _testPassed = result.passed;
          _recognized = result.recognized;
          _message = result.passed
              ? 'स्थानीय नमूना परीक्षण सफल।'
              : 'मॉडल चला, लेकिन नमूने का पूरा पाठ सही नहीं पढ़ा।';
        });
      } else {
        final ready = await LocalOcrService.status();
        if (!mounted) return;
        setState(() {
          _ready = ready;
          _message = ready ? 'मॉडल ऐप में शामिल है। स्थानीय OCR परीक्षण कर सकते हैं।'
              : 'स्थानीय OCR शुरू नहीं हुआ। ऐप फिर खोलें।';
        });
      }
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
        const Text('हिन्दी और अंग्रेजी का मॉडल APK में शामिल है। अलग डाउनलोड, इंटरनेट या API Key की जरूरत नहीं है।'),
        if (_busy) const LinearProgressIndicator(),
        if (_message.isNotEmpty) Text(_message,
          key: const ValueKey('local-ocr-message'),
          style: _testPassed == false || _ready == false
              ? TextStyle(color: Theme.of(context).colorScheme.error) : null),
        if (_recognized != null) ...[
          const SizedBox(height: 8),
          const Text('नमूना: अपराध संख्या 125/2026 · CJM-18'),
          SelectableText(_recognized!.trim().isEmpty ? 'कोई पाठ नहीं मिला।' : _recognized!,
            key: const ValueKey('local-ocr-test-output')),
        ],
        Wrap(spacing: 8, children: [
          FilledButton.tonalIcon(
            key: const ValueKey('local-ocr-self-test'),
            onPressed: _busy ? null : () => _check(test: true),
            icon: const Icon(Icons.document_scanner_outlined),
            label: const Text('OCR परीक्षण करें')),
          TextButton.icon(
            key: const ValueKey('local-ocr-status'),
            onPressed: _busy ? null : () => _check(),
            icon: const Icon(Icons.refresh), label: const Text('स्थिति जाँचें')),
        ]),
        const Text('नमूना परीक्षण वास्तविक डाक की शुद्धता की गारंटी नहीं है। धुंधले या हस्तलिखित पत्र में मूल देखकर सुधारें या अलग से Cloud OCR/AI चुनें।'),
      ]),
    ),
  );
}
