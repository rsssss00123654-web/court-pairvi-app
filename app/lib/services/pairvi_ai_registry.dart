part of 'pairvi_ai.dart';

/// AI proposes only registered actions; the phone owns all execution.
enum PairviAiAction {
  caseDraft,
  register,
  calendar,
  reports,
  statistics,
  witnesses,
  pendingSummons,
  backup,
  addWitness,
  addHearing,
  search,
  dataCheck,
  today,
  missingPhones,
  unsupported,
}

/// The receiving form determines which fields can be proposed. No form values
/// or database records are included in a cloud request by selecting a context.
enum PairviAiForm { caseDraft, witness, hearing, task, witnessEvent, dak }

class PairviAiRegistry {
  static const identityFields = {'case_no', 'crime_no', 'year', 'cnr', 'thana'};
  static const formLabels = {
    PairviAiForm.caseDraft: 'केस',
    PairviAiForm.witness: 'साक्षी',
    PairviAiForm.hearing: 'सुनवाई / कार्यवाही',
    PairviAiForm.task: 'पैरवी कार्य',
    PairviAiForm.witnessEvent: 'साक्षी इतिहास',
    PairviAiForm.dak: 'डाक',
  };
  static const actionIds = <PairviAiAction, String>{
    PairviAiAction.caseDraft: 'case.create',
    PairviAiAction.register: 'register.open',
    PairviAiAction.calendar: 'calendar.open',
    PairviAiAction.reports: 'report.open',
    PairviAiAction.statistics: 'statistics.open',
    PairviAiAction.witnesses: 'witness.list',
    PairviAiAction.pendingSummons: 'summons.pending',
    PairviAiAction.backup: 'backup.open',
    PairviAiAction.addWitness: 'witness.add',
    PairviAiAction.addHearing: 'hearing.add',
    PairviAiAction.search: 'case.search',
    PairviAiAction.dataCheck: 'case.incomplete',
    PairviAiAction.today: 'hearing.today',
    PairviAiAction.missingPhones: 'witness.missing_phone',
  };
  static final actions = <PairviAiAction, String>{
    for (final entry in actionIds.entries)
      entry.key: AppActionRegistry.label(entry.value),
    PairviAiAction.unsupported: 'निर्देश समझ नहीं आया',
  };
  static final fields = <String, String>{
    for (final key in const <String>[
      'case_no',
      'crime_no',
      'year',
      'cnr',
      'thana',
      'sections',
      'parties',
      'court',
      'next_date',
      'officer',
      'chargesheet_date',
      'cognizance_date',
      'charge_date',
      'stage',
      'file_category',
      'chief_exam',
      'cross_exam',
      're_exam',
      'remaining_witnesses',
      'next_action',
      'remarks',
      'disposal_note',
      'summon_status',
      'custody_status',
      'disposal_status',
      'pending_since_date',
    ])
      key: AppFieldRegistry.label(key),
  };
  static final extraFields = <String, String>{
    ...DakRecord.fieldLabels,
    'dak_category': 'डाक श्रेणी',
    for (final key in const <String>[
      'hearing_date',
      'order_note',
      'task_title',
      'task_priority',
      'task_due_date',
      'event_date',
      'event_status',
      'event_reason',
      'event_witness_name',
      'event_kind',
    ])
      key: AppFieldRegistry.label(key),
  };
  static String label(String key) => fields[key] ?? extraFields[key] ?? key;
  static Set<String> editableFields(PairviAiForm form) => switch (form) {
    PairviAiForm.caseDraft => fields.keys.toSet(),
    PairviAiForm.witness => <String>{},
    PairviAiForm.hearing => {
      'hearing_date',
      'stage',
      'next_date',
      'order_note',
    },
    PairviAiForm.task => {'task_title', 'task_priority', 'task_due_date'},
    PairviAiForm.witnessEvent => {'event_date', 'event_status', 'event_reason'},
    PairviAiForm.dak => {'dak_category', ...DakRecord.fieldLabels.keys},
  };
  static Map<String, String> fieldsFor(PairviAiForm form) => {
    for (final key in {
      ...editableFields(form),
      if (form != PairviAiForm.task && form != PairviAiForm.dak)
        ...identityFields,
      if (form == PairviAiForm.witnessEvent) 'event_witness_name',
      if (form == PairviAiForm.witnessEvent) 'event_kind',
    })
      key: label(key),
  };
  static const priorityLabels = {
    'high': 'उच्च',
    'normal': 'सामान्य',
    'low': 'निम्न',
  };
  static Map<String, List<String>> get options => {
    'stage': AppConstants.stages,
    'file_category': AppConstants.fileCategories,
    'summon_status': AppConstants.caseSummonStatuses,
    'custody_status': AppConstants.custodyOptions,
    'disposal_status': AppConstants.disposalOptions,
    'task_priority': priorityLabels.keys.toList(),
    'event_status': WitnessEvent.statusLabels.keys.toList(),
    'event_kind': WitnessEvent.kindLabels.keys.toList(),
    'dak_category': DakCategory.values
        .map((category) => category.name)
        .toList(),
  };
  static String display(String key, String value) => switch (key) {
    'task_priority' => priorityLabels[value] ?? value,
    'event_status' => WitnessEvent.statusLabels[value] ?? value,
    'event_kind' => WitnessEvent.kindLabels[value] ?? value,
    'dak_category' =>
      DakCategory.values
              .where((category) => category.name == value)
              .firstOrNull
              ?.label ??
          value,
    _ => AppFieldRegistry.optionLabel(key, value),
  };
  static bool missing(String value) => const {
    '',
    'null',
    'unknown',
    'n/a',
    '-',
    '—',
    'अज्ञात',
    'उपलब्ध नहीं',
  }.contains(value.trim().toLowerCase());
  static String? normalize(
    String key,
    String raw, {
    PairviAiForm form = PairviAiForm.caseDraft,
  }) {
    final v = raw.trim();
    final limit = form == PairviAiForm.dak && DakRecord.personFieldKeys.contains(key)
        ? 2000 : 500;
    if (!fieldsFor(form).containsKey(key) || missing(v) || v.length > limit)
      return null;
    if ((key == 'task_title' || key == 'event_witness_name') && v.length > 120)
      return null;
    final allowed = options[key];
    if (allowed != null) {
      if (allowed.contains(v)) return v;
      final displayed = allowed
          .where(
            (option) =>
                AppFieldRegistry.optionLabel(key, option) == v ||
                display(key, option) == v,
          )
          .toList();
      if (displayed.length == 1) return displayed.single;
      // Unsupported document headings are retained in the existing Other
      // category rather than dropping the letter or inventing a category ID.
      if (form == PairviAiForm.dak && key == 'dak_category') {
        final categories = DakOcrParser.categoriesIn(v);
        return categories.length == 1 ? categories.single.name : 'other';
      }
      return null;
    }
    if (form == PairviAiForm.dak &&
        const {'case_no', 'crime_no', 'sections', 'court_name', 'next_date', 'witness_phone'}.contains(key)) {
      return DakOcrParser.normalizeField(key, v);
    }
    final d = PrintedOcrParser.digits(v);
    if (key == 'case_no' || key == 'crime_no') {
      return SmartParserCore.caseNumber(v);
    }
    if (key == 'year') {
      final y = int.tryParse(d);
      return y != null && y >= 1900 && y <= 2100 && d.length == 4 ? d : null;
    }
    if (key == 'cnr') {
      return SmartParserCore.cnr(v);
    }
    if (key.endsWith('_date')) {
      final date = SmartParserCore.isoDate(v, shortYear: key == 'next_date');
      final year = date == null ? null : int.tryParse(date.substring(0, 4));
      return year != null &&
              year >= (key == 'task_due_date' ? 2000 : 1900) &&
              year <= 2100
          ? date
          : null;
    }
    if ((key == 'court' || key == 'thana') && v.length > 120) return null;
    if (key == 'court' && v == 'अन्य (मैन्युअल लिखें)') return null;
    return v;
  }

  /// Categorical suggestions still need an explicit matching source phrase.
  static bool optionInEvidence(String key, String value, String evidence) {
    if (key == 'dak_category') {
      final categories = DakOcrParser.categoriesIn(evidence);
      if (value == DakCategory.other.name && categories.isEmpty) {
        return evidence.trim().isNotEmpty;
      }
      return categories.length == 1 && categories.single.name == value;
    }
    final aliases = <String>{
      value,
      display(key, value),
      AppFieldRegistry.optionLabel(key, value),
    };
    if (key == 'task_priority' && value == 'low') aliases.add('कम');
    return aliases.any(
      (alias) => RegExp(
        '(^|[\\s:：,;()।])${RegExp.escape(alias)}(?=\$|[\\s:：,;()।.!?])',
        caseSensitive: false,
      ).hasMatch(evidence),
    );
  }

  static bool relationshipInEvidence(String relationship, String evidence) {
    final aliases = <String>{relationship};
    // These aliases describe the same explicit relation from opposite sides.
    if (const {'पिता', 'पुत्र', 'पुत्री'}.contains(relationship))
      aliases.addAll({'पिता', 'पुत्र', 'पुत्री', 's/o', 'd/o'});
    if (const {'पति', 'पत्नी'}.contains(relationship))
      aliases.addAll({'पति', 'पत्नी', 'w/o'});
    return aliases.any(
      (v) => RegExp(
        '(^|[\\s:：,;()।])${RegExp.escape(v)}(?=\$|[\\s:：,;()।])',
        caseSensitive: false,
      ).hasMatch(evidence),
    );
  }
}
