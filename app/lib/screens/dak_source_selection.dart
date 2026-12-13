import 'package:flutter/material.dart';
import '../models/dak_record.dart';
import '../utils/dak_ocr_parser.dart';
import '../utils/printed_ocr_parser.dart';
import '../utils/dak_learning.dart';
import 'dak_widgets.dart';

/// Original evidence is not rewritten; only an explicitly chosen field changes.
class DakSourceSelection extends StatefulWidget {
  const DakSourceSelection({super.key, required this.category,
    required this.text, this.preview, required this.onAssign});
  final DakCategory category;
  final String text;
  final OcrPagePreview? preview;
  final Future<bool> Function(String key, String value) onAssign;

  @override
  State<DakSourceSelection> createState() => _DakSourceSelectionState();
}

class _DakSourceSelectionState extends State<DakSourceSelection> {
  final _value = TextEditingController();
  String? _field;
  String _message = '';
  String? _sourceLabel;
  bool _busy = false;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _select(String text) {
    final value = text.trim();
    if (value.isNotEmpty && value.length <= 500) {
      final explicit = RegExp(r'^([^:\n：]{2,48})[:：]\s*(.+)
    }
  }

  Future<void> _assign() async {
    final key = _field;
    if (key == null || !widget.category.fieldKeys.contains(key)) {
      setState(() => _message = 'पहले कॉलम चुनें।');
      return;
    }
    final value = DakOcrParser.normalizeField(key, _value.text);
    if (value == null) {
      setState(() => _message = 'चुना मान अमान्य है। केवल मान रखें और तारीख/संख्या जाँचें।');
      return;
    }
    setState(() { _busy = true; _message = ''; });
    try {
      final applied = await widget.onAssign(key, value);
      if (mounted && applied) {
        setState(() => _message = 'मान समीक्षा के लिए भरा गया।');
        final label = _sourceLabel;
        if (label != null && DakLearning.allowedFields.contains(key) &&
            await confirmDakAction(context, title: 'इस सामान्य लेबल का अर्थ याद रखें?',
              message: '“$label” → ${DakRecord.fieldLabels[key]}। केवल श्रेणी का लेबल सुरक्षित होगा, चुना व्यक्तिगत मान नहीं।',
              action: 'याद रखें')) {
          try {
            final learning = await DakLearning.load();
            await learning.add(widget.category,label,key).save();
            if (mounted) setState(() => _message = 'मान भरा गया; लेबल याद रखा गया।');
          } catch (_) {
            if (mounted) setState(() => _message = 'मान भरा गया; लेबल सुरक्षित नहीं हुआ।');
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'मान नहीं भरा गया। दोबारा प्रयास करें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    return ExpansionTile(
      title: const Text('मूल फोटो / पाठ से कॉलम भरें'),
      tilePadding: EdgeInsets.zero,
      children: [
        if (preview != null) ...[
          const Text('पहचानी पंक्ति पर टैप करें या फोटो बड़ा करें।'),
          LayoutBuilder(builder: (context, constraints) => Stack(
            children: [
              Image.memory(preview.bytes, width: constraints.maxWidth,
                fit: BoxFit.fitWidth, errorBuilder: (_, __, ___) =>
                  const Text('फोटो पूर्वावलोकन नहीं खुला')),
              Positioned.fill(child: LayoutBuilder(builder: (context, area) =>
                Stack(children: [
                  for (final line in preview.lines.entries)
                    if (line.value.left >= 0 && line.value.top >= 0 &&
                        line.value.right <= 1 && line.value.bottom <= 1 &&
                        line.value.right > line.value.left && line.value.bottom > line.value.top)
                      Positioned(
                        left: line.value.left * area.maxWidth,
                        top: line.value.top * area.maxHeight,
                        width: (line.value.right - line.value.left) * area.maxWidth,
                        height: (line.value.bottom - line.value.top) * area.maxHeight,
                        child: GestureDetector(
                          onTap: () => _select(line.key),
                          child: Container(color: Colors.amber.withValues(alpha: .15)),
                        ),
                      ),
                ]))),
            ],
          )),
          TextButton.icon(
            icon: const Icon(Icons.zoom_in),
            label: const Text('फोटो बड़ा करें'),
            onPressed: () => showDialog<void>(
              context: context, builder: (_) => Dialog(
                child: SizedBox(height: 440, child: InteractiveViewer(
                  maxScale: 5, child: Image.memory(preview.bytes, fit: BoxFit.contain))),
              )),
          ),
        ],
        if (widget.text.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: SelectableText(widget.text, onSelectionChanged: (selection, _) {
                if (selection.isValid && !selection.isCollapsed &&
                    selection.start >= 0 && selection.end <= widget.text.length) {
                  _select(selection.textInside(widget.text));
                }
              }),
            ),
          ),
        const SizedBox(height: 8),
        TextField(controller: _value, enabled: !_busy, minLines: 1,
          maxLines: 3, maxLength: 500,
          decoration: const InputDecoration(labelText: 'चुना पाठ — केवल मान रखें')),
        DropdownButtonFormField<String>(
          key: ValueKey(widget.category),
          value: widget.category.fieldKeys.contains(_field) ? _field : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'किस कॉलम में भरें'),
          items: [
            for (final key in widget.category.fieldKeys)
              DropdownMenuItem(value: key, child: Text(DakRecord.fieldLabels[key]!,
                overflow: TextOverflow.ellipsis)),
          ],
          onChanged: _busy ? null : (value) => setState(() => _field = value),
        ),
        if (_message.isNotEmpty) Text(_message),
        OutlinedButton.icon(onPressed: _busy ? null : _assign,
          icon: const Icon(Icons.input), label: const Text('चुना पाठ भरें')),
      ],
    );
  }
}
).firstMatch(value);
      final label = explicit?.group(1)?.trim();
      _sourceLabel = label != null && DakLearning.validLabel(label) &&
          !DakOcrParser.isBuiltInLabel(label) ? label : null;
      final known = DakOcrParser.labelledValues(value);
      _value.text = known.length == 1 ? known.single.value
        : _sourceLabel != null ? explicit!.group(2)!.trim() : value;
      setState(() => _message = '');
    }
  }

  Future<void> _assign() async {
    final key = _field;
    if (key == null || !widget.category.fieldKeys.contains(key)) {
      setState(() => _message = 'पहले कॉलम चुनें।');
      return;
    }
    final value = DakOcrParser.normalizeField(key, _value.text);
    if (value == null) {
      setState(() => _message = 'चुना मान अमान्य है। केवल मान रखें और तारीख/संख्या जाँचें।');
      return;
    }
    setState(() { _busy = true; _message = ''; });
    try {
      final applied = await widget.onAssign(key, value);
      if (mounted && applied) setState(() => _message = 'मान समीक्षा के लिए भरा गया।');
    } catch (_) {
      if (mounted) setState(() => _message = 'मान नहीं भरा गया। दोबारा प्रयास करें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    return ExpansionTile(
      title: const Text('मूल फोटो / पाठ से कॉलम भरें'),
      tilePadding: EdgeInsets.zero,
      children: [
        if (preview != null) ...[
          const Text('पहचानी पंक्ति पर टैप करें या फोटो बड़ा करें।'),
          LayoutBuilder(builder: (context, constraints) => Stack(
            children: [
              Image.memory(preview.bytes, width: constraints.maxWidth,
                fit: BoxFit.fitWidth, errorBuilder: (_, __, ___) =>
                  const Text('फोटो पूर्वावलोकन नहीं खुला')),
              Positioned.fill(child: LayoutBuilder(builder: (context, area) =>
                Stack(children: [
                  for (final line in preview.lines.entries)
                    if (line.value.left >= 0 && line.value.top >= 0 &&
                        line.value.right <= 1 && line.value.bottom <= 1 &&
                        line.value.right > line.value.left && line.value.bottom > line.value.top)
                      Positioned(
                        left: line.value.left * area.maxWidth,
                        top: line.value.top * area.maxHeight,
                        width: (line.value.right - line.value.left) * area.maxWidth,
                        height: (line.value.bottom - line.value.top) * area.maxHeight,
                        child: GestureDetector(
                          onTap: () => _select(line.key),
                          child: Container(color: Colors.amber.withValues(alpha: .15)),
                        ),
                      ),
                ]))),
            ],
          )),
          TextButton.icon(
            icon: const Icon(Icons.zoom_in),
            label: const Text('फोटो बड़ा करें'),
            onPressed: () => showDialog<void>(
              context: context, builder: (_) => Dialog(
                child: SizedBox(height: 440, child: InteractiveViewer(
                  maxScale: 5, child: Image.memory(preview.bytes, fit: BoxFit.contain))),
              )),
          ),
        ],
        if (widget.text.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: SelectableText(widget.text, onSelectionChanged: (selection, _) {
                if (selection.isValid && !selection.isCollapsed &&
                    selection.start >= 0 && selection.end <= widget.text.length) {
                  _select(selection.textInside(widget.text));
                }
              }),
            ),
          ),
        const SizedBox(height: 8),
        TextField(controller: _value, enabled: !_busy, minLines: 1,
          maxLines: 3, maxLength: 500,
          decoration: const InputDecoration(labelText: 'चुना पाठ — केवल मान रखें')),
        DropdownButtonFormField<String>(
          key: ValueKey(widget.category),
          value: widget.category.fieldKeys.contains(_field) ? _field : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'किस कॉलम में भरें'),
          items: [
            for (final key in widget.category.fieldKeys)
              DropdownMenuItem(value: key, child: Text(DakRecord.fieldLabels[key]!,
                overflow: TextOverflow.ellipsis)),
          ],
          onChanged: _busy ? null : (value) => setState(() => _field = value),
        ),
        if (_message.isNotEmpty) Text(_message),
        OutlinedButton.icon(onPressed: _busy ? null : _assign,
          icon: const Icon(Icons.input), label: const Text('चुना पाठ भरें')),
      ],
    );
  }
}
