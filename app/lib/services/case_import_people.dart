import '../models/person_details.dart';
import '../utils/legal_alias_parser.dart';
import '../utils/smart_parser_core.dart';

/// A reviewable candidate, not evidence of service or testimony.
class ImportedCasePerson {
  const ImportedCasePerson({
    required this.witness, required this.name,
    this.details = const PersonDetails(), this.phone = '', this.role = '',
    this.examStatus = '', this.testimonyDate = '', this.summonStatus = '', this.custodyStatus = '', this.linkedToCaseDate = false, this.approvePnoEnrichment = false,
  });
  final bool witness;
  final String name, phone, role, examStatus, testimonyDate, summonStatus, custodyStatus;
  final PersonDetails details;
  // Preview provenance only; no extra database column.
  final bool linkedToCaseDate;
  // Explicit UI review, scoped to this person and never stored in the database.
  final bool approvePnoEnrichment;

  ImportedCasePerson withPnoReview(bool approved) => ImportedCasePerson(
    witness:witness,name:name,details:details,phone:phone,role:role,
    examStatus:examStatus,testimonyDate:testimonyDate,summonStatus:summonStatus,
    custodyStatus:custodyStatus,linkedToCaseDate:linkedToCaseDate,
    approvePnoEnrichment:approved && LegalAliasParser.pno(name)!=null,
  );

  static String? normalizedPhone(String raw) {
    var digits = SmartParserCore.digits(raw.trim())
        .replaceAll(RegExp(r'[\s()-]'), '');
    if (digits.startsWith('+91')) digits=digits.substring(3);
    else if (digits.length==12 && digits.startsWith('91')) digits=digits.substring(2);
    else if (digits.length==11 && digits.startsWith('0')) digits=digits.substring(1);
    return RegExp(r'^[0-9]{10}$').hasMatch(digits) ? digits : null;
  }

  static String? normalizedPno(String raw) {
    final digits = SmartParserCore.digits(raw.trim()).replaceFirst(
      RegExp(r'^(?:P\s*\.?\s*N\s*\.?\s*[O0]\.?|पी\s*एन\s*ओ)\s*[:：.\-–]?\s*',
          caseSensitive:false),'');
    return RegExp(r'^[0-9]{6,12}$').hasMatch(digits) ? digits : null;
  }

  static String key(String value) => value.toLowerCase().replaceAll(RegExp(r'[\s.,:;।]+'), '');
  String get identityKey => key(name);
  String get reviewText => details.combined(name);
  ImportedCasePerson withTestimonyDate(String date,{bool linked = false}) => ImportedCasePerson(
    witness: witness, name: name, details: details, phone: phone, role: role,
    examStatus: examStatus, testimonyDate: date, summonStatus:summonStatus,custodyStatus:custodyStatus,linkedToCaseDate:linked,
    approvePnoEnrichment:approvePnoEnrichment,
  );

  static List<String>? alignedValues(String source,int count){
    if(count<=0)return null;
    final lines=source.trim().split(RegExp(r'\r?\n')).where((v)=>v.trim().isNotEmpty).toList();
    if(count==1&&lines.length==1){
      return [lines.single.replaceFirst(RegExp(r'^\s*[1१][.)]\s*'),'').trim()];
    }
    if(lines.length!=count)return null;
    final values=<String>[];
    for(var i=0;i<count;i++){
      final mark=RegExp(r'^\s*([0-9०-९]+)[.)]\s*(.*)$').firstMatch(lines[i]);
      if(mark==null||int.tryParse(SmartParserCore.digits(mark[1]!))!=i+1)return null;
      values.add(mark[2]!.trim());
    }
    return values;
  }

  ImportedCasePerson withSeparateFields({
    String relationship='',String relativeName='',String residence='',
    String policeStation='',String district='',String phone='',String pno='',String role='',
    String exam='',String summon='',String custody='',String testimonyDate='',
  }){
    String fill(String previous,String raw){
      if(previous.isNotEmpty)return previous;
      final value=raw.trim();
      return const {'','-','—','nil','null','n/a','अज्ञात'}.contains(value.toLowerCase())?'':value;
    }
    final embeddedPno = LegalAliasParser.pno(name);
    final suppliedPno = normalizedPno(pno);
    final pnoConflict = embeddedPno!=null && suppliedPno!=null && embeddedPno!=suppliedPno;
    final suppliedPhone = normalizedPhone(phone);
    final phoneConflict = this.phone.isNotEmpty && suppliedPhone!=null && this.phone!=suppliedPhone;
    return ImportedCasePerson(witness:witness,
      name:pnoConflict ? LegalAliasParser.withoutPno(name) : embeddedPno!=null
          ? name : LegalAliasParser.withPno(name,suppliedPno),
      details:PersonDetails(
        relationship:fill(details.relationship,relationship),
        relativeName:fill(details.relativeName,relativeName),
        residence:fill(details.residence,residence),
        policeStation:fill(details.policeStation,policeStation),
        district:fill(details.district,district),
      ),
      phone:phoneConflict ? '' : fill(this.phone,suppliedPhone??''),
      role:fill(this.role,role),
      examStatus:fill(examStatus,const {'परीक्षित','अपरीक्षित','जिरह जारी'}.contains(exam)?exam:''),
      summonStatus:fill(summonStatus,const {'लंबित','समन जारी','तामील','BW जारी','NBW जारी','गवाही पूर्ण'}.contains(summon)?summon:''),
      custodyStatus:fill(custodyStatus,const {'ज़मानत पर','जेल में','फरार / वांछित','हाज़िरी माफ़ी'}.contains(custody)?custody:''),
      testimonyDate:fill(this.testimonyDate,testimonyDate), linkedToCaseDate:linkedToCaseDate,
    );
  }

  static List<String> _parts(String value) {
    final text = value.replaceAll(RegExp(r'[\r\n]+'), '\n').trim();
    final marks = RegExp(r'(?:^|[\s,;])([0-9०-९]{1,2})\s*([.)\-।:]|\s+)(?=\s*[\u0900-\u097fA-Za-z])').allMatches(text).toList();
    final chosen = <RegExpMatch>[];
    var expected = 1;
    for (final mark in marks) {
      final n = int.tryParse(SmartParserCore.digits(mark[1]!));
      if (n == expected) { chosen.add(mark); expected++; }
    }
    if (chosen.length >= 2 && chosen.first.start == 0) {
      return [
        for (var i = 0; i < chosen.length; i++)
          text.substring(chosen[i].end, i+1 < chosen.length ? chosen[i+1].start : text.length)
              .trim().replaceFirst(RegExp(r'[,;]\s*$'), ''),
      ];
    }
    if (text.contains('\n') || text.contains(';')) return text.split(RegExp(r'[\n;]+'));
    final comma = text.split(',');
    final marker = RegExp(r'\b[swd]/o\b|पुत्र|पुत्री|पत्नी',caseSensitive:false);
    if(comma.length>1&&comma.where(marker.hasMatch).length>=2){
      final result=<String>[];
      for(final segment in comma){
        final part=segment.trim();
        if(part.isEmpty)continue;
        if(result.isEmpty||marker.hasMatch(part)){
          result.add(part);
        }else{
          result[result.length-1]='${result.last}, $part';
        }
      }
      return result;
    }
    return [text];
  }

  static List<ImportedCasePerson> parse(String source, {required bool witness}) {
    final list = <ImportedCasePerson>[];
    for (final part in _parts(source)) {
      var raw = part.trim().replaceFirst(RegExp(r'^[\s,.\-]+'), '')
          .replaceFirst(RegExp(r'^[0-9०-९]{1,2}\s*[.)\-।:]\s*'), '').trim();
      if (raw.isEmpty || raw.length > 500 ||
          RegExp(r'^(?:[-—]+|nil|null|n/?a|नहीं|ना|निल|अज्ञात)$', caseSensitive: false).hasMatch(raw) ||
          RegExp(r'फाइल|पत्रावली|नहीं मिल|नही मिल|अज्ञात व्यक्ति|व्यक्ति नाम पता अज्ञात|तहत\s*313|^[0-9०-९]+$|^कुल\s*[0-9०-९]+|^[0-9०-९]+\s*(?:अभियुक्त|गवाह|साक्षी)$').hasMatch(raw)) continue;
      // Strip every explicitly labelled phone span before person/address
      // parsing. Do not guess a phone from an unlabelled number or from PNO.
      final labelledPhone = RegExp(
        r'(?:^|[\s,;])(?:(?:मोबाइल|फोन)(?:\s*(?:नंबर|नम्बर))?|मो[०0.]?|(?:mobile|phone)(?:\s+(?:no\.?|number))?)'
        r'\s*[:：.\-]?\s*((?:\+?[9९][1१][ \t-]*)?(?:[0०](?=[0-9०-९]{10}))?'
        r'(?:[0-9०-९]{5}[ \t-]?[0-9०-९]{5}|[0-9०-९]+))(?![0-9०-९])',
        caseSensitive:false,
      );
      final phones = labelledPhone.allMatches(raw)
          .map((match)=>normalizedPhone(match[1]!)).whereType<String>().toSet();
      final phone = witness && phones.length==1 ? phones.single : '';
      raw = raw.replaceAll(labelledPhone,' ').trim();
      final exam = witness && RegExp(r'(?:[-–:]\s*)?(?:गवाही पूर्ण|गवाही हो गई|गवाही हुई|गवाही हूई|परीक्षित|परिक्षित)\s*$').hasMatch(raw) &&
          !RegExp(r'अपरीक्षित|अपरिक्षित|नहीं|नही|न हुई').hasMatch(raw) ? 'परीक्षित' : '';
      if (exam.isNotEmpty) raw = raw.replaceFirst(RegExp(r'\s*[-–:]?\s*(गवाही पूर्ण|गवाही हो गई|गवाही हुई|गवाही हूई|परीक्षित|परिक्षित)\s*$'), '').trim();
      final roleMatch = RegExp(r'^(?:PW\s*[-.]?\s*\d+|उ[०0.]\s*नि[०0.]|हे[०0.]\s*का[०0.]|का[०0.]|नि[०0.]|कां[०0.]|आरक्षी|उपनिरीक्षक)(?=\s)', caseSensitive: false).firstMatch(raw);
      final role = witness ? roleMatch?.group(0) ?? '' : '';
      if (roleMatch != null && roleMatch.group(0)!.toUpperCase().startsWith('PW')) raw = raw.substring(roleMatch.end).trim();
      final pno = LegalAliasParser.pno(raw);
      // A comma before an explicitly labelled address is punctuation, not a person.
      final cleanIdentity=LegalAliasParser.withoutPno(raw)
          .replaceAll(RegExp(r',\s*(?=निवासी|थाना|जनपद|r/o|p/s)',caseSensitive:false),' ');
      final identity = LegalAliasParser.parse(cleanIdentity);
      var name = identity?.name ?? cleanIdentity;
      if (identity == null) {
        final marker = RegExp(r'\s+(?:पुत्री|पुत्र|पत्नी|पिता|निवासी|नि[०0.]|थाना|जनपद|[swd]/o|r/o|p/s|पता)(?=\s|:)', caseSensitive: false).firstMatch(cleanIdentity);
        if (marker != null) name = cleanIdentity.substring(0, marker.start).trim();
        if (name.contains(',')) name = name.split(',').first.trim();
      }
      name = name.replaceFirst(RegExp(r'\s+आदि$'), '').trim();
      if (name.isEmpty || name.length > 120 ||
          !RegExp(r'[\u0900-\u097fA-Za-z]').hasMatch(name) ||
          RegExp(r'^(?:गवाह|साक्षी|अभियुक्त|अज्ञात|पता|नाम)$').hasMatch(name)) continue;
      final details = PersonDetails(
        relationship: identity?.relationship ?? '', relativeName: identity?.relativeName ?? '',
        residence: identity?.residence ?? '', policeStation: identity?.policeStation ?? '',
        district: identity?.district ?? '',
      );
      final person = ImportedCasePerson(witness: witness,
        name: LegalAliasParser.withPno(name, pno), details: details,
        role: role, phone: phone, examStatus: exam);
      if (!list.any((p) => p.identityKey == person.identityKey &&
          p.reviewText == person.reviewText && p.phone == person.phone)) list.add(person);
    }
    return list;
  }
}
