import 'dart:convert';

import '../models/case_model.dart';
import '../utils/dak_court_match.dart';
import '../utils/case_identity.dart';
import '../utils/smart_parser_core.dart';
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
  static int _fullYear(String value) {
    final n = int.tryParse(value) ?? 0;
    if (value.length == 2) return n < 50 ? 2000 + n : 1900 + n;
    return n >= 1900 && n <= 2100 ? n : 0;
  }

  // Legacy records may store the year in the FIR field.
  static ({String number, int year, bool conflict}) _fir(CaseModel c) {
    final match = RegExp(r'^(\d+)(?:/(\d{2}|\d{4}))?$')
        .firstMatch(_number(c.crimeNo));
    if (match == null) return (number: '', year: 0, conflict: false);
    final suffix = match[2];
    final suffixYear = suffix == null ? 0 : _fullYear(suffix);
    final year = c.year >= 1900 && c.year <= 2100 ? c.year : 0;
    final conflict = (suffix != null && suffixYear == 0) ||
        (year != 0 && suffixYear != 0 && year != suffixYear);
    return (number: _number(match[1]!),
      year: conflict ? 0 : (year != 0 ? year : suffixYear),
      conflict: conflict);
  }

  static String _station(String value) => CaseIdentity.normalize(
      value.trim().replaceFirst(RegExp(
        r'^(?:थाना|पुलिस\s+स्टेशन|police\s+station|p\.?\s*s\.?)\s*[:：-]?\s+',
        caseSensitive: false), ''));

  static String _cnr(CaseModel c) {
    final key = CaseIdentity.normalize(c.cnrNo);
    return SmartParserCore.cnr(key)?.toLowerCase() ?? '';
  }

  static String _court(String value) {
    final raw = CaseIdentity.normalize(value);
    if (blank(value) || raw.startsWith('अन्य') || raw == 'other') return '';
    return DakCourtMatch.key(value);
  }

  static String _docket(String value) {
    if (blank(value)) return '';
    final raw = _number(value);
    final match = RegExp(r'^(\d+)/(\d{2}|\d{4})$').firstMatch(raw);
    if (match == null) return RegExp(r'\d').hasMatch(raw) ? raw : '';
    final year = _fullYear(match[2]!);
    return year == 0 ? raw : _number(match[1]!) + '/' + year.toString();
  }

  static bool _sameStation(CaseModel a, CaseModel b) =>
      !blank(a.thana) && !blank(b.thana) &&
      _station(a.thana).isNotEmpty && _station(a.thana) == _station(b.thana);
  static bool _sameCnr(CaseModel a, CaseModel b) =>
      _cnr(a).isNotEmpty && _cnr(a) == _cnr(b);

  static bool _differentDistrict(CaseModel a, CaseModel b) {
    final x = CaseIdentity.districts(a.remarks);
    final y = CaseIdentity.districts(b.remarks);
    return x.length == 1 && y.length == 1 && x.single != y.single;
  }

  static bool sameCourtDocket(CaseModel a, CaseModel b) =>
      !_differentDistrict(a,b) && _court(a.courtName).isNotEmpty &&
      _court(a.courtName) == _court(b.courtName) &&
      _docket(a.mukadmaNo).isNotEmpty &&
      _docket(a.mukadmaNo) == _docket(b.mukadmaNo);

  static bool sameFir(CaseModel a, CaseModel b) {
    final x = _fir(a), y = _fir(b);
    return !x.conflict && !y.conflict && x.year != 0 && x.year == y.year &&
        x.number.isNotEmpty && x.number == y.number && _sameStation(a,b) &&
        !CaseIdentity.districtConflict(a.remarks,b.remarks);
  }

  static bool distinct(CaseModel a, CaseModel b) {
    if (_sameCnr(a,b) || sameCourtDocket(a,b)) return false;
    final x = _cnr(a), y = _cnr(b);
    return (x.isNotEmpty && y.isNotEmpty && x != y) ||
        _differentDistrict(a,b);
  }

  static bool exact(CaseModel a, CaseModel b) {
    final x = _cnr(a), y = _cnr(b);
    if (x.isNotEmpty && y.isNotEmpty) return x == y;
    return sameFir(a,b) && sameCourtDocket(a,b);
  }

  static bool safeAutomaticMatch(CaseModel a, CaseModel b) {
    if (!exact(a,b) || identityConflict(a,b)) return false;
    if (_sameCnr(a,b)) return true;
    final x = CaseIdentity.districts(a.remarks), y = CaseIdentity.districts(b.remarks);
    return x.length == y.length && x.containsAll(y);
  }

  // A collision blocks insertion. It is not permission to merge.
  static bool potentialDuplicate(CaseModel a, CaseModel b) {
    if (_sameCnr(a,b) || sameCourtDocket(a,b)) return true;
    if (distinct(a,b)) return false;
    final x = _fir(a), y = _fir(b);
    if (x.number.isEmpty || x.number != y.number) return false;
    if (x.year != 0 && y.year != 0) return x.year == y.year;
    return _sameStation(a,b) || blank(a.thana) || blank(b.thana);
  }

  static List<CaseModel> candidates(CaseModel item, Iterable<CaseModel> cases) =>
      cases.where((c) => c.deletedAtUtc == null &&
          potentialDuplicate(item,c)).toList();

  static bool validIdentity(CaseModel item) =>
      RegExp(r'^[A-Za-z0-9]{16}$').hasMatch(item.cnrNo.trim()) ||
      (!blank(item.thana) && RegExp(r'^\d+$').hasMatch(item.crimeNo) &&
      item.year >= 1900 && item.year <= 2100);

  static bool identityConflict(CaseModel a, CaseModel b) {
    final x = _fir(a), y = _fir(b);
    final numberA = x.number.isEmpty ? _number(a.crimeNo) : x.number;
    final numberB = y.number.isEmpty ? _number(b.crimeNo) : y.number;
    final courtA = _court(a.courtName), courtB = _court(b.courtName);
    final docketA = _docket(a.mukadmaNo), docketB = _docket(b.mukadmaNo);
    return x.conflict || y.conflict ||
        (!blank(a.thana) && !blank(b.thana) && !_sameStation(a,b)) ||
        (!blank(a.crimeNo) && !blank(b.crimeNo) && numberA != numberB) ||
        (x.year != 0 && y.year != 0 && x.year != y.year) ||
        (a.year > 0 && b.year > 0 && a.year != b.year) ||
        CaseIdentity.districtConflict(a.remarks,b.remarks) ||
        (!blank(a.cnrNo) && !blank(b.cnrNo) &&
          CaseIdentity.normalize(a.cnrNo) != CaseIdentity.normalize(b.cnrNo)) ||
        (docketA.isNotEmpty && docketB.isNotEmpty && docketA != docketB) ||
        (courtA.isNotEmpty && courtB.isNotEmpty && courtA != courtB);
  }

  static bool canChooseExisting(CaseModel item, CaseModel candidate,
      List<CaseModel> matches) =>
      candidate.id != null && candidate.archivedAtUtc == null &&
      candidate.deletedAtUtc == null &&
      matches.any((c) => c.id == candidate.id) &&
      !identityConflict(item,candidate) &&
      (!matches.any((c) => exact(item,c)) || exact(item,candidate));

  // A separate case requires actual evidence, not merely different script
  // or a blank court number. The operator must explicitly review it.
  static bool _reviewablySeparate(CaseModel a, CaseModel b) {
    if (_sameCnr(a,b) || sameCourtDocket(a,b) || exact(a,b)) return false;
    if (distinct(a,b)) return true;
    final x = _fir(a), y = _fir(b);
    if (x.conflict || y.conflict || x.year == 0 || y.year == 0) return false;
    final sa = _station(a.thana), sb = _station(b.thana);
    final hindi = RegExp(r'[\u0900-\u097f]');
    if (!blank(a.thana) && !blank(b.thana) && sa.isNotEmpty && sb.isNotEmpty &&
        sa != sb && hindi.hasMatch(sa) == hindi.hasMatch(sb)) return true;
    final da = _docket(a.mukadmaNo), db = _docket(b.mukadmaNo);
    final numbered = RegExp(r'^\d+/\d{4}$');
    return _court(a.courtName).isNotEmpty &&
        _court(a.courtName) == _court(b.courtName) &&
        numbered.hasMatch(da) && numbered.hasMatch(db) && da != db;
  }

  static List<Object?> _identitySnapshot(CaseModel c) => [
    c.id, c.thana, c.crimeNo, c.year, c.cnrNo, c.mukadmaNo, c.courtName,
    CaseIdentity.districts(c.remarks).toList()..sort(),
    c.archivedAtUtc, c.deletedAtUtc,
  ];

  /// Transient approval tied to every candidate and the exact source identity.
  static String? separateApproval(CaseModel item, List<CaseModel> matches) {
    if (!validSourceIdentity(item) || matches.isEmpty ||
        !matches.every((c) => c.id != null && _reviewablySeparate(item,c))) {
      return null;
    }
    final sorted = [...matches]..sort((a,b) => a.id!.compareTo(b.id!));
    return jsonEncode([_identitySnapshot(item),
      for (final c in sorted) _identitySnapshot(c)]);
  }

  /// Shared by preview and the write transaction. An issue forbids insertion.
  static ({CaseModel? existing, String? issue}) resolve(
      CaseModel item, List<CaseModel> matches, {
      int? targetId, String? approvedSeparate, bool sameTableNewCase = false,
  }) {
    if (targetId != null) {
      final chosen = matches.where((c) => c.id == targetId).toList();
      if (chosen.length == 1 && canChooseExisting(item,chosen.single,matches)) {
        return (existing: chosen.single, issue: null);
      }
      return (existing: null, issue: 'चुना हुआ मुकदमा अब मेल नहीं खाता या आर्काइव है; दोबारा समीक्षा करें।');
    }
    if (matches.isEmpty) return (existing: null, issue: null);
    if (matches.length == 1) {
      final old = matches.single;
      if (old.id != null && old.archivedAtUtc == null &&
          (safeAutomaticMatch(item,old) ||
           (sameTableNewCase && sameBatchCase(item,old)))) {
        return (existing: old, issue: null);
      }
    }
    final approval = separateApproval(item,matches);
    if (approval != null && approvedSeparate == approval) {
      return (existing: null, issue: null);
    }
    return (existing: null,
      issue: 'संभावित समान मुकदमा — नया रिकॉर्ड रोका गया। सही पुराना मुकदमा चुनें या पहचान सुधारें।');
  }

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

  /// Contradictory hearing dates must be reviewed before any row from the
  /// matching import group can turn into an active hearing. A row with no
  /// supplied date does not contradict another one. Buckets avoid comparing
  /// every row against every other row in large import files.
  static Map<int,List<String>> batchHearingConflicts(
      Iterable<({CaseModel item,String sourceTable})> rows) {
    final entries=rows.toList(growable:false);
    final cnrGroups=<String,List<int>>{};
    final sameTable=<String,List<int>>{};
    final docketGroups=<String,Map<String,List<int>>>{};
    for(var i=0;i<entries.length;i++){
      final row=entries[i], item=row.item;
      if(!validSourceIdentity(item))continue;
      final cnr=_cnr(item);
      if(cnr.isNotEmpty)cnrGroups.putIfAbsent(cnr,()=>[]).add(i);
      final fir=_fir(item), station=_station(item.thana);
      if(fir.conflict||fir.number.isEmpty||fir.year==0||station.isEmpty)continue;
      final districts=CaseIdentity.districts(item.remarks).toList()..sort();
      final base=[station,fir.number,fir.year,districts];
      if(row.sourceTable.isNotEmpty){
        final key=jsonEncode([row.sourceTable,...base,
          CaseIdentity.normalize(item.cnrNo),
          CaseIdentity.normalize(item.mukadmaNo),
          CaseIdentity.normalize(item.courtName)]);
        sameTable.putIfAbsent(key,()=>[]).add(i);
      }
      final docket=_docket(item.mukadmaNo),court=_court(item.courtName);
      if(docket.isNotEmpty&&court.isNotEmpty){
        final key=jsonEncode([...base,docket,court]);
        docketGroups.putIfAbsent(key,()=>{}).putIfAbsent(cnr,()=>[]).add(i);
      }
    }
    final conflicts=<int,Set<String>>{};
    // The user needs representative dates, not an unbounded list copied
    // into every row of a large ambiguous file.
    const maxDates=8;
    Set<String> datesFor(List<int> indexes){
      final dates=<String>{};
      for(final i in indexes){
        final date=entries[i].item.nextDate;
        if(_validDate(date))dates.add(date);
        if(dates.length>=maxDates)break;
      }
      return dates;
    }
    void mark(List<int> indexes,Set<String> dates){
      if(dates.length<2)return;
      for(final i in indexes){
        final current=conflicts.putIfAbsent(i,()=>{});
        current.addAll(dates.where((date)=>!current.contains(date))
          .take(maxDates-current.length).toList(growable:false));
      }
    }
    for(final group in [...cnrGroups.values,...sameTable.values]){
      mark(group,datesFor(group));
    }
    for(final group in docketGroups.values){
      // Distinct explicit CNRs are separate. CNR-less rows can overlap an
      // explicit group, but never prove two different CNRs equal.
      final without=group['']??const <int>[];
      final unassignedDates=datesFor(without);
      final unassignedConflicts={...unassignedDates};
      for(final entry in group.entries){
        if(entry.key.isEmpty)continue;
        final dates={...datesFor(entry.value),...unassignedDates};
        mark(entry.value,dates);
        if(dates.length>=2) {
          unassignedConflicts.addAll(dates.where((date)=>!unassignedConflicts.contains(date))
            .take(maxDates-unassignedConflicts.length).toList(growable:false));
        }
      }
      mark(without,unassignedConflicts);
    }
    return {for(final e in conflicts.entries)e.key:e.value.toList()..sort()};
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
    if(get('crime_no').isNotEmpty&&(SmartParserCore.caseNumber(get('crime_no')) == null || get('crime_no').contains('/')))errors.add('FIR');
    if(get('cnr_no').isNotEmpty&&SmartParserCore.cnr(get('cnr_no')) == null)errors.add('CNR');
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

  static String? personPno(ImportedCasePerson person)=>LegalAliasParser.pno(person.name);

  static bool pnoNameConflict(Map<String,Object?> before,ImportedCasePerson incoming){
    final oldName=_text(before['name']);
    final oldPno=LegalAliasParser.pno(oldName),pno=personPno(incoming);
    return oldPno!=null&&oldPno==pno&&personNameKey(oldName)!=personNameKey(incoming.name);
  }

  /// Independent identities cannot borrow the same PNO within one role in a
  /// single source row, even if neither person is already in the register.
  static Set<({bool witness,String pno})> conflictingPersonPnos(
      Iterable<ImportedCasePerson> people){
    final names=<({bool witness,String pno}),Set<String>>{};
    for(final person in people){
      final pno=personPno(person);
      if(pno!=null){
        names.putIfAbsent((witness:person.witness,pno:pno),()=>{})
          .add(personNameKey(person.name));
      }
    }
    return {for(final e in names.entries) if(e.value.length>1)e.key};
  }

  /// Name match alone is not permission to overwrite or merge conflicting people.
  static bool personConflicts(Map<String, Object?> before, ImportedCasePerson incoming) {
    final a=LegalAliasParser.pno(_text(before['name'])),b=personPno(incoming);
    if((a!=null&&b!=null&&a!=b)||pnoNameConflict(before,incoming))return true;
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
    if (personConflicts(before,incoming)) return const {};
    final data = <String,Object?>{
      ...incoming.details.toMap(),
      if (incoming.witness) ...{
        'phone': incoming.phone, 'role': incoming.role,
        'exam_status': incoming.examStatus, 'testimony_date': incoming.testimonyDate,
        'summon_status':incoming.summonStatus,
      } else 'custody_status':incoming.custodyStatus,
    };
    final oldName=_text(before['name']);
    final newPno=LegalAliasParser.pno(incoming.name);
    final enriched=LegalAliasParser.withPno(oldName,newPno);
    return {for (final e in data.entries)
      if (blank(before[e.key]) && !blank(e.value) &&
          (e.key!='testimony_date'||_validDate(e.value.toString()))) e.key: e.value,
      if(incoming.approvePnoEnrichment && newPno!=null &&
          !RegExp(r'(?:^|\s)(?:P\s*\.?\s*N\s*\.?\s*[O0]\.?|पी\s*एन\s*ओ)(?=\s|[:：.\-–]|$)',
            caseSensitive:false).hasMatch(oldName) &&
          enriched.length<=120 &&
          personNameKey(oldName)==personNameKey(incoming.name) &&
          strongPerson(before,incoming))
        'name':enriched,
    };
  }
}

class CaseImportResult {
  const CaseImportResult({required this.inserted, required this.updated,
    required this.unchanged, required this.witnesses, required this.accused,
    required this.issues, this.drafts = 0});
  final int inserted, updated, unchanged, witnesses, accused, drafts;
  final List<String> issues;
}
