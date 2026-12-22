part of 'pairvi_ai.dart';

/// No cloud calls: local navigation, search and explicit labelled form text.
class PairviLocalCommands {
  static PairviAiPlan? interpret(
    String instruction, {
    bool caseOnly = false,
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
  }) {
    final text = instruction.trim();
    if (text.isEmpty) return null;
    if (form == PairviAiForm.dak) {
      final letters = DakOcrParser.splitLetters(text);
      if (letters.length > 20) return null;
      final cases = <PairviAiCase>[];
      for (final letter in letters) {
        final parsed = DakOcrParser.parse(letter, page: 0, typed: true);
        if (parsed.needsCategoryReview || parsed.requiresDocumentSplit) return null;
        final fields = <PairviAiValue>[
          PairviAiValue(
            'dak_category',
            parsed.category!.name,
            letter
                .split(RegExp(r'[\r\n]+'))
                .firstWhere(
                  (line) => DakOcrParser.categoriesIn(line).contains(parsed.category),
                  orElse: () => letter,
                ),
            0,
          ),
          for (final entry in parsed.fields.entries)
            PairviAiValue(entry.key, entry.value, parsed.evidence[entry.key]!, 0),
        ];
        cases.add(PairviAiCase(fields, const []));
      }
      return PairviAiPlan(
        PairviAiAction.caseDraft,
        cases: List.unmodifiable(cases),
      );
    }
    if (!caseOnly && form == PairviAiForm.caseDraft) {
      final search = RegExp(
        r'^(?:खोजें|खोजो|ढूँढो|search)\s*[:：]?\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(text);
      if (search != null && search.group(1)!.length <= 120) {
        return PairviAiPlan(
          PairviAiAction.search,
          query: search.group(1)!.trim(),
        );
      }
      final registered = AppActionRegistry.matchCommand(text);
      if (registered != null) {
        final matches = PairviAiAction.values.where(
          (value) => value.name == registered.aiActionName,
        );
        if (matches.isNotEmpty) {
          final action = matches.first;
          return action == PairviAiAction.caseDraft
              ? const PairviAiPlan(
                  PairviAiAction.caseDraft,
                  cases: [PairviAiCase([], [])],
                )
              : PairviAiPlan(action);
        }
      }
    }
    final parsed = PrintedOcrParser.parse(text);
    if (['case_no', 'crime_no', 'year', 'cnr', 'thana'].any(parsed.hasConflict))
      return null;
    final fields = <PairviAiValue>[];
    final people = <PairviAiPerson>[];
    final seen = <String>{};
    for (final c in parsed.candidates) {
      if (c.superseded || c.alternative) continue;
      if (c.isPerson) {
        if (form != PairviAiForm.caseDraft &&
            !(form == PairviAiForm.witness && c.key == 'witness'))
          continue;
        if (!seen.add(
          'person|${c.key}|${PairviAiCase.compact('${c.value}|${c.identity?.reviewText}|${c.phone}|${c.pno}')}',
        ))
          continue;
        final details = c.identity;
        final values = <String, String?>{
          'relationship': details?.relationship,
          'relative_name': details?.relativeName,
          'residence': details?.residence,
          'person_police_station': details?.policeStation,
          'person_district': details?.district,
          'phone': c.phone,
          'role': c.role,
          'pno': c.pno,
        };
        people.add(
          PairviAiPerson(c.key, PairviAiValue('name', c.value, c.rawLine, 0), [
            for (final entry in values.entries)
              if (entry.value != null && entry.value!.trim().isNotEmpty)
                PairviAiValue(entry.key, entry.value!, c.rawLine, 0),
          ]),
        );
      } else if (!parsed.hasConflict(c.key) && seen.add(c.key)) {
        final value = PairviAiRegistry.normalize(c.key, c.value, form: form);
        if (value != null)
          fields.add(PairviAiValue(c.key, value, c.rawLine, 0));
      }
    }
    if (form != PairviAiForm.caseDraft && form != PairviAiForm.witness) {
      fields.addAll(_labelledFields(text, form));
    }
    final grouped = <String, List<PairviAiValue>>{};
    for (final field in fields) {
      grouped.putIfAbsent(field.key, () => []).add(field);
    }
    final unambiguous = [
      for (final group in grouped.values)
        if (group.map((f) => f.value).toSet().length == 1) group.first,
    ];
    if (grouped.entries.any(
      (e) =>
          PairviAiRegistry.identityFields.contains(e.key) &&
          e.value.map((v) => v.value).toSet().length > 1,
    ))
      return null;
    if (eventKind != null &&
        unambiguous.any((f) => f.key == 'event_kind' && f.value != eventKind))
      return null;
    if (unambiguous.isEmpty && people.isEmpty) return null;
    return PairviAiPlan(
      PairviAiAction.caseDraft,
      cases: [PairviAiCase(unambiguous, people)],
    );
  }

  static List<PairviAiValue> _labelledFields(String text, PairviAiForm form) {
    const aliases = {
      'कार्य': 'task_title',
      'कार्य का शीर्षक': 'task_title',
      'task': 'task_title',
      'प्राथमिकता': 'task_priority',
      'priority': 'task_priority',
      'कार्य की नियत तारीख': 'task_due_date',
      'नियत तारीख': 'task_due_date',
      'due date': 'task_due_date',
      'सुनवाई की तारीख': 'hearing_date',
      'सुनवाई दिनांक': 'hearing_date',
      'hearing date': 'hearing_date',
      'कार्यवाही विवरण': 'order_note',
      'order note': 'order_note',
      'अगली तारीख': 'next_date',
      'next date': 'next_date',
      'स्टेज': 'stage',
      'स्थिति': 'event_status',
      'status': 'event_status',
      'कारण': 'event_reason',
      'टिप्पणी': 'event_reason',
      'reason': 'event_reason',
      'विवरण की तारीख': 'event_date',
      'event date': 'event_date',
      'संबंधित साक्षी': 'event_witness_name',
      'witness name': 'event_witness_name',
      'विवरण का प्रकार': 'event_kind',
      'event kind': 'event_kind',
    };
    final fields = <PairviAiValue>[];
    final displayedLabels = {
      for (final field in AppFieldRegistry.all)
        field.label.toLowerCase(): field.id,
    };
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final match = RegExp(r'^\s*([^:：]+)\s*[:：]\s*(.+?)\s*$').firstMatch(line);
      if (match == null) continue;
      final label = match.group(1)!.trim().toLowerCase();
      final key = aliases[label] ?? displayedLabels[label] ?? label;
      var raw = match.group(2)!.trim();
      if (key == 'task_priority') {
        raw =
            PairviAiRegistry.priorityLabels.entries
                .where((e) => e.value == raw || e.key == raw.toLowerCase())
                .firstOrNull
                ?.key ??
            raw;
        if (raw == 'कम') raw = 'low';
      } else if (key == 'event_status') {
        raw =
            WitnessEvent.statusLabels.entries
                .where((e) => e.value == raw || e.key == raw.toLowerCase())
                .firstOrNull
                ?.key ??
            raw;
      } else if (key == 'event_kind') {
        raw =
            WitnessEvent.kindLabels.entries
                .where((e) => e.value == raw || e.key == raw.toLowerCase())
                .firstOrNull
                ?.key ??
            raw;
      }
      final value = PairviAiRegistry.normalize(key, raw, form: form);
      if (value != null) fields.add(PairviAiValue(key, value, line.trim(), 0));
    }
    return fields;
  }
}
