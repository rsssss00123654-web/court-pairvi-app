import 'package:flutter/material.dart';
import '../models/dak_record.dart';
import '../utils/dak_person_edit.dart';

class DakPersonEditor extends StatefulWidget {
  const DakPersonEditor({super.key, required this.category, required this.fields});
  final DakCategory category;
  final Map<String, String> fields;
  @override
  State<DakPersonEditor> createState() => _DakPersonEditorState();
}

class _DakPersonEditorState extends State<DakPersonEditor> {
  late final TextEditingController _text;
  String? _error;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: DakPersonEdit.format(widget.category, widget.fields));
  }
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }
  void _apply() {
    try {
      Navigator.pop(context, DakPersonEdit.parse(widget.category, _text.text, subject: widget.fields['subject'] ?? ''));
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('नाम एवं पता बदलें'),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('भूमिका के आगे नाम-पता लिखें। एक भूमिका में कई पंक्तियाँ रख सकते हैं। खाली लेबल वही जानकारी हटाएगा; हटाए गए लेबल का पुराना मान रहेगा।'),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('dak-person-editor-text'),
            controller: _text,
            minLines: 5,
            maxLines: 12,
            maxLength: 24000,
            decoration: InputDecoration(labelText: 'नाम एवं पता',
              alignLabelWithHint: true, errorText: _error, errorMaxLines: 4),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('रद्द')),
      FilledButton(onPressed: _apply, child: const Text('फॉर्म में भरें')),
    ],
  );
}
