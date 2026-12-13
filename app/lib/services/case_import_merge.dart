import '../models/case_model.dart';
import '../utils/case_identity.dart';
import '../utils/constants.dart';
import '../utils/legal_alias_parser.dart';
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
      a.crimeNo.trim().isNotEmpty && _number(a.crimeNo) == _number(b.crimeNo) &&
      !CaseIdentity.districtConflict(a.remarks,b.remarks);
  static bool distinct(CaseModel a, CaseModel b) {
    final cnrA = CaseIdentity.normalize(a.cnrNo);
    final cnrB = CaseIdentity.normalize(b.cnrNo);
    if (cnrA.isNotEmpty && cnrB.isNotEmpty) return cnrA != cnrB;
    if(CaseIdentity.districtConflict(a.remarks,b.remarks))return true;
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
  // A missing source district cannot prove that two local case identities
  // are the same. Keep the match visible for explicit review.
  static bool safeAutomaticMatch(CaseModel a,CaseModel b) {
    if(!exact(a,b)||identityConflict(a,b))return false;
    if(!blank(a.cnrNo)&&CaseIdentity.normalize(a.cnrNo)==CaseIdentity.normalize(b.cnrNo))return true;
    final x=CaseIdentity.districts(a.remarks),y=CaseIdentity.districts(b.remarks);
    return x.length==y.length&&x.containsAll(y);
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
      (a.year>0&&b.year>0&&a.year!=b.year) ||
      CaseIdentity.districtConflict(a.remarks,b.remarks) ||
      (!blank(a.cnrNo)&&!blank(b.cnrNo)&&CaseIdentity.normalize(a.cnrNo)!=CaseIdentity.normalize(b.cnrNo)) ||
      (!blank(a.mukadmaNo)&&!blank(b.mukadmaNo)&&CaseIdentity.normalize(a.mukadmaNo)!=CaseIdentity.normalize(b.mukadmaNo)) ||
      (!blank(a.courtName)&&!blank(b.courtName)&&CaseIdentity.normalize(a.courtName)!=CaseIdentity.normalize(b.courtName));

  /// Within a single table only, identical incomplete FIR identities may
  /// represent several people. Never use this weak match across imports.
  static bool sameBatchCase(CaseModel a,CaseModel b) {
    if(!sameFir(a,b)||identityConflict(a,b))return false;
    if(CaseIdentity.normalize(a.cnrNo)!=CaseIdentity.normalize(b.cnrNo)||
       CaseIdentity.normalize(a.mukadmaNo)!=CaseIdentity.normalize(b.mukadmaNo)||
       CaseIdentity.normalize(a.courtName)!=CaseIdentity.normalize(b.courtName))return false;
    final x=CaseIdentity.districts(a.remarks),y=CaseIdentity.districts(b.remarks);
    return x.length==y.length&&x.containsAll(y);
  }

  /// An explicitly unknown outcome is not a conviction/acquittal or proof of
  /// pendency. It is eligible for date-based work until the user reviews it.
  static List<String> validateFields(Map<String,dynamic> map){
    String get(String key)=>(map[key]??'').toString().trim();
    final errors=<String>[];
    final year=get('year');
    if(year.isNotEmpty&&year!='0'){
      final n=int.tryParse(year);
      if(n==null||n<1900||n>2100)errors.add('अपराध वर्ष');
    }
    if(get('crime_no').isNotEmpty&&!RegExp(r'^\d+$').hasMatch(get('crime_no')))errors.add('FIR');
    if(get('cnr_no').isNotEmpty&&!RegExp(r'^[A-Za-z0-9]{16}$').hasMatch(get('cnr_no')))errors.add('CNR');
    if(get('remaining_witnesses').isNotEmpty&&!RegExp(r'^\d+$').hasMatch(get('remaining_witnesses')))errors.add('शेष गवाह');
    for(final key in ['next_date','chargesheet_date','cognizance_date','charge_frame_date','pairvi_done_date','pending_since_date']){
      if(get(key).isNotEmpty&&!_validDate(get(key)))errors.add(key);
    }
    final choices=<String,List<String>>{
      'case_stage':AppConstants.stages,'custody_status':AppConstants.custodyOptions,
      'summon_status':AppConstants.caseSummonStatuses,'disposal_status':AppConstants.disposalOptions,
      'file_category':AppConstants.fileCategories,'priority':['normal','high','low'],
    };
    for(final entry in choices.entries){
      if(get(entry.key).isNotEmpty&&!entry.value.contains(get(entry.key)))errors.add(entry.key);
    }
    if(const {'high','low'}.contains(get('priority'))&&blank(get('priority_reason')))errors.add('प्राथमिकता का कारण');
    return errors;
  }

  static bool validSourceIdentity(CaseModel item) =>
      validIdentity(item)&&CaseIdentity.districts(item.remarks).length<=1;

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
      if (const {'disposal_status','disposal_note'}.contains(key) &&
          AppConstants.disposalOptions.skip(1).contains(old.disposalStatus)) continue;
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

  /// PNO is strong evidence; phone or explicit matching father/relative
  /// plus the same name is corroboration. Bare names never gain confidence
  /// merely because the spelling matches.
  static String personNameKey(String name) =>
      ImportedCasePerson.key(LegalAliasParser.withoutPno(name));
  static bool possiblePerson(Map<String,Object?> before,ImportedCasePerson p) {
    final name=_text(before['name']);
    final a=LegalAliasParser.pno(name),b=LegalAliasParser.pno(p.name);
    return (a!=null&&b!=null&&a==b)||personNameKey(name)==personNameKey(p.name);
  }
  static bool strongPerson(Map<String,Object?> before,ImportedCasePerson p) {
    if(!possiblePerson(before,p)||personConflicts(before,p))return false;
    final a=LegalAliasParser.pno(_text(before['name'])),b=LegalAliasParser.pno(p.name);
    if(a!=null&&b!=null)return a==b;
    final father=_text(before['relative_name']);
    final relative=p.details.relativeName;
    final phone=_text(before['phone']);
    return (father.isNotEmpty&&relative.isNotEmpty&&
      ImportedCasePerson.key(father)==ImportedCasePerson.key(relative))||
      (p.witness&&phone.isNotEmpty&&p.phone.isNotEmpty&&phone==p.phone);
  }
  // An exact repeat of a bare name is skipped, not augmented with newly
  // guessed identity details. Differently identified people require review.
  static bool samePersonSnapshot(Map<String,Object?> before,ImportedCasePerson p) =>
      ImportedCasePerson.key(_text(before['name']))==p.identityKey &&
      p.details.toMap().entries.every((e)=>_text(before[e.key])==e.value) &&
      (!p.witness||(_text(before['phone'])==p.phone&&_text(before['role'])==p.role));

  /// Name match alone is not permission to overwrite or merge conflicting people.
  static bool personConflicts(Map<String, Object?> before, ImportedCasePerson incoming) {
    final a=LegalAliasParser.pno(_text(before['name'])),b=LegalAliasParser.pno(incoming.name);
    if(a!=null&&b!=null&&a!=b)return true;
    for (final e in incoming.details.toMap().entries) {
      if (e.value.isNotEmpty && !blank(before[e.key]) &&
          ImportedCasePerson.key(_text(before[e.key])) != ImportedCasePerson.key(e.value)) return true;
    }
    return incoming.witness && incoming.phone.isNotEmpty && !blank(before['phone']) &&
        _text(before['phone']) != incoming.phone;
  }

  static bool _validDate(String value) {
    final date=DateTime.tryParse(value);
    return date!=null&&RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)&&date.toIso8601String().substring(0,10)==value;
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
      if (blank(before[e.key]) && !blank(e.value) &&
          (e.key!='testimony_date'||_validDate(e.value.toString()))) e.key: e.value};
  }
}

class CaseImportResult {
  const CaseImportResult({required this.inserted, required this.updated,
    required this.unchanged, required this.witnesses, required this.accused,
    required this.issues, this.drafts = 0});
  final int inserted, updated, unchanged, witnesses, accused, drafts;
  final List<String> issues;
}
