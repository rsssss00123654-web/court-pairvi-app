import 'dart:async';
import 'package:flutter/material.dart';
import '../models/dak_record.dart';
import '../services/dak_intake_service.dart';
import '../utils/dak_learning.dart';
import '../utils/secure_settings.dart';

/// Debounced, read-only preview using the existing offline intake engine.
/// Does not create drafts, change form values or send data over the network.
class DakSmartPreview extends StatefulWidget {
  const DakSmartPreview({super.key, required this.controller, this.learningStore});
  final TextEditingController controller;
  final SecureValueStore? learningStore;
  @override
  State<DakSmartPreview> createState() => _DakSmartPreviewState();
}

class _DakSmartPreviewState extends State<DakSmartPreview> {
  Timer? _timer;
  List<DakIntakeCandidate> _items = const [];
  String _error = '';
  String? _lastText;
  bool _pending = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _changed();
  }
  @override
  void didUpdateWidget(covariant DakSmartPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.learningStore != widget.learningStore) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _lastText = null;
      _changed();
    }
  }
  void _changed() {
    final text = widget.controller.text;
    if (_lastText == text) return;
    _lastText = text;
    final revision = ++_revision;
    _timer?.cancel();
    setState(() {
      _items = const [];
      _error = '';
      _pending = text.trim().isNotEmpty;
    });
    if (text.trim().isEmpty) return;
    _timer = Timer(const Duration(milliseconds: 500), () async {
      try {
        final learning = await DakLearning.load(store: widget.learningStore);
        if (!mounted || revision != _revision) return;
        final items = DakIntakeService.fromText(text, learning: learning);
        if (!mounted || revision != _revision) return;
        setState(() { _items = items; _pending = false; });
      } catch (_) {
        if (!mounted || revision != _revision) return;
        setState(() {
          _pending = false;
          _error = 'पूर्वावलोकन नहीं बन पाया। पाठ से कॉलम भरें चुनकर जाँचें।';
        });
      }
    });
  }
  @override
  void dispose() {
    ++_revision;
    _timer?.cancel();
    widget.controller.removeListener(_changed);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    if ((_lastText ?? '').trim().isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('टाइपिंग पूर्वावलोकन (ऑफलाइन)',
              style: TextStyle(fontWeight: FontWeight.w600)),
            if (_pending) const Text('जानकारी पहचान रहे हैं…'),
            if (_error.isNotEmpty) Text(_error),
            if (!_pending && _error.isEmpty) ...[
              Text('${_items.length} डाक पहचानी गईं। अभी कोई रिकॉर्ड सुरक्षित नहीं हुआ है।'),
              for (final item in _items.take(3))
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  initiallyExpanded: _items.length == 1,
                  title: Text(DakRecord(receivedDate: '', category: item.category,
                      fields: item.fields).letterTypeLabel),
                  subtitle: Text('${item.fields.length} कॉलम भरे'),
                  children: [
                    for (final entry in item.fields.entries)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(DakRecord.fieldLabels[entry.key] ?? entry.key),
                        subtitle: Text(entry.value, maxLines: 4, overflow: TextOverflow.ellipsis),
                      ),
                    if (item.fields.isEmpty)
                      const Text('स्पष्ट कॉलम नहीं मिले। समीक्षा में स्वयं भरें।'),
                    for (final warning in item.warnings) Text(warning),
                    if (item.originalText.isNotEmpty)
                      ExpansionTile(
                        title: const Text('मूल पाठ और बाकी जानकारी'),
                        tilePadding: EdgeInsets.zero,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 180),
                            child: SingleChildScrollView(
                              child: SelectableText(item.originalText),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              if (_items.length > 3)
                const Text('शेष डाक पूरी समीक्षा में दिखेंगी।'),
            ],
          ],
        ),
      ),
    );
  }
}
