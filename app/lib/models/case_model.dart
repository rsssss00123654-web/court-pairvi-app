class CaseModel {
  final int? id;
  final String thana;
  final String mukadmaNo;
  final String crimeNo;
  final int year;
  final String sections;
  final String parties;
  final String courtName;
  final String caseStage;
  final String nextDate; // YYYY-MM-DD (अग्रिम तिथि)
  final String prosecutionOfficer;
  final String fileCategory;
  final String summonStatus;
  final String custodyStatus;
  final String disposalStatus;
  final String priority;
  final String priorityReason;
  final String pendingSinceDate; // YYYY-MM-DD; blank means unknown
  final String disposalNote;
  final String chargesheetDate; // आरोप पत्र प्रेषित का दिनांक
  final String cognizanceDate;  // मा0 न्यायालय में संज्ञान लेने का दिनांक
  final String chargeFrameDate; // मा0 न्यायालय में आरोप तय होने का दिनांक
  final String chiefExam;       // मुख्य परीक्षा
  final String crossExam;       // प्रति परीक्षा
  final String reExam;          // पुनः परीक्षा
  final String remainingWitnesses; // शेष गवाह
  final String nextAction;      // अग्रिम कार्यवाही
  final String cnrNo;
  final String pairviDoneDate;
  final String suchnaTag;
  final String remarks;

  const CaseModel({
    this.id,
    this.thana = '',
    required this.mukadmaNo,
    required this.crimeNo,
    required this.year,
    required this.sections,
    required this.parties,
    required this.courtName,
    required this.caseStage,
    required this.nextDate,
    this.prosecutionOfficer = '',
    required this.fileCategory,
    this.summonStatus = 'Not Issued',
    this.custodyStatus = 'ज़मानत पर',
    this.disposalStatus = 'लंबित',
    this.priority = 'normal',
    this.priorityReason = '',
    this.pendingSinceDate = '',
    this.disposalNote = '',
    this.chargesheetDate = '',
    this.cognizanceDate = '',
    this.chargeFrameDate = '',
    this.chiefExam = '',
    this.crossExam = '',
    this.reExam = '',
    this.remainingWitnesses = '',
    this.nextAction = '',
    this.cnrNo = '',
    this.pairviDoneDate = '',
    this.suchnaTag = '',
    this.remarks = '',
  });

  static const List<String> csvHeaders = [
    'id', 'thana', 'mukadma_no', 'crime_no', 'year', 'sections', 'parties',
    'court_name', 'case_stage', 'next_date', 'prosecution_officer',
    'file_category', 'summon_status', 'custody_status', 'disposal_status', 'disposal_note',
    'chargesheet_date', 'cognizance_date', 'charge_frame_date',
    'chief_exam', 'cross_exam', 're_exam', 'remaining_witnesses', 'next_action', 'cnr_no', 'pairvi_done_date', 'suchna_tag', 'remarks',
    'priority', 'priority_reason', 'pending_since_date',
  ];

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'thana': thana,
        'mukadma_no': mukadmaNo,
        'crime_no': crimeNo,
        'year': year,
        'sections': sections,
        'parties': parties,
        'court_name': courtName,
        'case_stage': caseStage,
        'next_date': nextDate,
        'prosecution_officer': prosecutionOfficer,
        'file_category': fileCategory,
        'summon_status': summonStatus,
        'custody_status': custodyStatus,
        'disposal_status': disposalStatus,
        'priority': priority,
        'priority_reason': priorityReason,
        'pending_since_date': pendingSinceDate,
        'disposal_note': disposalNote,
        'chargesheet_date': chargesheetDate,
        'cognizance_date': cognizanceDate,
        'charge_frame_date': chargeFrameDate,
        'chief_exam': chiefExam,
        'cross_exam': crossExam,
        're_exam': reExam,
        'remaining_witnesses': remainingWitnesses,
        'next_action': nextAction,
        'cnr_no': cnrNo,
        'pairvi_done_date': pairviDoneDate,
        'suchna_tag': suchnaTag,
        'remarks': remarks,
      };

  factory CaseModel.fromMap(Map<String, dynamic> map) => CaseModel(
        id: map['id'] is int ? map['id'] as int : int.tryParse('${map['id']}'),
        thana: (map['thana'] ?? '').toString(),
        mukadmaNo: (map['mukadma_no'] ?? '').toString(),
        crimeNo: (map['crime_no'] ?? '').toString(),
        year: map['year'] is int ? map['year'] as int : int.tryParse('${map['year']}') ?? DateTime.now().year,
        sections: (map['sections'] ?? '').toString(),
        parties: (map['parties'] ?? '').toString(),
        courtName: (map['court_name'] ?? 'अन्य').toString(),
        caseStage: (map['case_stage'] ?? 'हाज़िरी').toString(),
        nextDate: (map['next_date'] ?? '').toString(),
        prosecutionOfficer: (map['prosecution_officer'] ?? '').toString(),
        fileCategory: (map['file_category'] ?? 'General').toString(),
        summonStatus: (map['summon_status'] ?? 'Not Issued').toString(),
        custodyStatus: (map['custody_status'] ?? 'ज़मानत पर').toString(),
        disposalStatus: (map['disposal_status'] ?? 'लंबित').toString(),
        priority: const {'high', 'normal', 'low'}.contains((map['priority'] ?? 'normal').toString())
            ? (map['priority'] ?? 'normal').toString()
            : 'normal',
        priorityReason: (map['priority_reason'] ?? '').toString().trim(),
        pendingSinceDate: (map['pending_since_date'] ?? '').toString(),
        disposalNote: (map['disposal_note'] ?? '').toString(),
        chargesheetDate: (map['chargesheet_date'] ?? '').toString(),
        cognizanceDate: (map['cognizance_date'] ?? '').toString(),
        chargeFrameDate: (map['charge_frame_date'] ?? '').toString(),
        chiefExam: (map['chief_exam'] ?? '').toString(),
        crossExam: (map['cross_exam'] ?? '').toString(),
        reExam: (map['re_exam'] ?? '').toString(),
        remainingWitnesses: (map['remaining_witnesses'] ?? '').toString(),
        nextAction: (map['next_action'] ?? '').toString(),
        cnrNo: (map['cnr_no'] ?? '').toString(),
        pairviDoneDate: (map['pairvi_done_date'] ?? '').toString(),
        suchnaTag: (map['suchna_tag'] ?? '').toString(),
        remarks: (map['remarks'] ?? '').toString(),
      );

  List<dynamic> toCsvRow() => [
        id ?? '', thana, mukadmaNo, crimeNo, year, sections, parties,
        courtName, caseStage, nextDate, prosecutionOfficer,
        fileCategory, summonStatus, custodyStatus, disposalStatus, disposalNote,
        chargesheetDate, cognizanceDate, chargeFrameDate,
        chiefExam, crossExam, reExam, remainingWitnesses, nextAction, cnrNo,
        pairviDoneDate, suchnaTag, remarks, priority, priorityReason, pendingSinceDate,
      ];

  CaseModel copyWith({
    int? id, String? thana, String? mukadmaNo, String? crimeNo, int? year, String? sections,
    String? parties, String? courtName, String? caseStage, String? nextDate,
    String? prosecutionOfficer, String? fileCategory, String? summonStatus, String? custodyStatus,
    String? disposalStatus, String? priority, String? priorityReason,
    String? pendingSinceDate, String? disposalNote, String? chargesheetDate,
    String? cognizanceDate, String? chargeFrameDate, String? chiefExam,
    String? crossExam, String? reExam, String? remainingWitnesses,
    String? nextAction, String? cnrNo, String? pairviDoneDate, String? suchnaTag, String? remarks,
  }) =>
      CaseModel(
        id: id ?? this.id,
        thana: thana ?? this.thana,
        mukadmaNo: mukadmaNo ?? this.mukadmaNo,
        crimeNo: crimeNo ?? this.crimeNo,
        year: year ?? this.year,
        sections: sections ?? this.sections,
        parties: parties ?? this.parties,
        courtName: courtName ?? this.courtName,
        caseStage: caseStage ?? this.caseStage,
        nextDate: nextDate ?? this.nextDate,
        prosecutionOfficer: prosecutionOfficer ?? this.prosecutionOfficer,
        fileCategory: fileCategory ?? this.fileCategory,
        summonStatus: summonStatus ?? this.summonStatus,
        custodyStatus: custodyStatus ?? this.custodyStatus,
        disposalStatus: disposalStatus ?? this.disposalStatus,
        priority: priority ?? this.priority,
        priorityReason: priorityReason ?? this.priorityReason,
        pendingSinceDate: pendingSinceDate ?? this.pendingSinceDate,
        disposalNote: disposalNote ?? this.disposalNote,
        chargesheetDate: chargesheetDate ?? this.chargesheetDate,
        cognizanceDate: cognizanceDate ?? this.cognizanceDate,
        chargeFrameDate: chargeFrameDate ?? this.chargeFrameDate,
        chiefExam: chiefExam ?? this.chiefExam,
        crossExam: crossExam ?? this.crossExam,
        reExam: reExam ?? this.reExam,
        remainingWitnesses: remainingWitnesses ?? this.remainingWitnesses,
        nextAction: nextAction ?? this.nextAction,
        cnrNo: cnrNo ?? this.cnrNo,
        pairviDoneDate: pairviDoneDate ?? this.pairviDoneDate,
        suchnaTag: suchnaTag ?? this.suchnaTag,
        remarks: remarks ?? this.remarks,
      );
  static const Map<String, String> priorityLabels = {
    'high': 'उच्च',
    'normal': 'सामान्य',
    'low': 'कम',
  };

  String get priorityLabel => priorityLabels[priority] ?? 'सामान्य';

  int? pendingAgeDays({DateTime? asOf}) {
    if (disposalStatus != 'लंबित' ||
        !RegExp(r'^\\d{4}-\\d{2}-\\d{2} {
  final int? id;
  final int caseId;
  final String hearingDate;
  final String stage;
  final String orderNote;
  final String nextDate;
  const HearingHistoryItem({this.id, required this.caseId, required this.hearingDate, required this.stage, required this.orderNote, required this.nextDate});
  Map<String, dynamic> toMap() => {if (id != null) 'id': id, 'case_id': caseId, 'hearing_date': hearingDate, 'stage': stage, 'order_note': orderNote, 'next_date': nextDate};
  factory HearingHistoryItem.fromMap(Map<String, dynamic> m) => HearingHistoryItem(id: m['id'] as int?, caseId: m['case_id'] as int, hearingDate: '${m['hearing_date'] ?? ''}', stage: '${m['stage'] ?? ''}', orderNote: '${m['order_note'] ?? ''}', nextDate: '${m['next_date'] ?? ''}');
}

class AccusedItem {
  final int? id;
  final int caseId;
  final String name;
  final String custodyStatus;
  const AccusedItem({this.id, required this.caseId, required this.name, this.custodyStatus = 'ज़मानत पर'});
  Map<String, dynamic> toMap() => {if (id != null) 'id': id, 'case_id': caseId, 'name': name, 'custody_status': custodyStatus};
  factory AccusedItem.fromMap(Map<String, dynamic> m) => AccusedItem(id: m['id'] as int?, caseId: m['case_id'] as int, name: '${m['name'] ?? ''}', custodyStatus: '${m['custody_status'] ?? 'ज़मानत पर'}');
}

class WitnessItem {
  final int? id;
  final int caseId;
  final String name;
  final String role;
  final String phone;
  final String summonStatus;
  final String examStatus;
  const WitnessItem({this.id, required this.caseId, required this.name, required this.role, this.phone = '', this.summonStatus = 'लंबित', this.examStatus = 'अपरीक्षित'});
  Map<String, dynamic> toMap() => {if (id != null) 'id': id, 'case_id': caseId, 'name': name, 'role': role, 'phone': phone, 'summon_status': summonStatus, 'exam_status': examStatus};
  factory WitnessItem.fromMap(Map<String, dynamic> m) => WitnessItem(id: m['id'] as int?, caseId: m['case_id'] as int, name: '${m['name'] ?? ''}', role: '${m['role'] ?? ''}', phone: '${m['phone'] ?? ''}', summonStatus: '${m['summon_status'] ?? 'लंबित'}', examStatus: '${m['exam_status'] ?? 'अपरीक्षित'}');
}

class AttachmentItem {
  final int? id;
  final int caseId;
  final String fileName;
  final String filePath;
  final String fileType;
  final String storageKind;
  final String? vaultId;

  const AttachmentItem({
    this.id,
    required this.caseId,
    required this.fileName,
    required this.filePath,
    required this.fileType,
    this.storageKind = 'legacy',
    this.vaultId,
  });

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'case_id': caseId,
        'file_name': fileName,
        'file_path': filePath,
        'file_type': fileType,
        'storage_kind': storageKind,
        'vault_id': vaultId ?? '',
      };

  factory AttachmentItem.fromMap(Map<String, dynamic> m) => AttachmentItem(
        id: m['id'] as int?,
        caseId: m['case_id'] as int,
        fileName: '${m['file_name'] ?? ''}',
        filePath: '${m['file_path'] ?? ''}',
        fileType: '${m['file_type'] ?? 'image'}',
        // Rows from pre-v6 databases and portable backups remain legacy.
        storageKind: '${m['storage_kind'] ?? 'legacy'}',
        vaultId: (m['vault_id'] as String?)?.isEmpty == true
            ? null
            : m['vault_id'] as String?,
      );
}
).hasMatch(pendingSinceDate)) {
      return null;
    }
    final parsed = DateTime.tryParse(pendingSinceDate);
    if (parsed == null) return null;
    final canonical = '\${parsed.year.toString().padLeft(4, '0')}-'
        '\${parsed.month.toString().padLeft(2, '0')}-'
        '\${parsed.day.toString().padLeft(2, '0')}';
    if (canonical != pendingSinceDate) return null;

    final start = DateTime(parsed.year, parsed.month, parsed.day);
    final reference = asOf ?? DateTime.now();
    final end = DateTime(reference.year, reference.month, reference.day);
    if (start.isAfter(end)) return null;
    return end.difference(start).inDays;
  }

  String pendingAgeLabel({DateTime? asOf}) {
    if (disposalStatus != 'लंबित') return 'लंबित आयु लागू नहीं';
    final days = pendingAgeDays(asOf: asOf);
    return days == null ? 'आधार तारीख़ अज्ञात' : '\${days} दिन';
  }
}

class HearingHistoryItem {
  final int? id;
  final int caseId;
  final String hearingDate;
  final String stage;
  final String orderNote;
  final String nextDate;
  const HearingHistoryItem({this.id, required this.caseId, required this.hearingDate, required this.stage, required this.orderNote, required this.nextDate});
  Map<String, dynamic> toMap() => {if (id != null) 'id': id, 'case_id': caseId, 'hearing_date': hearingDate, 'stage': stage, 'order_note': orderNote, 'next_date': nextDate};
  factory HearingHistoryItem.fromMap(Map<String, dynamic> m) => HearingHistoryItem(id: m['id'] as int?, caseId: m['case_id'] as int, hearingDate: '${m['hearing_date'] ?? ''}', stage: '${m['stage'] ?? ''}', orderNote: '${m['order_note'] ?? ''}', nextDate: '${m['next_date'] ?? ''}');
}

class AccusedItem {
  final int? id;
  final int caseId;
  final String name;
  final String custodyStatus;
  const AccusedItem({this.id, required this.caseId, required this.name, this.custodyStatus = 'ज़मानत पर'});
  Map<String, dynamic> toMap() => {if (id != null) 'id': id, 'case_id': caseId, 'name': name, 'custody_status': custodyStatus};
  factory AccusedItem.fromMap(Map<String, dynamic> m) => AccusedItem(id: m['id'] as int?, caseId: m['case_id'] as int, name: '${m['name'] ?? ''}', custodyStatus: '${m['custody_status'] ?? 'ज़मानत पर'}');
}

class WitnessItem {
  final int? id;
  final int caseId;
  final String name;
  final String role;
  final String phone;
  final String summonStatus;
  final String examStatus;
  const WitnessItem({this.id, required this.caseId, required this.name, required this.role, this.phone = '', this.summonStatus = 'लंबित', this.examStatus = 'अपरीक्षित'});
  Map<String, dynamic> toMap() => {if (id != null) 'id': id, 'case_id': caseId, 'name': name, 'role': role, 'phone': phone, 'summon_status': summonStatus, 'exam_status': examStatus};
  factory WitnessItem.fromMap(Map<String, dynamic> m) => WitnessItem(id: m['id'] as int?, caseId: m['case_id'] as int, name: '${m['name'] ?? ''}', role: '${m['role'] ?? ''}', phone: '${m['phone'] ?? ''}', summonStatus: '${m['summon_status'] ?? 'लंबित'}', examStatus: '${m['exam_status'] ?? 'अपरीक्षित'}');
}

class AttachmentItem {
  final int? id;
  final int caseId;
  final String fileName;
  final String filePath;
  final String fileType;
  final String storageKind;
  final String? vaultId;

  const AttachmentItem({
    this.id,
    required this.caseId,
    required this.fileName,
    required this.filePath,
    required this.fileType,
    this.storageKind = 'legacy',
    this.vaultId,
  });

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'case_id': caseId,
        'file_name': fileName,
        'file_path': filePath,
        'file_type': fileType,
        'storage_kind': storageKind,
        'vault_id': vaultId ?? '',
      };

  factory AttachmentItem.fromMap(Map<String, dynamic> m) => AttachmentItem(
        id: m['id'] as int?,
        caseId: m['case_id'] as int,
        fileName: '${m['file_name'] ?? ''}',
        filePath: '${m['file_path'] ?? ''}',
        fileType: '${m['file_type'] ?? 'image'}',
        // Rows from pre-v6 databases and portable backups remain legacy.
        storageKind: '${m['storage_kind'] ?? 'legacy'}',
        vaultId: (m['vault_id'] as String?)?.isEmpty == true
            ? null
            : m['vault_id'] as String?,
      );
}
