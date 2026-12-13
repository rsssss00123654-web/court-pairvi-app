import '../models/case_model.dart';
import '../utils/case_identity.dart';
import 'case_import_people.dart';

/// Conservative identity and merge rules shared by review and transactional writes.
class CaseImportMerge {
  static String _text(Object? value) => (value ?? '').toString().trim();
  static String _number(Object? value) {
    final v = CaseIdentity.normalize(value).replaceAllMapped(
        RegExp(r'[०-९]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0966}');
    return RegExp(r'^\d+$').hasMatch(v) ? v.replaceFirst(RegExp(r'^0+(?=\d)'), '') : v;
  }
  static bool sameFir(CaseModel a, CaseModel b) =>
      a.year > 0 && a.year == b.year && a.thana.trim().isNotEmpty &&
      CaseIdentity.normalize(a.thana) == CaseIdentity.normalize(b.thana) &&
      a.crimeNo.trim().isNotEmpty && _number(a.crimeNo) == _number(b.crimeNo);
  static bool distinct(CaseModel a, CaseModel b) {
    final cnrA = CaseIdentity.normalize(a.cnrNo);
    final cnrB = CaseIdentity.normalize(b.cnrNo);
    if (cnrA.isNotEmpty && cnrB.isNotEmpty) return cnrA != cnrB;
    final noA = CaseIdentity.normalize(a.mukadmaNo);
    final noB = CaseIdentity.normalize(b.mukadmaNo);
    final courtA = CaseIdentity.normalize(a.courtName);
    final courtB = CaseIdentity.normalize(b.courtName);
    // Court transfers and differently formatted case numbers need review.
    return noA.isNotEmpty && noB.isNotEmpty && noA != noB &&
        courtA.isNotEmpty && courtA == courtB;
  }
  static bool exact(CaseModel a, CaseModel b) {
    final cnrA = CaseIdentity.normalize(a.cnrNo);
    final cnrB = CaseIdentity.normalize(b.cnrNo);
    if (cnrA.isNotEmpty && cnrB.isNotEmpty) return cnrA == cnrB;
    return sameFir(a,b) && a.mukadmaNo.trim().isNotEmpty &&
        CaseIdentity.normalize(a.mukadmaNo) == CaseIdentity.normalize(b.mukadmaNo) &&
        a.courtName.trim().isNotEmpty &&
        CaseIdentity.normalize(a.courtName) == CaseIdentity.normalize(b.courtName);
  }
  static List<CaseModel> candidates(CaseModel item, Iterable<CaseModel> cases) =>
      cases.where((c) => c.deletedAtUtc == null &&
          (exact(item,c) || (sameFir(item,c) && !distinct(item,c)))).toList();

  static bool validIdentity(CaseModel item) =>
      RegExp(r'^[A-Za-z0-9]{16}$').hasMatch(item.cnrNo.trim()) ||
      (!blank(item.thana) && RegExp(r'^\d+$').hasMatch(item.crimeNo) &&
      item.year >= 1900 && item.year <= 2100);

  static bool identityConflict(CaseModel a,CaseModel b) =>
      (!blank(a.thana)&&!blank(b.thana)&&CaseIdentity.normalize(a.thana)!=CaseIdentity.normalize(b.thana)) ||
      (!blank(a.crimeNo)&&!blank(b.crimeNo)&&_number(a.crimeNo)!=_number(b.crimeNo)) ||
      (a.year>0&&b.year>0&&a.year!=b.year);

  static bool blank(Object? value) =>
      const {'', '-', '--', '—', 'nil', 'null', 'n/a', 'na', 'नहीं', 'ना'}.contains(_text(value).toLowerCase());

  /// Append only genuinely new lines, preserving the existing text byte-for-byte.
  static String appendRemarks(String old, String incoming) {
    if (incoming.trim().isEmpty) return old;
    if (old.trim().isEmpty) return incoming;
    final seen = old.split(RegExp(r'\r?\n')).map((s) => s.trim()).toSet();
    final additions = incoming.split(RegExp(r'\r?\n'))
        .where((s) => s.trim().isNotEmpty && seen.add(s.trim())).toList();
    return additions.isEmpty ? old : '$old\n\n${additions.join('\n')}';
  }

  static Map<String, Object?> casePatch(CaseModel old, CaseModel incoming,
      Set<String> fields, {Map<String, Object?> approvedPrevious = const {}}) {
    final before = old.toMap(), after = incoming.toMap();
    final patch = <String, Object?>{};
    for (final key in fields) {
      if (!CaseModel.csvHeaders.contains(key) || key=='id') continue;
      if(const {'thana','crime_no','year'}.contains(key) &&
          !blank(before[key]) && before[key]!=0)continue;
      final value = after[key];
      if (blank(value) || value == 0 && key=='year' || value == before[key]) continue;
      if (key == 'remarks') {
        final merged = appendRemarks(old.remarks, incoming.remarks);
        if (merged != old.remarks) patch[key] = merged;
      } else if (blank(before[key]) || (key=='year' && before[key]==0) ||
          (approvedPrevious.containsKey(key) && approvedPrevious[key] == before[key] &&
            !const {'cnr_no','mukadma_no','court_name','disposal_status','disposal_note'}.contains(key))) {
        patch[key] = value;
      }
    }
    return patch;
  }

  /// Name match alone is not permission to overwrite or merge conflicting people.
  static bool personConflicts(Map<String, Object?> before, ImportedCasePerson incoming) {
    for (final e in incoming.details.toMap().entries) {
      if (e.value.isNotEmpty && !blank(before[e.key]) &&
          ImportedCasePerson.key(_text(before[e.key])) != ImportedCasePerson.key(e.value)) return true;
    }
    return incoming.witness && incoming.phone.isNotEmpty && !blank(before['phone']) &&
        _text(before['phone']) != incoming.phone;
  }

  static Map<String, Object?> personPatch(Map<String, Object?> before, ImportedCasePerson incoming) {
    final data = <String,Object?>{
      ...incoming.details.toMap(),
      if (incoming.witness) ...{
        'phone': incoming.phone, 'role': incoming.role,
        'exam_status': incoming.examStatus, 'testimony_date': incoming.testimonyDate,
        'summon_status':incoming.summonStatus,
      } else 'custody_status':incoming.custodyStatus,
    };
    return {for (final e in data.entries)
      if (blank(before[e.key]) && !blank(e.value)) e.key: e.value};
  }
}

class CaseImportResult {
  const CaseImportResult({required this.inserted, required this.updated,
    required this.unchanged, required this.witnesses, required this.accused,
    required this.issues, this.drafts = 0});
  final int inserted, updated, unchanged, witnesses, accused, drafts;
  final List<String> issues;
}
