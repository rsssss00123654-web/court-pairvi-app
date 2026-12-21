import 'package:flutter/material.dart';

import '../models/dak_record.dart';
import '../utils/dak_person_edit.dart';
import '../utils/dak_person_identity.dart';

/// A large free-text box for one role. Source review can still write the
/// existing raw fields (for example, an OCR father/address correction).
/// Refresh the projection then; accepting a read-only projection never
/// rewrites the old stored fields.
class DakIdentityField extends StatefulWidget {
  const DakIdentityField({
    super.key,
    required this.category,
    required this.subject,
    required this.role,
    required this.label,
    required this.fields,
    required this.enabled,
    this.onLinkedSuggestion,
  });

  final DakCategory category;
  final String subject;
  final String role;
  final String label;
  final Map<String, TextEditingController> fields;
  final bool enabled;
  final VoidCallback? onLinkedSuggestion;

  @override
  State<DakIdentityField> createState() => _DakIdentityFieldState();
}

class _DakIdentityFieldState extends State<DakIdentityField> {
  late final TextEditingController _text;
  List<TextEditingController> _sources = const [];
  bool _editing = false;

  List<String> get _keys => [
    widget.role,
    ...widget.category
        .personComponentKeys(widget.subject)
        .where(
          (component) =>
              widget.category.personLegacyOwner(component, widget.subject) ==
              widget.role,
        ),
  ];

  DakRecord get _record => DakRecord(
    receivedDate: '',
    category: widget.category,
    fields: {
      'subject': widget.subject,
      for (final key in _keys) key: widget.fields[key]?.text ?? '',
    },
  );

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: _record.personIdentity(widget.role));
    _listen();
  }

  @override
  void didUpdateWidget(covariant DakIdentityField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category ||
        oldWidget.subject != widget.subject ||
        oldWidget.role != widget.role ||
        !identical(oldWidget.fields, widget.fields)) {
      _unlisten();
      _listen();
      _refresh();
    }
  }

  void _listen() {
    _sources = _keys
        .map((key) => widget.fields[key])
        .whereType<TextEditingController>()
        .toList();
    for (final source in _sources) {
      source.addListener(_refresh);
    }
  }

  void _unlisten() {
    for (final source in _sources) {
      source.removeListener(_refresh);
    }
  }

  void _refresh() {
    if (_editing) return;
    final next = _record.personIdentity(widget.role);
    if (next == _text.text) return;
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  void _change(String value) {
    final updates = DakPersonEdit.editIdentity(_record, widget.role, value);
    _editing = true;
    try {
      for (final entry in updates.entries) {
        final controller = widget.fields[entry.key];
        if (controller != null && controller.text != entry.value) {
          controller.text = entry.value;
        }
      }
    } finally {
      _editing = false;
    }
  }

  @override
  void dispose() {
    _unlisten();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    key: ValueKey('dak-field-${widget.role}'),
    controller: _text,
    enabled: widget.enabled,
    minLines: 3,
    maxLines: 8,
    keyboardType: TextInputType.multiline,
    onChanged: _change,
    validator: (_) =>
        (widget.fields[widget.role]?.text.trim().length ?? 0) >
            DakPersonIdentity.maxLength
        ? 'जानकारी बहुत लंबी है।'
        : null,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: 'नाम, पिता/पति का नाम और पूरा पता',
      helperText: 'जितना पता हो उतना लिखें। कई व्यक्ति हों तो हर व्यक्ति नई पंक्ति में।',
      helperMaxLines: 2,
      alignLabelWithHint: true,
      suffixIcon: widget.onLinkedSuggestion == null
          ? null
          : IconButton(
              onPressed: widget.enabled ? widget.onLinkedSuggestion : null,
              tooltip: 'जुड़े मुकदमे से सुझाव',
              icon: const Icon(Icons.list_alt),
            ),
    ),
  );
}
