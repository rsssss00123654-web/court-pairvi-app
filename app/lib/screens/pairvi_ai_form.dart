import 'package:flutter/material.dart';

import '../models/person_details.dart';
import '../services/pairvi_ai.dart';
import '../services/pairvi_ai_context.dart';
import '../services/pairvi_ai_form_policy.dart';
import '../services/unified_ocr.dart';
import '../services/ocr_ai_evidence.dart';
import '../utils/legal_alias_parser.dart';
import 'pairvi_ai_screen.dart';

/// Review-only bridge. The receiving form retains responsibility for Save and
/// its database transaction. Current values identify the form and its empty
/// fields locally, and are never inserted into the request text.
Future<PairviAiSelection?> requestPairviFormDraft(
  BuildContext context, {
  required PairviAiForm form,
  required Map<String, String> currentValues,
  Map<String, String> caseIdentity = const {},
  String? witnessName,
  String? eventKind,
  Set<String>? allowedFields,
  Set<String>? allowedEventStatuses,
  List<PairviAiAttachment> initialAttachments = const [],
  String initialInstruction = '',
  bool preferAiReview = false,
  UnifiedOcrMode? ocrMode,
  OcrAiEvidence? ocrEvidence,
  bool sendInitialInstruction = false,
}) async {
  final attachments = List<PairviAiAttachment>.unmodifiable(initialAttachments);
  final editable = PairviAiRegistry.editableFields(form)
      .intersection(allowedFields ?? PairviAiRegistry.editableFields(form));
  final result = await Navigator.of(context).push<PairviAiScreenResult>(
    MaterialPageRoute(
      builder: (_) => PairviAiScreen(
        caseOnly: true,
        initialAttachments: attachments,
        initialInstruction: initialInstruction,
        preferAiReview: preferAiReview,
        initialOcrMode: ocrMode,
        initialOcrEvidence: ocrEvidence,
        sendInitialInstruction: sendInitialInstruction,
        form: form,
        allowedFields: editable,
        personKind: form == PairviAiForm.witness ? 'witness' : null,
        eventKind: eventKind,
        aiContext: PairviAiContext(
          form: form,
          currentValues: currentValues,
          caseIdentity: caseIdentity,
          witnessName: witnessName,
          eventKind: eventKind,
          allowedFields: editable,
        ),
      ),
    ),
  );
  if (!context.mounted || result?.selection == null) return null;
  final proposal = result!.selection!;
  late final PairviAiCase selected;
  try {
    selected = PairviAiFormPolicy.validate(
      original: proposal.original,
      selected: proposal.selected,
      form: form,
      caseIdentity: caseIdentity,
      witnessName: witnessName,
      eventKind: eventKind,
      allowedFields: editable,
      allowedEventStatuses: allowedEventStatuses,
    );
  } on PairviAiException catch (error) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error.message)));
    return null;
  }
  if (selected.fields.isEmpty && selected.people.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('इस फॉर्म में भरने योग्य जानकारी नहीं चुनी गई।'),
      ),
    );
    return null;
  }
  final changes = <String, String>{
    for (final field in selected.fields) field.key: field.value,
  };
  if (selected.people.isNotEmpty) {
    final person = selected.people.single;
    final details = PersonDetails.fromMap({
      for (final field in person.details) field.key: field.value,
    });
    final pno = person.value('pno');
    changes['name'] = details.combined(
      LegalAliasParser.withPno(person.name.value, pno.isEmpty ? null : pno),
    );
    // A newly selected person replaces the whole draft identity; never attach
    // another person's old phone or role to it when those values are missing.
    changes['phone'] = person.value('phone');
    changes['role'] = person.value('role');
  }
  var checked = false;
  final needsIdentityConfirmation =
      caseIdentity.values.any((v) => v.isNotEmpty) || witnessName != null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: const Text('AI बदलाव की अंतिम पुष्टि'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${PairviAiRegistry.formLabels[form]} फॉर्म में भरने से पहले पुराने और नए मान मिलाएँ।',
                ),
                const Text(
                  'यह अभी सुरक्षित नहीं होगा। फॉर्म में जाँचकर सुरक्षित करें।',
                ),
                if (witnessName != null) Text('खुला साक्षी: $witnessName'),
                if (eventKind != null)
                  Text(
                    'विवरण का प्रकार: ${PairviAiRegistry.display('event_kind', eventKind)}',
                  ),
                for (final entry in caseIdentity.entries.where(
                  (e) => e.value.isNotEmpty,
                ))
                  Text('${PairviAiRegistry.label(entry.key)}: ${entry.value}'),
                for (final entry in changes.entries)
                  ListTile(
                    dense: true,
                    title: Text(
                      const {
                            'name': 'साक्षी का नाम, पिता / संबंधी और पता',
                            'phone': 'मोबाइल',
                            'role': 'साक्षी की भूमिका',
                          }[entry.key] ??
                          PairviAiRegistry.label(entry.key),
                    ),
                    subtitle: Text(
                      '${_display(entry.key, currentValues[entry.key] ?? '')} → ${_display(entry.key, entry.value)}',
                    ),
                  ),
                if (needsIdentityConfirmation)
                  CheckboxListTile(
                    key: const ValueKey('pairvi-ai-identity-confirm'),
                    value: checked,
                    onChanged: (value) => update(() => checked = value == true),
                    title: const Text(
                      'मैंने मूल स्रोत जाँच लिया है; यह जानकारी इसी खुले मुकदमे / साक्षी की है।',
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द'),
          ),
          FilledButton(
            key: const ValueKey('pairvi-ai-form-confirm'),
            onPressed: needsIdentityConfirmation && !checked
                ? null
                : () => Navigator.pop(ctx, true),
            child: const Text('फॉर्म में भरें'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || confirmed != true) return null;
  return PairviAiSelection(
    proposal.original,
    selected,
    cloud: proposal.cloud,
    sourceLabels: proposal.sourceLabels,
  );
}

String _display(String key, String value) =>
    value.isEmpty ? 'खाली' : PairviAiRegistry.display(key, value);
