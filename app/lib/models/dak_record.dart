import 'dart:convert';

import '../utils/dak_person_identity.dart';
import '../utils/smart_parser_core.dart';

/// Stable IDs are persisted; Hindi labels may change independently.
enum DakCategory {
  surrenderApplication,
  surrenderNotice,
  highCourt,
  mediation,
  suretyVerification,
  witnessSummons,
  anticipatoryBail,
  application1734,
  vehicleRelease,
  other;

  String get label => switch (this) {
    surrenderApplication => 'प्रार्थना पत्र आत्मसमर्पण / आत्मसमर्पण',
    surrenderNotice => 'सूचना आत्मसमर्पण / आत्मसमर्पण सूचना',
    highCourt => 'उच्च न्यायालय से संबंधित',
    mediation => 'मध्यस्थता केन्द्र के नोटिस',
    suretyVerification => 'जमानतदार सत्यापन',
    witnessSummons => 'साक्षी सम्मन',
    anticipatoryBail => 'अग्रिम जमानत',
    application1734 => 'धारा 173(4) प्रार्थना पत्र',
    vehicleRelease => 'वाहन रिलीज आदेश',
    other => 'अन्य डाक',
  };

  List<String> get fieldKeys => switch (this) {
    surrenderApplication => const [
      'crime_no',
      'sections',
      'applicant_name',
      'court_name',
      'next_date',
    ],
    surrenderNotice => const [
      'accused_name',
      'surety_name',
      'crime_no',
      'sections',
      'applicant_name',
      'court_name',
      'next_date',
    ],
    highCourt => const ['court_name', 'appeal_no', 'parties', 'opponent_name', 'next_date'],
    mediation => const [
      'court_name',
      'recipient_name',
      'father_name',
      'address',
      'next_date',
    ],
    suretyVerification => const [
      'address',
      'crime_no',
      'sections',
      'court_name',
      'accused_name',
      'surety_name',
      'next_date',
    ],
    witnessSummons => const [
      'accused_name',
      'surety_name',
      'court_name',
      'case_no',
      'crime_no',
      'sections',
      'parties',
      'recipient_name',
      'father_name',
      'address',
      'witness_phone',
      'next_date',
    ],
    anticipatoryBail => const [
      'crime_no',
      'sections',
      'court_name',
      'applicant_name',
      'next_date',
    ],
    application1734 => const [
      'court_name',
      'applicant_name',
      'father_name',
      'address',
      'opponent_name',
      'opponent_address',
      'next_date',
    ],
    vehicleRelease => const [
      'subject',
      'court_name',
      'case_no',
      'crime_no',
      'sections',
      'vehicle_no',
      'applicant_name',
      'document_details',
      'next_date',
    ],
    other => const ['subject', 'court_name', 'recipient_name', 'next_date'],
  };

  /// Minimal capture allowlist. Do not discard historical/manual fields from
  /// the storage schema when restricting new OCR/AI proposals.
  List<String> get ocrFieldKeys => switch (this) {
    suretyVerification => fieldKeys.where((key) => key != 'address').toList(),
    witnessSummons => fieldKeys.where((key) => key != 'surety_name').toList(),
    _ => fieldKeys,
  };

  /// Same legacy category ID; expose only the logical keys relevant to an
  /// explicitly recognised Musanna subject. Generic Other keeps its old form.
  List<String> fieldsForSubject(String subject) {
    if (this != other) return fieldKeys;
    final type = DakRecord.letterSubjectType(subject);
    return switch (type) {
      DakRecord.vehicleOrderType || DakRecord.vehicleApplicationType ||
      DakRecord.vehicleUnspecifiedType => DakCategory.vehicleRelease.fieldKeys,
      DakRecord.mobileApplicationType => const [
        'subject', 'court_name', 'case_no', 'crime_no', 'sections',
        'applicant_name', 'address', 'recipient_name', 'document_details', 'next_date',
      ],
      DakRecord.decisionType || DakRecord.progressType => const [
        'subject', 'court_name', 'case_no', 'crime_no', 'sections',
        'parties', 'accused_name', 'recipient_name', 'document_details', 'next_date',
      ],
      DakRecord.nbwType || DakRecord.bwType || DakRecord.arrestType ||
      DakRecord.accusedSummonsType => const [
        'subject', 'court_name', 'case_no', 'crime_no', 'sections', 'accused_name', 'address', 'next_date',
      ],
      DakRecord.plaintiffNoticeType || DakRecord.processFeeType || DakRecord.deathReportType => const [
        'subject', 'court_name', 'case_no', 'crime_no', 'sections', 'recipient_name', 'address', 'document_details', 'next_date',
      ],
      _ => fieldKeys,
    };
  }

  /// Storage/AI registry may recognise more keys than a single display form.
  /// Keep already stored data when a user changes a subject, but do not
  /// extract or display inactive roles as new facts.
  Set<String> get storageFieldKeys => {
    ...fieldKeys,
    if (this == other)
      for (final type in [...DakRecord.knownOtherTypes, ...DakRecord.vehicleTypes])
        ...fieldsForSubject(type),
  };

  /// Labels for the visible combined identities; persisted keys do not move.
  Map<String, String> personIdentityLabels([String subject = '']) => switch (this) {
    witnessSummons => const {'recipient_name': 'साक्षी का नाम एवं पता', 'accused_name': 'अभियुक्त का नाम', 'surety_name': 'जमानतदार का नाम'},
    mediation => const {'recipient_name': 'संबंधित व्यक्ति'},
    surrenderApplication || anticipatoryBail => const {'applicant_name': 'आवेदक'},
    surrenderNotice => const {'accused_name': 'अभियुक्त', 'surety_name': 'जमानतदार', 'applicant_name': 'आवेदक'},
    suretyVerification => const {'accused_name': 'अभियुक्त', 'surety_name': 'जमानतदार'},
    application1734 => const {'applicant_name': 'आवेदक', 'opponent_name': 'विपक्षीगण'},
    highCourt => const {'opponent_name': 'विपक्षी'},
    vehicleRelease => DakRecord.letterSubjectType(subject) == DakRecord.vehicleApplicationType
        ? const {'applicant_name': 'आवेदक'}
        : const {'applicant_name': 'आवेदक/जमानतदार'},
    other => switch (DakRecord.letterSubjectType(subject)) {
      DakRecord.vehicleApplicationType || DakRecord.mobileApplicationType =>
        const {'applicant_name': 'आवेदक'},
      DakRecord.vehicleOrderType || DakRecord.vehicleUnspecifiedType =>
        const {'applicant_name': 'आवेदक/जमानतदार'},
      DakRecord.decisionType || DakRecord.nbwType || DakRecord.bwType ||
      DakRecord.arrestType || DakRecord.accusedSummonsType =>
        const {'accused_name': 'अभियुक्त'},
      DakRecord.plaintiffNoticeType => const {'recipient_name': 'वादी'},
      DakRecord.progressType || DakRecord.deathReportType =>
        const {'recipient_name': 'संबंधित व्यक्ति'},
      _ => const {'recipient_name': 'प्राप्तकर्ता'},
    },
  };

  /// A legacy component can be projected only when the category establishes
  /// its owner. An old bail-verification address can belong to either role.
  String? personLegacyOwner(String component, [String subject = '']) {
    if (component == 'opponent_address') {
      return this == application1734 ? 'opponent_name' : null;
    }
    if (component != 'father_name' && component != 'address') return null;
    if (this == suretyVerification || this == surrenderNotice || this == highCourt) {
      return null;
    }
    if (this == application1734) return 'applicant_name';
    if (this == witnessSummons || this == mediation) return 'recipient_name';
    final roles = personIdentityLabels(subject);
    return roles.length == 1 ? roles.keys.single : null;
  }

  List<String> personComponentKeys([String subject = '']) => [
    for (final key in const ['father_name', 'address', 'opponent_address'])
      if (personLegacyOwner(key, subject) != null) key,
  ];

  Map<String, String> get defaultFields =>
      this == mediation ? const {'court_name': 'ADR'} : const {};
}

enum DakStatus {
  received,
  pending,
  actionCompleted,
  disposed;

  String get label => switch (this) {
    received => 'प्राप्त',
    pending => 'लंबित',
    actionCompleted => 'कार्रवाई पूर्ण',
    disposed => 'निस्तारित',
  };

  bool get isOpen => this == received || this == pending;
}

/// A correspondence record is independent of a case; linking never copies or
/// silently changes case/hearing data. Documents belong to this record.
class DakRecord {
  const DakRecord({
    this.id,
    this.serialNumber = '',
    required this.receivedDate,
    this.category = DakCategory.other,
    this.status = DakStatus.received,
    this.fields = const {},
    this.dueDate = '',
    this.caseId,
    this.notes = '',
    this.informationText = '',
    this.sourceText = '',
    this.reminderAtUtc,
    this.createdAt = '',
    this.updatedAt = '',
  });

  static const fieldLabels = <String, String>{
    'crime_no': 'अपराध संख्या',
    'sections': 'धारा',
    'applicant_name': 'आवेदक का नाम',
    'court_name': 'न्यायालय का नाम',
    'next_date': 'तारीख पेशी / अग्रिम तिथि',
    'appeal_no': 'अपील नंबर',
    'parties': 'वादी बनाम',
    'opponent_name': 'विपक्षी का नाम',
    'opponent_address': 'विपक्षी का पता',
    'recipient_name': 'प्राप्तकर्ता / साक्षी का नाम',
    'father_name': 'पिता का नाम',
    'witness_phone': 'मोबाइल नंबर',
    'address': 'पता',
    'case_no': 'मुकदमा संख्या',
    'accused_name': 'अभियुक्त का नाम',
    'surety_name': 'जमानतदार का नाम',
    'vehicle_no': 'वाहन संख्या',
    'subject': 'विषय',
    'document_details': 'पत्र का अन्य विवरण',
  };
  static const maxInformationLength = 20000;
  static const maxSourceTextLength = 200000;
  static const maxEncodedFieldsLength = 40000;

  final int? id;
  final String serialNumber;
  final String receivedDate;
  final DakCategory category;
  final DakStatus status;
  final Map<String, String> fields;
  final String dueDate;
  final int? caseId;
  final String notes;

  /// Canonical user-reviewed सूचना. Whitespace and paragraphs are preserved.
  final String informationText;

  /// Original intake text remains intact even when the editable GD सूचना is
  /// shorter or a completed draft group is later removed.
  final String sourceText;
  final DateTime? reminderAtUtc;
  final String createdAt;
  final String updatedAt;

  String get title {
    for (final key in const [
      'subject',
      'applicant_name',
      'recipient_name',
      'parties',
      'accused_name',
      'vehicle_no',
      'surety_name',
      'appeal_no',
      'case_no',
      'crime_no',
    ]) {
      final text = value(key).trim();
      if (text.isNotEmpty) return text;
    }
    return letterTypeLabel;
  }

  /// Previous development builds briefly allowed these keys on 173(4).
  /// Preserve their stored values for backup compatibility, but never display,
  /// suggest or extract them as current form fields.
  static const retired1734Fields = {'case_no', 'crime_no', 'sections'};

  List<String> get activeFieldKeys =>
      category.fieldsForSubject(fields['subject'] ?? '');

  String value(String key) =>
      (category == DakCategory.application1734 && retired1734Fields.contains(key)) ||
          (category == DakCategory.other && !activeFieldKeys.contains(key))
          ? ''
          : fields[key] ?? '';

  /// Display grouping only. Existing category IDs, links, backups and SQL
  /// constraints remain unchanged; the actual document type is not lost.
  static const vehicleOrderType = 'वाहन रिलीज़ आदेश';
  static const vehicleApplicationType = 'वाहन रिलीज़ प्रार्थना पत्र';
  static const vehicleUnspecifiedType = 'वाहन रिलीज़ / अवमुक्ति';
  static const mobileApplicationType = 'मोबाइल रिलीज़ प्रार्थना पत्र';
  static const decisionType = 'पर्चा फैसला';
  static const progressType = 'प्रगति आख्या';

  static const musannaOtherTypes = [
    mobileApplicationType, decisionType, progressType,
  ];
  static const vehicleTypes = [
    vehicleOrderType, vehicleApplicationType, vehicleUnspecifiedType,
  ];


  // Distinct logical letter types using the existing Other storage ID.
  // They must not be classified or exported as Musanna.
  static const nbwType = 'NBW';
  static const bwType = 'BW';
  static const arrestType = 'गिरफ्तारी अधिपत्र';
  static const bwAmountChoices = ['BW-5000', 'BW-10000', 'BW-20000', 'BW-25000'];
  static const _bwHeadingPattern =
      r'BW(?:\s+वारंट)?|B\s*\.\s*W\.?|जमानती\s*(?:वारंट|अधिपत्र)|bailable\s+warrant';
  static const accusedSummonsType = 'अभियुक्त सम्मन';
  static const plaintiffNoticeType = 'वादी नोटिस';
  static const processFeeType = 'तलवाना नोटिस';
  static const deathReportType = 'मृत्यु आख्या';
  static const knownOtherTypes = [
    ...musannaOtherTypes, nbwType, bwType, arrestType, accusedSummonsType,
    plaintiffNoticeType, processFeeType, deathReportType,
  ];

  static String? letterSubjectType(String text) {
    final musanna = musannaSubjectType(text);
    if (musanna != null) return musanna;
    final heading = text.trim()
        .replaceFirst(RegExp(r'^[0-9०-९]+[.)]\s*'), '')
        .replaceFirst(RegExp(r'^(?:पत्र का प्रकार|विषय|subject)\s*[:：]\s*',
            caseSensitive: false), '')
        .split(RegExp(r'[\r\n,;।]')).first.trim();
    bool starts(String pattern) => RegExp(
      '^(?:$pattern)(?=\$|[\\s:：–—₹-])', caseSensitive: false,
    ).hasMatch(heading);
    if (starts(r'NBW(?:\s+वारंट)?|N\s*\.\s*B\s*\.\s*W\.?|गैर[\s–-]*जमानती\s*(?:वारंट|अधिपत्र)|non[- ]bailable\s+warrant')) return nbwType;
    if (starts(_bwHeadingPattern)) return bwType;
    if (starts(r'गिरफ्तारी\s*(?:का\s*)?(?:वारंट|अधिपत्र)|arrest\s+warrant')) return arrestType;
    if (starts(r'अभियुक्त\s*(?:का\s*)?(?:सम्मन|समन)|(?:सम्मन|समन)\s*अभियुक्त|accused\s+summons')) return accusedSummonsType;
    if (starts(r'वादी\s*नोटिस|नोटिस\s*वादी')) return plaintiffNoticeType;
    if (starts(r'तलवाना\s*नोटिस')) return processFeeType;
    if (starts(r'मृत्यु\s*आख्या|मृत्यु\s*रिपोर्ट')) return deathReportType;
    return null;
  }

  /// Store the explicit amount in the existing subject, never in a new
  /// database field. The base type remains stable for role/field selection.
  static String? letterSubjectValue(String text) {
    final type = letterSubjectType(text);
    if (type != bwType) return type;
    final heading = SmartParserCore.digits(text.trim()
        .replaceFirst(RegExp(r'^[0-9०-९]+[.)]\s*'), '')
        .replaceFirst(RegExp(r'^(?:पत्र का प्रकार|विषय|subject)\s*[:：]\s*',
            caseSensitive: false), ''));
    final match = RegExp(
      '^(?:$_bwHeadingPattern)' +
      r'[ \t]*(?:[-–—:：][ \t]*)?(?:₹|रु\.?|Rs\.?)?[ \t]*'
      r'([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)'
      r'(?:[ \t]*(?:/-|रुपये|रुपए|रु\.?))?'
      r'(?=[ \t]*(?:$|[\r\n;।]|,(?![0-9])))',
      caseSensitive: false,
    ).firstMatch(heading);
    final amount = int.tryParse(match?.group(1)?.replaceAll(',', '') ?? '');
    return amount != null && amount > 0 ? 'BW-$amount' : bwType;
  }

  /// Explicit separate amount labels only; never a case number or date.
  static Map<String, String> bwLabelledAmounts(String text) {
    final amounts = <String, String>{};
    for (final raw in text.split(RegExp(r'[\r\n]+'))) {
      final line = SmartParserCore.digits(raw.trim());
      final match = RegExp(
        r'^(?:जमानत(?:ी)?\s*(?:की\s*)?(?:राशि|धनराशि|रकम)|(?:बॉण्ड|बांड)\s*राशि|(?:bail|bond)\s+amount)\s*[:：–-]?\s*(?:₹|रु\.?|Rs\.?)?\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\s*(?:/-|रुपये|रुपए|रु\.?))?\s*[।.]?$',
        caseSensitive: false,
      ).firstMatch(line);
      final amount = int.tryParse(match?.group(1)?.replaceAll(',', '') ?? '');
      if (amount != null && amount > 0) amounts['BW-$amount'] = raw.trim();
    }
    return amounts;
  }

  static String? warrantGroup(String text) => switch (letterSubjectType(text)) {
    nbwType || arrestType => nbwType,
    bwType => bwType,
    _ => null,
  };

  /// Recognise only explicit headings, not a mention in a party's address
  /// or a narrative. Generic release wording never invents an order.
  static String? musannaSubjectType(String text) {
    final heading = text.trim()
        .replaceFirst(RegExp(r'^[0-9०-९]+[.)]\s*'), '')
        .replaceFirst(RegExp(r'^(?:पत्र का प्रकार|विषय|subject)\s*[:：]\s*',
            caseSensitive: false), '')
        .split(RegExp(r'[\r\n,;।]')).first.trim();
    if (vehicleTypes.contains(heading) || musannaOtherTypes.contains(heading)) {
      return heading;
    }
    bool starts(String pattern) => RegExp(
      '^(?:$pattern)(?=\$|[\\s:：–-])',
      caseSensitive: false,
    ).hasMatch(heading);
    if (starts(r'पर्चा\s*फैसला|फैसला\s*सूचना')) return decisionType;
    if (starts(r'प्रगति\s*आख्या|प्रगति\s*रिपोर्ट')) return progressType;
    const release = r'(?:रिलीज़?|अवमुक्त(?:ि)?|रिहाई)';
    const vehicle = r'वाहन';
    const mobile = r'मोबाइल(?:\s*फोन)?';
    const application = r'(?:प्रार्थना\s*पत्र|आवेदन)';
    const order = r'आदेश';
    const releaseVerb = r'(?:\s*कि[एये]+\s*|\s*)?(?:जाने\s*)?';
    if (starts(r'वाहन\s*' + release + r'\s*(?:का\s*)?' + order) ||
        starts(order + r'\s*(?:वास्ते\s*)?' + release + releaseVerb + vehicle)) {
      return vehicleOrderType;
    }
    if (starts(vehicle + r'\s*' + release + r'\s*' + application) ||
        starts(application + r'\s*(?:वास्ते\s*)?' + release + releaseVerb + vehicle) ||
        starts(application + r'\s*(?:वास्ते\s*)?' + vehicle + r'\s*' + release)) {
      return vehicleApplicationType;
    }
    if (starts(mobile + r'\s*' + release) ||
        starts(application + r'\s*(?:वास्ते\s*)?' + release + releaseVerb + mobile) ||
        starts(release + releaseVerb + mobile)) {
      return mobileApplicationType;
    }
    if (starts(r'(?:बादहू\s*)?' + release + releaseVerb + vehicle) ||
        starts(vehicle + r'\s*' + release)) {
      return vehicleUnspecifiedType;
    }
    return null;
  }

  static bool isMusannaSubject(String text) => musannaSubjectType(text) != null;

  static bool isVehicleMusannaSubject(String text) =>
      vehicleTypes.contains(musannaSubjectType(text));

  String get mainCategoryLabel => switch (category) {
    DakCategory.surrenderApplication ||
    DakCategory.surrenderNotice ||
    DakCategory.anticipatoryBail ||
    DakCategory.application1734 ||
    DakCategory.vehicleRelease => 'मुसन्ना',
    DakCategory.other when isMusannaSubject(value('subject')) => 'मुसन्ना',
    DakCategory.other when warrantGroup(value('subject')) != null =>
        warrantGroup(value('subject'))!,
    _ => category.label,
  };

  String get letterTypeLabel =>
      (category == DakCategory.other ||
          category == DakCategory.vehicleRelease &&
              isVehicleMusannaSubject(value('subject'))) &&
          value('subject').trim().isNotEmpty
      ? (warrantGroup(value('subject')) != null
          ? letterSubjectValue(value('subject'))! : value('subject').trim())
      : category == DakCategory.vehicleRelease
        ? vehicleUnspecifiedType : category.label;

  static const personFieldKeys = <String>[
    'parties', 'applicant_name', 'accused_name', 'recipient_name',
    'surety_name', 'father_name', 'address', 'opponent_name',
    'opponent_address',
  ];

  static int fieldValueLimit(String key) => personFieldKeys.contains(key)
      ? DakPersonIdentity.maxLength : 2000;

  List<String> get personIdentityKeys =>
      List.unmodifiable(category.personIdentityLabels(value('subject')).keys);

  String personIdentity(String roleKey) {
    final subject = value('subject');
    return DakPersonIdentity.combine(
      value(roleKey),
      relative: category.personLegacyOwner('father_name', subject) == roleKey
          ? value('father_name') : '',
      address: category.personLegacyOwner('opponent_address', subject) == roleKey
          ? value('opponent_address')
          : category.personLegacyOwner('address', subject) == roleKey
              ? value('address') : '',
    );
  }

  String personNamesOnly(String roleKey) =>
      DakPersonIdentity.namesOnly(value(roleKey));

  /// Read-only role projection. Ambiguous or incompatible legacy details stay
  /// visible separately rather than being assigned to the wrong person.
  String get personDetails {
    final subject = value('subject');
    final labels = category.personIdentityLabels(subject);
    final parts = <String>[];
    for (final key in personFieldKeys) {
      final owner = category.personLegacyOwner(key, subject);
      final raw = value(key).trim();
      if (owner != null && raw.isNotEmpty) {
        final projected = personIdentity(owner);
        if (DakPersonIdentity.coversLegacyComponent(projected, raw)) continue;
      }
      final current = labels.containsKey(key) ? personIdentity(key) : raw;
      if (current.isEmpty) continue;
      final label = category == DakCategory.application1734 && key == 'applicant_name'
          ? 'प्रार्थी'
          : labels[key] ?? fieldLabels[key]!;
      parts.add('$label: $current');
    }
    return parts.join('\n');
  }

  String get effectiveDueDate => dueDate.isEmpty ? value('next_date') : dueDate;

  DakRecord copyWith({
    int? id,
    String? serialNumber,
    String? receivedDate,
    DakCategory? category,
    DakStatus? status,
    Map<String, String>? fields,
    String? dueDate,
    int? caseId,
    bool clearCase = false,
    String? notes,
    String? informationText,
    String? sourceText,
    DateTime? reminderAtUtc,
    bool clearReminder = false,
    String? createdAt,
    String? updatedAt,
  }) => DakRecord(
    id: id ?? this.id,
    serialNumber: serialNumber ?? this.serialNumber,
    receivedDate: receivedDate ?? this.receivedDate,
    category: category ?? this.category,
    status: status ?? this.status,
    fields: Map.unmodifiable(fields ?? this.fields),
    dueDate: dueDate ?? this.dueDate,
    caseId: clearCase ? null : caseId ?? this.caseId,
    notes: notes ?? this.notes,
    informationText: informationText ?? this.informationText,
    sourceText: sourceText ?? this.sourceText,
    reminderAtUtc: clearReminder ? null : reminderAtUtc ?? this.reminderAtUtc,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  static bool validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null &&
        parsed.year >= 1900 &&
        parsed.year <= 2100 &&
        parsed.toIso8601String().substring(0, 10) == value;
  }

  /// No category fields are invented or required when absent in the source.
  /// In particular crime number/sections remain optional for surrender forms.
  void validate() {
    if (id != null && id! <= 0)
      throw const FormatException('डाक पहचान अमान्य है।');
    if (!validDate(receivedDate))
      throw const FormatException('प्राप्ति तिथि अमान्य है।');
    if (effectiveDueDate.isNotEmpty && !validDate(effectiveDueDate)) {
      throw const FormatException('डाक की पेशी तिथि अमान्य है।');
    }
    if (value('next_date').isNotEmpty &&
        dueDate.isNotEmpty &&
        value('next_date') != dueDate) {
      throw const FormatException('डाक की पेशी तिथियाँ मेल नहीं खातीं।');
    }
    if (caseId != null && caseId! <= 0)
      throw const FormatException('डाक केस लिंक अमान्य है।');
    if (notes.length > 5000 ||
        informationText.length > maxInformationLength ||
        sourceText.length > maxSourceTextLength ||
        serialNumber.length > 80 ||
        jsonEncode(fields).length > maxEncodedFieldsLength ||
        fields.keys.any((key) => !category.storageFieldKeys.contains(key) &&
            !(category == DakCategory.application1734 && retired1734Fields.contains(key))) ||
        fields.entries.any((entry) => entry.value.length > fieldValueLimit(entry.key)) ||
        (value('witness_phone').isNotEmpty &&
            DakPersonIdentity.witnessPhone(value('witness_phone')) == null)) {
      throw const FormatException(
        'डाक फॉर्म की जानकारी अमान्य या बहुत लंबी है।',
      );
    }
    if (reminderAtUtc != null &&
        (reminderAtUtc!.year < 1900 || reminderAtUtc!.year > 2100)) {
      throw const FormatException('डाक रिमाइंडर समय अमान्य है।');
    }
  }

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'serial_number': serialNumber,
    'received_date': receivedDate,
    'category': category.name,
    'status': status.name,
    'fields_json': jsonEncode(fields),
    'due_date': effectiveDueDate,
    'case_id': caseId,
    'notes': notes,
    'information_text': informationText,
    'source_text': sourceText,
    'reminder_at_utc': reminderAtUtc?.toUtc().toIso8601String(),
    'created_at_utc': createdAt,
    'updated_at_utc': updatedAt,
  };

  factory DakRecord.fromMap(Map<String, Object?> map) {
    final encoded = map['fields_json'];
    if (encoded is! String || encoded.length > maxEncodedFieldsLength) {
      throw const FormatException('डाक फॉर्म का डेटा अमान्य है।');
    }
    final rawFields = jsonDecode(encoded);
    if (rawFields is! Map ||
        rawFields.keys.any((k) => k is! String) ||
        rawFields.values.any((v) => v is! String)) {
      throw const FormatException('डाक फॉर्म का डेटा अमान्य है।');
    }
    final reminder = map['reminder_at_utc'];
    if (reminder != null &&
        (reminder is! String || DateTime.tryParse(reminder) == null)) {
      throw const FormatException('डाक रिमाइंडर समय अमान्य है।');
    }
    late final DakCategory category;
    late final DakStatus status;
    try {
      category = DakCategory.values.byName(map['category'] as String);
      status = DakStatus.values.byName(map['status'] as String);
    } catch (_) {
      throw const FormatException('डाक श्रेणी या स्थिति अमान्य है।');
    }
    final record = DakRecord(
      id: map['id'] as int?,
      serialNumber: map['serial_number'] as String? ?? '',
      receivedDate: map['received_date'] as String? ?? '',
      category: category,
      status: status,
      fields: Map.unmodifiable(Map<String, String>.from(rawFields)),
      dueDate: map['due_date'] as String? ?? '',
      caseId: map['case_id'] as int?,
      notes: map['notes'] as String? ?? '',
      informationText: map['information_text'] as String? ?? '',
      sourceText: map['source_text'] as String? ?? '',
      reminderAtUtc: reminder == null
          ? null
          : DateTime.parse(reminder as String).toUtc(),
      createdAt: map['created_at_utc'] as String? ?? '',
      updatedAt: map['updated_at_utc'] as String? ?? '',
    );
    record.validate();
    return record;
  }
}

class DakAttachment {
  const DakAttachment({
    required this.id,
    required this.dakId,
    required this.fileName,
    required this.filePath,
    required this.fileType,
    required this.vaultId,
  });
  final int id;
  final int dakId;
  final String fileName;
  final String filePath;
  final String fileType;
  final String vaultId;
  String get storageKind => 'vault';
  factory DakAttachment.fromMap(Map<String, Object?> row) => DakAttachment(
    id: row['id'] as int,
    dakId: row['dak_id'] as int,
    fileName: row['file_name'] as String,
    filePath: row['file_path'] as String,
    fileType: row['file_type'] as String,
    vaultId: row['vault_id'] as String,
  );
}

class DakSummary {
  const DakSummary({
    required this.total,
    required this.receivedToday,
    required this.pending,
    required this.dueToday,
    required this.disposed,
  });
  final int total;
  final int receivedToday;
  final int pending;
  final int dueToday;
  final int disposed;
}

class DakFields {
  static const labels = DakRecord.fieldLabels;
}
