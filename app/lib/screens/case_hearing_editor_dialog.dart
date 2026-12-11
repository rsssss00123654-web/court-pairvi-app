import 'package:flutter/material.dart';

import '../models/case_model.dart';
import '../services/pairvi_ai.dart';
import '../ui/app_choices.dart';
import '../ui/app_fields.dart';
import '../ui/app_actions.dart';
import '../utils/constants.dart';
import 'pairvi_ai_form.dart';

/// Collects a draft only. The case screen saves the history and next date in
/// its existing transaction after the operator presses Save.
class CaseHearingEditorDialog extends StatefulWidget {
  const CaseHearingEditorDialog({super.key, required this.caseItem});
  final CaseModel caseItem;

  @override
  State<CaseHearingEditorDialog> createState() =>
      _CaseHearingEditorDialogState();
}

class _CaseHearingEditorDialogState extends State<CaseHearingEditorDialog> {
  final _note = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  late String _stage;
  late DateTime _hearingDate, _nextDate;
  bool _aiBusy = false;

  @override
  void initState() {
    super.initState();
    _stage = AppConstants.stages.contains(widget.caseItem.caseStage)
        ? widget.caseItem.caseStage
        : AppConstants.stages.first;
    _hearingDate = DateUtils.dateOnly(DateTime.now());
    _nextDate = DateTime.tryParse(widget.caseItem.nextDate) ?? _hearingDate;
  }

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
        form: PairviAiForm.hearing,
        currentValues: {
          'hearing_date': AppConstants.toYmd(_hearingDate),
          'next_date': AppConstants.toYmd(_nextDate),
          'stage': _stage,
          'order_note': _note.text,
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
      setState(() {
        for (final field in result.selected.fields) {
          switch (field.key) {
            case 'hearing_date':
              _hearingDate = DateTime.parse(field.value);
              break;
            case 'next_date':
              _nextDate = DateTime.parse(field.value);
              break;
            case 'stage':
              _stage = field.value;
              break;
            case 'order_note':
              _note.text = field.value;
              break;
          }
        }
      });
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  Future<void> _pickDate(bool next) async {
    if (_aiBusy || _readOnly) return;
    final value = next ? _nextDate : _hearingDate;
    final first = DateTime(1900), last = DateTime(2100, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: value.isBefore(first)
          ? first
          : value.isAfter(last)
          ? last
          : value,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null && mounted)
      setState(() {
        if (next) {
          _nextDate = picked;
        } else {
          _hearingDate = picked;
        }
      });
  }

  void _save() {
    if (_aiBusy || _readOnly || !_formKey.currentState!.validate()) return;
    if (_nextDate.isBefore(_hearingDate)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'अगली पेशी सुनवाई की तारीख से पहले नहीं हो सकती। तारीखें जाँचें।',
          ),
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      HearingHistoryItem(
        caseId: widget.caseItem.id!,
        hearingDate: AppConstants.toYmd(_hearingDate),
        stage: _stage,
        orderNote: _note.text.trim(),
        nextDate: AppConstants.toYmd(_nextDate),
      ),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(AppActionRegistry.label('hearing.add')),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('hearing-ai-fill'),
                onPressed: _aiBusy || _readOnly ? null : _fillWithAi,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('AI से भरें'),
              ),
              if (_aiBusy) const LinearProgressIndicator(),
              AppChoiceGroup<String>(
                id: 'hearing.stage',
                label: AppFieldRegistry.label('stage'),
                value: _stage,
                options: AppConstants.stages
                    .map(
                      (s) => AppChoiceOption(
                        value: s,
                        label: AppFieldRegistry.optionLabel('stage', s),
                      ),
                    )
                    .toList(),
                helperText: 'एक स्थिति चुनें। गवाही का विवरण नीचे लिखें।',
                onChanged: _aiBusy || _readOnly
                    ? null
                    : (s) => setState(() => _stage = s ?? _stage),
              ),
              OutlinedButton.icon(
                key: const ValueKey('hearing.date'),
                onPressed: _aiBusy || _readOnly ? null : () => _pickDate(false),
                icon: const Icon(Icons.event),
                label: Text(
                  'सुनवाई की तारीख: ${AppConstants.formatDisplayDate(AppConstants.toYmd(_hearingDate))}',
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('hearing.next_date'),
                onPressed: _aiBusy || _readOnly ? null : () => _pickDate(true),
                icon: const Icon(Icons.calendar_today),
                label: Text(
                  'अगली पेशी: ${AppConstants.formatDisplayDate(AppConstants.toYmd(_nextDate))}',
                ),
              ),
              TextFormField(
                key: const ValueKey('hearing-note'),
                controller: _note,
                enabled: !_aiBusy && !_readOnly,
                minLines: 2,
                maxLines: 5,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: 'आज क्या हुआ? *',
                  hintText: 'न्यायालय की कार्यवाही लिखें',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'कार्यवाही विवरण लिखें।'
                    : null,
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
        key: const ValueKey('hearing-save'),
        onPressed: _aiBusy || _readOnly ? null : _save,
        child: const Text('सुरक्षित करें'),
      ),
    ],
  );
}
