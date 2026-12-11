import 'package:flutter/material.dart';

import '../models/case_model.dart';
import '../models/person_details.dart';
import '../services/pairvi_ai.dart';
import '../utils/constants.dart';
import '../utils/legal_alias_parser.dart';
import '../utils/printed_ocr_parser.dart';
import 'pairvi_ai_form.dart';

class CaseWitnessEditorDialog extends StatefulWidget {
  const CaseWitnessEditorDialog({super.key, required this.caseItem});
  final CaseModel caseItem;

  @override
  State<CaseWitnessEditorDialog> createState() =>
      _CaseWitnessEditorDialogState();
}

class _CaseWitnessEditorDialogState extends State<CaseWitnessEditorDialog> {
  final _name = TextEditingController(),
      _phone = TextEditingController(),
      _role = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  String _status = AppConstants.summonStatuses.first;
  bool _aiBusy = false;
  bool get _readOnly =>
      widget.caseItem.archivedAtUtc != null ||
      widget.caseItem.deletedAtUtc != null ||
      widget.caseItem.id == null;

  Future<void> _fillWithAi() async {
    if (_aiBusy || _readOnly) return;
    setState(() => _aiBusy = true);
    try {
      final item = widget.caseItem;
      final result = await requestPairviFormDraft(
        context,
        form: PairviAiForm.witness,
        currentValues: {
          'name': _name.text,
          'phone': _phone.text,
          'role': _role.text,
        },
        caseIdentity: {
          'case_no': item.mukadmaNo,
          'crime_no': item.crimeNo,
          'year': item.year > 0 ? '${item.year}' : '',
          'cnr': item.cnrNo,
          'thana': item.thana,
        },
      );
      if (!mounted || result == null || _readOnly) return;
      final person = result.selected.people.single;
      final details = PersonDetails.fromMap({
        for (final d in person.details) d.key: d.value,
      });
      final pno = person.value('pno');
      setState(() {
        _name.text = details.combined(
          LegalAliasParser.withPno(person.name.value, pno.isEmpty ? null : pno),
        );
        _phone.text = person.value('phone');
        _role.text = person.value('role');
      });
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  static String _mobile(String value) =>
      PrintedOcrParser.digits(value).replaceAll(RegExp(r'[\s-]'), '');

  void _save() {
    if (_aiBusy || _readOnly || !_formKey.currentState!.validate()) return;
    final text = _name.text.trim();
    final identity = LegalAliasParser.parse(LegalAliasParser.withoutPno(text));
    final details = PersonDetails(
      relationship: identity?.relationship ?? '',
      relativeName: identity?.relativeName ?? '',
      residence: identity?.residence ?? '',
      policeStation: identity?.policeStation ?? '',
      district: identity?.district ?? '',
    );
    Navigator.pop(
      context,
      WitnessItem(
        caseId: widget.caseItem.id!,
        name: identity == null
            ? text
            : LegalAliasParser.withPno(
                identity.name,
                LegalAliasParser.pno(text),
              ),
        role: _role.text.trim(),
        phone: _mobile(_phone.text),
        details: details,
        summonStatus: _status,
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _role.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('नया गवाह / समन जोड़ें'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('witness-ai-fill'),
                onPressed: _aiBusy || _readOnly ? null : _fillWithAi,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('AI से भरें'),
              ),
              if (_aiBusy) const LinearProgressIndicator(),
              TextFormField(
                key: const ValueKey('witness-identity'),
                controller: _name,
                enabled: !_aiBusy && !_readOnly,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'साक्षी का नाम, पिता / संबंधी और पता *',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'साक्षी का नाम लिखें।'
                    : value.trim().length > 500
                    ? 'पहचान 500 अक्षरों तक रखें।'
                    : null,
              ),
              TextFormField(
                key: const ValueKey('witness-phone'),
                controller: _phone,
                enabled: !_aiBusy && !_readOnly,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'मोबाइल नंबर'),
                validator: (value) =>
                    value != null &&
                        value.trim().isNotEmpty &&
                        !RegExp(r'^[6-9]\d{9}$').hasMatch(_mobile(value))
                    ? '10 अंकों का मान्य मोबाइल लिखें या खाली छोड़ें।'
                    : null,
              ),
              TextFormField(
                controller: _role,
                enabled: !_aiBusy && !_readOnly,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'साक्षी की भूमिका / क्रम (यदि उपलब्ध हो)',
                ),
              ),
              DropdownButtonFormField<String>(
                value: _status,
                decoration: const InputDecoration(
                  labelText: 'समन / वारंट स्थिति',
                ),
                items: AppConstants.summonStatuses
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: _aiBusy || _readOnly
                    ? null
                    : (s) => setState(() => _status = s ?? _status),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _aiBusy ? null : () => Navigator.pop(context),
        child: const Text('रद्द'),
      ),
      FilledButton(
        key: const ValueKey('witness-save'),
        onPressed: _aiBusy || _readOnly ? null : _save,
        child: const Text('सुरक्षित करें'),
      ),
    ],
  );
}
