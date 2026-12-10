import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../utils/ocr_helper.dart';
import '../utils/handwriting_evaluation.dart';

/// Evaluation is deliberately separate from case editing. Raw text and
/// reference remain in memory; there is no apply, export or save action.
class HandwritingEvaluationScreen extends StatefulWidget {
  const HandwritingEvaluationScreen({super.key});

  @override
  State<HandwritingEvaluationScreen> createState() => _HandwritingEvaluationScreenState();
}

class _HandwritingEvaluationScreenState extends State<HandwritingEvaluationScreen> {
  final _reference = TextEditingController();
  HandwritingSample? _sample;
  HandwritingMetrics? _metrics;
  bool _busy = false;
  bool _failed = false;
  String _language = 'hi';

  Future<void> _scan(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _sample = null;
      _metrics = null;
      _reference.clear();
    });
    try {
      final result = await OcrHelper.scanHandwriting(source);
      if (mounted) setState(() => _sample = result);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _compare() {
    final sample = _sample;
    if (sample == null || _reference.text.trim().isEmpty) return;
    setState(() {
      _metrics = HandwritingMetrics.compare(_reference.text, sample.text);
    });
  }

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sample = _sample;
    final metrics = _metrics;
    return Scaffold(
      appBar: AppBar(title: const Text('हस्तलेखन OCR परीक्षण')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('प्रयोगात्मक परीक्षण — अभी हस्तलिखित फोटो की विश्वसनीय पहचान प्रमाणित नहीं है। केवल कृत्रिम या पहचान हटाए गए नमूने इस्तेमाल करें। यह स्क्रीन मुकदमे में कोई जानकारी नहीं भरेगी।'),
        const SizedBox(height: 12),
        const Text('इंजन: मौजूदा ML Kit Devanagari; यह विशेष हस्तलेखन मॉडल नहीं है।'),
        DropdownButton<String>(
          value: _language,
          items: const [
            DropdownMenuItem(value: 'hi', child: Text('हिंदी नमूना')),
            DropdownMenuItem(value: 'en', child: Text('English sample')),
            DropdownMenuItem(value: 'mixed', child: Text('मिश्रित नमूना')),
          ],
          onChanged: _busy ? null : (value) {
            if (value != null) setState(() {
              _language = value;
              _metrics = null;
            });
          },
        ),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: _busy ? null : () => _scan(ImageSource.camera), child: const Text('कैमरा')),
          OutlinedButton(onPressed: _busy ? null : () => _scan(ImageSource.gallery), child: const Text('फोटो')),
        ]),
        if (_busy) const LinearProgressIndicator(),
        if (_failed) const Text('परीक्षण विफल। दूसरी फोटो चुनें। कोई रिकॉर्ड नहीं बदला।'),
        if (sample != null) ...[
          const SizedBox(height: 12),
          Text('OCR समय: ${sample.inferenceMs} ms (केवल पहचान)'),
          const Text('इंजन से निकला पाठ:'),
          SelectableText(sample.text.isEmpty ? 'कोई पाठ नहीं मिला' : sample.text),
          const SizedBox(height: 12),
          TextField(
            controller: _reference,
            maxLength: 2000,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(labelText: 'फोटो में वास्तव में लिखा सही पाठ'),
            onChanged: (_) => setState(() => _metrics = null),
          ),
          FilledButton(onPressed: _reference.text.trim().isEmpty || _reference.text.length > HandwritingMetrics.maxCodeUnits ? null : _compare,
              child: const Text('त्रुटि दर मापें')),
          if (metrics != null) ...[
            Text('CER: ${(metrics.cer * 100).toStringAsFixed(1)}% (${metrics.characterErrors}/${metrics.referenceCharacters})'),
            Text('WER: ${(metrics.wer * 100).toStringAsFixed(1)}% (${metrics.wordErrors}/${metrics.referenceWords})'),
            const Text('कम त्रुटि दर बेहतर है। यह केवल इस नमूने का परिणाम है; मॉडल की समग्र सटीकता या अनुमोदन नहीं।'),
          ],
        ],
      ]),
    );
  }
}
