import 'dart:convert';

import '../utils/constants.dart';
import '../utils/secure_settings.dart';
import 'case_model.dart';

enum OfficerReportGroup {
  identity('मुकदमे की जानकारी'),
  accused('अभियुक्त'),
  witness('साक्षी'),
  court('न्यायालय और अगली पेशी'),
  remarks('पैरवी की टिप्पणी और अतिरिक्त जानकारी'),
  proforma('अधिक विवरण');
  const OfficerReportGroup(this.label);
  final String label;
}

/// Explicit allowlist. No internal IDs, file paths, audit data or attachments.
/// Selected columns never substitute values from other fields.
enum OfficerReportColumn {
  serial(OfficerReportGroup.identity, 'क्रम संख्या', 0.6),
  caseNo(OfficerReportGroup.identity, 'मुकदमा संख्या', 1.0),
  crimeNo(OfficerReportGroup.identity, 'अपराध संख्या (FIR)', 0.9),
  year(OfficerReportGroup.identity, 'अपराध वर्ष', 0.8),
  thana(OfficerReportGroup.identity, 'थाना', 1.0),
  sections(OfficerReportGroup.identity, 'अधिनियम और धाराएँ', 1.4),
  parties(OfficerReportGroup.identity, 'पक्षकार', 1.8),
  cnr(OfficerReportGroup.identity, 'CNR नंबर', 1.4),
  accusedName(OfficerReportGroup.accused, 'अभियुक्त का नाम / दर्ज पहचान', 1.8),
  accusedRelationship(OfficerReportGroup.accused, 'अभियुक्त का संबंध', 1.0),
  accusedRelative(OfficerReportGroup.accused, 'अभियुक्त के पिता / संबंधी का नाम', 1.4),
  accusedAddress(OfficerReportGroup.accused, 'अभियुक्त का पता', 1.8),
  accusedStation(OfficerReportGroup.accused, 'अभियुक्त का थाना', 1.0),
  accusedDistrict(OfficerReportGroup.accused, 'अभियुक्त का जनपद', 1.0),
  accusedCustody(OfficerReportGroup.accused, 'अभियुक्त की जमानत / हिरासत स्थिति', 1.3),
  witnessName(OfficerReportGroup.witness, 'साक्षी का नाम / दर्ज पहचान', 1.8),
  witnessRelationship(OfficerReportGroup.witness, 'साक्षी का संबंध', 1.0),
  witnessRelative(OfficerReportGroup.witness, 'साक्षी के पिता / संबंधी का नाम', 1.4),
  witnessAddress(OfficerReportGroup.witness, 'साक्षी का पता', 1.8),
  witnessStation(OfficerReportGroup.witness, 'साक्षी का थाना', 1.0),
  witnessDistrict(OfficerReportGroup.witness, 'साक्षी का जनपद', 1.0),
  witnessPhone(OfficerReportGroup.witness, 'साक्षी का मोबाइल नंबर', 1.2),
  witnessRole(OfficerReportGroup.witness, 'साक्षी का क्रम / भूमिका', 1.2),
  witnessExam(OfficerReportGroup.witness, 'साक्षी की परीक्षा की स्थिति', 1.2),
  witnessSummon(OfficerReportGroup.witness, 'साक्षी के समन / वारंट की स्थिति', 1.3),
  courtName(OfficerReportGroup.court, 'न्यायालय', 1.3),
  stage(OfficerReportGroup.court, 'मुकदमे की अवस्था', 1.3),
  nextDate(OfficerReportGroup.court, 'अगली तारीख पेशी', 1.1),
  fileCategory(OfficerReportGroup.court, 'फाइल श्रेणी', 1.1),
  summonStatus(OfficerReportGroup.court, 'मुकदमे की समन / वारंट स्थिति', 1.2),
  custodyStatus(OfficerReportGroup.court, 'मुकदमे की हिरासत स्थिति', 1.2),
  disposalStatus(OfficerReportGroup.court, 'निस्तारण की स्थिति', 1.2),
  priority(OfficerReportGroup.court, 'मुकदमे की प्राथमिकता', 1.0),
  priorityReason(OfficerReportGroup.court, 'प्राथमिकता का कारण', 1.8),
  pendingSince(OfficerReportGroup.court, 'लंबित अवधि की आधार तारीख', 1.1),
  disposalNote(OfficerReportGroup.court, 'सजा / निस्तारण विवरण', 1.8),
  officer(OfficerReportGroup.remarks, 'अभियोजन अधिकारी / पैरोकार', 1.4),
  remarks(OfficerReportGroup.remarks, 'पैरवी की टिप्पणी', 2.0),
  pairviDoneDate(OfficerReportGroup.remarks, 'पैरवी पूर्ण दिनांक', 1.1),
  suchnaTag(OfficerReportGroup.remarks, 'सूचना श्रेणी', 1.1),
  chargesheetDate(OfficerReportGroup.proforma, 'आरोपपत्र प्रेषित दिनांक', 1.2),
  cognizanceDate(OfficerReportGroup.proforma, 'न्यायालय संज्ञान दिनांक', 1.3),
  chargeFrameDate(OfficerReportGroup.proforma, 'न्यायालय आरोप तय दिनांक', 1.3),
  chiefExam(OfficerReportGroup.proforma, 'मुख्य परीक्षा', 1.1),
  crossExam(OfficerReportGroup.proforma, 'प्रति परीक्षा', 1.1),
  reExam(OfficerReportGroup.proforma, 'पुनः परीक्षा', 1.1),
  remainingWitnesses(OfficerReportGroup.proforma, 'शेष गवाह', 1.0),
  nextAction(OfficerReportGroup.proforma, 'अग्रिम कार्यवाही', 1.8);
  const OfficerReportColumn(this.group, this.label, this.weight);
  final OfficerReportGroup group;
  final String label;
  final double weight;
}

class OfficerReportColumns {
  static const storageKey = 'officer_report_columns_v1';
  static const defaults = <OfficerReportColumn>{
    OfficerReportColumn.serial, OfficerReportColumn.thana,
    OfficerReportColumn.crimeNo, OfficerReportColumn.sections,
    OfficerReportColumn.chargesheetDate, OfficerReportColumn.cognizanceDate,
    OfficerReportColumn.chargeFrameDate, OfficerReportColumn.chiefExam,
    OfficerReportColumn.crossExam, OfficerReportColumn.reExam,
    OfficerReportColumn.remainingWitnesses, OfficerReportColumn.nextAction,
    OfficerReportColumn.nextDate,
  };

  static List<OfficerReportColumn> ordered(Set<OfficerReportColumn> selected) =>
      OfficerReportColumn.values.where(selected.contains).toList(growable: false);

  static Set<OfficerReportColumn> decode(String? raw) {
    if (raw == null) return {...defaults};
    try {
      final value = jsonDecode(raw);
      if (value is! List || value.any((item) => item is! String)) return {};
      return OfficerReportColumn.values
          .where((column) => value.contains(column.name)).toSet();
    } on FormatException {
      return {};
    }
  }

  static Future<Set<OfficerReportColumn>> load(SecureValueStore store) async =>
      decode(await store.read(storageKey));

  static Future<void> save(SecureValueStore store,
      Set<OfficerReportColumn> selected) =>
      store.write(storageKey, jsonEncode(ordered(selected)
          .map((column) => column.name).toList()));
}

class OfficerReportRecord {
  const OfficerReportRecord(this.caseItem, {
    this.accused = const [], this.witnesses = const [],
  });
  final CaseModel caseItem;
  final List<AccusedItem> accused;
  final List<WitnessItem> witnesses;

  String value(OfficerReportColumn column, int index) {
    final c = caseItem;
    String date(String value) => AppConstants.formatDisplayDate(value);
    // Stable person numbers align independently selected columns. Never
    // inject names into phone, address or status columns.
    String people<T>(List<T> list, String Function(T) read) => [
      for (var i = 0; i < list.length; i++)
        '${i + 1}. ${read(list[i]).trim().isEmpty ? '—' : read(list[i])}',
    ].join('\n');

    return switch (column) {
      OfficerReportColumn.serial => '${index + 1}',
      OfficerReportColumn.caseNo => c.mukadmaNo,
      OfficerReportColumn.crimeNo => c.crimeNo,
      OfficerReportColumn.year => c.year == 0 ? '' : '${c.year}',
      OfficerReportColumn.thana => c.thana,
      OfficerReportColumn.sections => c.sections,
      OfficerReportColumn.parties => c.parties,
      OfficerReportColumn.cnr => c.cnrNo,
      OfficerReportColumn.accusedName => people(accused, (a) => a.name),
      OfficerReportColumn.accusedRelationship => people(accused, (a) => a.details.relationship),
      OfficerReportColumn.accusedRelative => people(accused, (a) => a.details.relativeName),
      OfficerReportColumn.accusedAddress => people(accused, (a) => a.details.residence),
      OfficerReportColumn.accusedStation => people(accused, (a) => a.details.policeStation),
      OfficerReportColumn.accusedDistrict => people(accused, (a) => a.details.district),
      OfficerReportColumn.accusedCustody => people(accused, (a) => a.custodyStatus),
      OfficerReportColumn.witnessName => people(witnesses, (w) => w.name),
      OfficerReportColumn.witnessRelationship => people(witnesses, (w) => w.details.relationship),
      OfficerReportColumn.witnessRelative => people(witnesses, (w) => w.details.relativeName),
      OfficerReportColumn.witnessAddress => people(witnesses, (w) => w.details.residence),
      OfficerReportColumn.witnessStation => people(witnesses, (w) => w.details.policeStation),
      OfficerReportColumn.witnessDistrict => people(witnesses, (w) => w.details.district),
      OfficerReportColumn.witnessPhone => people(witnesses, (w) => w.phone),
      OfficerReportColumn.witnessRole => people(witnesses, (w) => w.role),
      OfficerReportColumn.witnessExam => people(witnesses, (w) => w.examStatus),
      OfficerReportColumn.witnessSummon => people(witnesses, (w) => w.summonStatus),
      OfficerReportColumn.courtName => c.courtName,
      OfficerReportColumn.stage => c.caseStage,
      OfficerReportColumn.nextDate => date(c.nextDate),
      OfficerReportColumn.fileCategory => c.fileCategory,
      OfficerReportColumn.summonStatus => c.summonStatus,
      OfficerReportColumn.custodyStatus => c.custodyStatus,
      OfficerReportColumn.disposalStatus => c.disposalStatus,
      OfficerReportColumn.priority => c.priorityLabel,
      OfficerReportColumn.priorityReason => c.priorityReason,
      OfficerReportColumn.pendingSince => date(c.pendingSinceDate),
      OfficerReportColumn.disposalNote => c.disposalNote,
      OfficerReportColumn.officer => c.prosecutionOfficer,
      OfficerReportColumn.remarks => c.remarks,
      OfficerReportColumn.pairviDoneDate => date(c.pairviDoneDate),
      OfficerReportColumn.suchnaTag => c.suchnaTag,
      OfficerReportColumn.chargesheetDate => date(c.chargesheetDate),
      OfficerReportColumn.cognizanceDate => date(c.cognizanceDate),
      OfficerReportColumn.chargeFrameDate => date(c.chargeFrameDate),
      OfficerReportColumn.chiefExam => c.chiefExam,
      OfficerReportColumn.crossExam => c.crossExam,
      OfficerReportColumn.reExam => c.reExam,
      OfficerReportColumn.remainingWitnesses => c.remainingWitnesses,
      OfficerReportColumn.nextAction => c.nextAction,
    };
  }

  /// Read only selected cases and necessary related tables; fail closed.
  static Future<List<OfficerReportRecord>> load({
    required List<CaseModel> cases,
    required Set<OfficerReportColumn> columns,
    required Future<List<AccusedItem>> Function(int) loadAccused,
    required Future<List<WitnessItem>> Function(int) loadWitnesses,
  }) async {
    if (columns.isEmpty || cases.isEmpty) {
      throw ArgumentError('Select cases and report columns first.');
    }
    final needAccused = columns.any((c) => c.group == OfficerReportGroup.accused);
    final needWitnesses = columns.any((c) => c.group == OfficerReportGroup.witness);
    final result = <OfficerReportRecord>[];
    final seen = <int>{};
    for (final c in cases) {
      final id = c.id;
      if (id == null || !seen.add(id)) throw StateError('Invalid report case.');
      final accused = needAccused ? await loadAccused(id) : <AccusedItem>[];
      final witnesses = needWitnesses ? await loadWitnesses(id) : <WitnessItem>[];
      if (accused.any((a) => a.caseId != id) ||
          witnesses.any((w) => w.caseId != id)) {
        throw StateError('Related record belongs to another case.');
      }
      result.add(OfficerReportRecord(c, accused: List.unmodifiable(accused),
          witnesses: List.unmodifiable(witnesses.where((w) => !w.isArchived))));
    }
    return List.unmodifiable(result);
  }
}
