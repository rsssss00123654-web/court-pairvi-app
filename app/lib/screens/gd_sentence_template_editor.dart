import 'package:flutter/material.dart';
import '../models/dak_record.dart';
import '../utils/gd_sentence_templates.dart';
import '../utils/secure_settings.dart';

/// Editing a generic template is separate from editing a particular report.
class GdSentenceTemplateEditor extends StatefulWidget {
  const GdSentenceTemplateEditor({super.key, required this.record, this.store});
  final DakRecord record;
  final SecureValueStore? store;
  @override
  State<GdSentenceTemplateEditor> createState() => _GdSentenceTemplateEditorState();
}

class _GdSentenceTemplateEditorState extends State<GdSentenceTemplateEditor> {
  final _template = TextEditingController();
  bool _busy = true;
  String _message = '';
  @override
  void initState() {
    super.initState();
    _load();
  }
  Future<void> _load() async {
    final saved = await GdSentenceTemplates.load(widget.record, store: widget.store);
    if (!mounted) return;
    _template.text = saved ?? GdSentenceTemplates.starter(widget.record);
    setState(() => _busy = false);
  }
  @override
  void dispose() {
    _template.dispose();
    super.dispose();
  }
  Future<void> _save({bool reset = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _message = ''; });
    try {
      await GdSentenceTemplates.save(widget.record, reset ? null : _template.text,
        store: widget.store);
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted) setState(() => _message = 'टेम्पलेट सुरक्षित नहीं हुआ। फिर प्रयास करें।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
  String _preview() {
    try {
      return GdSentenceTemplates.render(widget.record, _template.text);
    } on FormatException catch (error) {
      return error.message;
    }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('GD वाक्य: ${widget.record.letterTypeLabel}'),
    content: SizedBox(width: 520, child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('हर पंक्ति एक वाक्यांश है। जिस कॉलम का मान खाली होगा, वह पंक्ति नहीं जुड़ेगी। केवल सामान्य भाषा रखें, वास्तविक नाम या पता टेम्पलेट में स्थायी न लिखें।'),
        if (_busy) const LinearProgressIndicator(),
        TextField(controller: _template, enabled: !_busy,
          minLines: 5, maxLines: 10, maxLength: GdSentenceTemplates.maxTemplateLength,
          decoration: const InputDecoration(labelText: 'वाक्य टेम्पलेट'),
          onChanged: (_) => setState(() {})),
        const Text('उपलब्ध कॉलम जोड़ें:'),
        Wrap(spacing: 4, children: [
          for (final key in GdSentenceTemplates.fields(widget.record))
            ActionChip(label: Text(DakRecord.fieldLabels[key] ??
                (key == 'letter_type' ? 'पत्र का प्रकार' : 'नाम एवं पता')),
              onPressed: _busy ? null : () {
                final current = _template.text;
                final next = '$current\n{$key}';
                if (next.length <= GdSentenceTemplates.maxTemplateLength) {
                  _template.text = next;
                  setState(() {});
                }
              }),
        ]),
        const Divider(),
        const Text('पूर्वावलोकन'),
        SelectableText(_preview()),
        if (_message.isNotEmpty) Text(_message),
      ],
    )),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('रद्द')),
      TextButton(onPressed: _busy ? null : () => _save(reset: true),
        child: const Text('मूल वाक्य')),
      FilledButton(onPressed: _busy ? null : _save, child: const Text('सुरक्षित करें')),
    ],
  );
}
