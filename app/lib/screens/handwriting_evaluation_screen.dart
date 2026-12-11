import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../utils/handwriting_evaluation.dart';
import '../utils/handwriting_htr_service.dart';
import '../utils/ocr_helper.dart';

/// The transcriptions and reference are used only for this evaluation screen.
class HandwritingEvaluationScreen extends StatefulWidget {
  const HandwritingEvaluationScreen({super.key});

  @override
  State<HandwritingEvaluationScreen> createState() =>
      _HandwritingEvaluationScreenState();
}

class _HandwritingEvaluationScreenState
    extends State<HandwritingEvaluationScreen> {
  final _reference = TextEditingController();
  final _candidate = TextEditingController();
  Map<HandwritingBaseline, HandwritingSample?>? _samples;
  Map<HandwritingBaseline, HandwritingMetrics> _metrics = {};
  HandwritingMetrics? _candidateMetrics;
  bool _includeCandidate = false;
  bool _busy = false;
  bool _failed = false;
  String? _modelError;
  final Map<HtrScript, bool> _installed = {};
  final Map<HtrScript, int> _downloadProgress = {};
  String _language = 'hi';

  @override
  void initState() {
    super.initState();
    _refreshModels();
  }

  Future<void> _refreshModels() async {
    final result = <HtrScript, bool>{};
    for (final script in HtrScript.values) {
      result[script] = await HandwritingHtrService.isInstalled(script);
    }
    if (mounted) setState(() => _installed.addAll(result));
  }

  Future<void> _downloadModel(HtrScript script) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _modelError = null;
      _downloadProgress[script] = 0;
    });
    try {
      await HandwritingHtrService.download(
        script,
        onProgress: (done, total) {
          if (mounted) setState(() => _downloadProgress[script] = done * 100 ~/ total);
        },
      );
      await _refreshModels();
    } catch (_) {
      if (mounted) setState(() => _modelError = 'मॉडल डाउनलोड/जाँच विफल। नेटवर्क देखकर फिर कोशिश करें।');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _downloadProgress.remove(script);
        });
      }
    }
  }

  Future<void> _scan(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final samples = await OcrHelper.scanHandwriting(source);
      if (!mounted || samples == null) return;
      setState(() {
        _samples = samples;
        _reference.clear();
        _candidate.clear();
        _includeCandidate = false;
        _clearMetrics();
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearMetrics() {
    _metrics = {};
    _candidateMetrics = null;
  }

  bool get _canCompare =>
      !_busy &&
      _reference.text.trim().isNotEmpty &&
      _reference.text.length <= HandwritingMetrics.maxCodeUnits &&
      (!_includeCandidate ||
          _candidate.text.length <= HandwritingMetrics.maxCodeUnits) &&
      (_includeCandidate ||
          _samples?.values.any((sample) => sample != null) == true);

  void _compare() {
    final samples = _samples;
    if (samples == null || !_canCompare) return;
    final reference = _reference.text;
    setState(() {
      _metrics = {
        for (final entry in samples.entries)
          if (entry.value case final sample?)
            entry.key: HandwritingMetrics.compare(reference, sample.text),
      };
      _candidateMetrics = _includeCandidate
          ? HandwritingMetrics.compare(reference, _candidate.text)
          : null;
    });
  }

  @override
  void dispose() {
    _reference.dispose();
    _candidate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final samples = _samples;
    final candidateMetrics = _candidateMetrics;
    return Scaffold(
      appBar: AppBar(title: const Text('हस्तलेखन OCR परीक्षण')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'पहले वैकल्पिक HTR model डाउनलोड करें, फिर उसी फोटो पर उपलब्ध '
            'local HTR और ML Kit engines की तुलना करें। पहचान केवल draft है।',
          ),
          _htrModelTile(HtrScript.devanagari, 'हिंदी HTR', 'लगभग 13 MB'),
          _htrModelTile(HtrScript.latin, 'English HTR', 'लगभग 78 MB'),
          if (_modelError != null) Text(_modelError!),
          DropdownButton<String>(
            value: _language,
            items: const [
              DropdownMenuItem(value: 'hi', child: Text('हिंदी नमूना')),
              DropdownMenuItem(value: 'en', child: Text('English sample')),
              DropdownMenuItem(value: 'mixed', child: Text('मिश्रित नमूना')),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value != null) setState(() => _language = value);
                  },
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: _busy ? null : () => _scan(ImageSource.camera),
                child: const Text('कैमरा'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _scan(ImageSource.gallery),
                child: const Text('फोटो'),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_failed) const Text('नई फोटो का परीक्षण विफल। दूसरी फोटो चुनें।'),
          if (samples != null) ...[
            for (final entry in samples.entries) ...[
              const SizedBox(height: 12),
              Text(entry.key.label),
              if (entry.value case final sample?) ...[
                Text('पहचान का समय: ${sample.inferenceMs} ms'),
                SelectableText(
                  sample.text.isEmpty ? 'कोई पाठ नहीं मिला' : sample.text,
                ),
              ] else
                const Text('इंजन विफल रहा या उसके पाठ की सीमा पार हुई।'),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _reference,
              enabled: !_busy,
              maxLength: HandwritingMetrics.maxCodeUnits,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'फोटो में वास्तव में लिखा सही पाठ',
              ),
              onChanged: (_) => setState(_clearMetrics),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'दूसरे ऑफ़लाइन मॉडल का परिणाम भी तुलना में लें',
              ),
              value: _includeCandidate,
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      _includeCandidate = value ?? false;
                      _clearMetrics();
                    }),
            ),
            if (_includeCandidate)
              TextField(
                controller: _candidate,
                enabled: !_busy,
                maxLength: HandwritingMetrics.maxCodeUnits,
                minLines: 2,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'उसी फोटो पर मिले मॉडल का मूल पाठ',
                  helperText: 'मॉडल को कोई पाठ न मिले तो यह बॉक्स खाली रखें।',
                ),
                onChanged: (_) => setState(_clearMetrics),
              ),
            FilledButton(
              onPressed: _canCompare ? _compare : null,
              child: const Text('त्रुटि दर मापें'),
            ),
            for (final entry in _metrics.entries)
              _MetricsResult(entry.key.label, entry.value),
            if (candidateMetrics != null)
              _MetricsResult('अलग ऑफ़लाइन मॉडल', candidateMetrics),
          ],
        ],
      ),
    );
  }

  Widget _htrModelTile(HtrScript script, String label, String size) {
    final installed = _installed[script] == true;
    final progress = _downloadProgress[script];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(installed ? 'इस डिवाइस पर उपलब्ध · ऑफलाइन' : 'वैकल्पिक डाउनलोड · $size'),
      trailing: installed
          ? IconButton(
              tooltip: 'इस डिवाइस से मॉडल हटाएँ',
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await HandwritingHtrService.remove(script);
                        await _refreshModels();
                      } catch (_) {
                        if (mounted) {
                          setState(() => _modelError = 'मॉडल हटाया नहीं जा सका।');
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              icon: const Icon(Icons.delete_outline),
            )
          : progress != null
              ? SizedBox(
                  width: 48,
                  child: Text('$progress%'),
                )
              : IconButton(
                  tooltip: 'HTR मॉडल डाउनलोड करें',
                  onPressed: _busy ? null : () => _downloadModel(script),
                  icon: const Icon(Icons.download),
                ),
    );
  }
}

class _MetricsResult extends StatelessWidget {
  const _MetricsResult(this.label, this.metrics);

  final String label;
  final HandwritingMetrics metrics;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(
        'CER: ${(metrics.cer * 100).toStringAsFixed(1)}% '
        '(${metrics.characterErrors}/${metrics.referenceCharacters})\n'
        'WER: ${(metrics.wer * 100).toStringAsFixed(1)}% '
        '(${metrics.wordErrors}/${metrics.referenceWords})',
      ),
    );
  }
}
