import '../utils/printed_ocr_parser.dart';
import '../utils/legal_alias_parser.dart';
import '../utils/dak_court_match.dart';
import 'pairvi_ai.dart';
import 'case_parser_learning.dart';
import '../utils/smart_parser_core.dart';

/// Offline, single-case text entry. The user may paste a Markdown key/value
/// table or a comma-separated summons. Person-local labels are scoped to the
/// current person. No network, inferred identity, or persisted new fields.
class CaseTextResult {
  const CaseTextResult(this.proposal, this.warnings, {this.blocked = false, this.sourceText = ''});
  final PairviAiCase proposal;
  final List<String> warnings;
  final bool blocked;
  final String sourceText;
  bool get canFill => !blocked &&
      (proposal.fields.isNotEmpty || proposal.people.isNotEmpty);
}

class CaseTextEntry {
  static const maxChars = 30000;
  static const _aliases = <String, String>{
    'मुकदमा संख्या':'case_no','वाद संख्या':'case_no','case no':'case_no',
    'case number':'case_no','मुकदमा नंबर':'case_no','मुकदमा नं.':'case_no','अपराध संख्या':'crime_no','अपराध संख्या (fir)':'crime_no',
    'मु0अ0सं0':'crime_no','मुअसं':'crime_no','मु.अ.सं.':'crime_no','अपराध सं०':'crime_no','अपराध नंबर':'crime_no','fir no':'crime_no','fir':'crime_no',
    'अपराध वर्ष':'year','वर्ष':'year','year':'year','cnr':'cnr','cnr नंबर':'cnr','cnr संख्या':'cnr','cnr number':'cnr',
    'धारा':'sections','धाराएँ':'sections','अधिनियम और धाराएँ':'sections','sections':'sections',
    'थाना':'station','पुलिस स्टेशन':'station','police station':'station',
    'मुकदमे का थाना':'thana','अपराध का थाना':'thana',
    'न्यायालय':'court','न्यायालय का नाम':'court','court':'court',
    'कोर्ट संख्या':'court_number','न्यायालय संख्या':'court_number',
    'court number':'court_number','जनपद':'district','जिला':'district','district':'district',
    'वादी':'plaintiff','वादी का नाम':'plaintiff','पक्षकार':'parties','सरकार बनाम':'caption',
    'अभियुक्त का नाम':'accused','अभियुक्त':'accused','आरोपी का नाम':'accused',
    'accused name':'accused','नाम':'name','साक्षी का नाम':'witness','साक्षी':'witness',
    'गवाह का नाम':'witness','गवाह':'witness','witness name':'witness',
    'अभियुक्त के पिता का नाम':'father','साक्षी के पिता का नाम':'father','पिता का नाम':'father','पिता':'father','पुत्र':'son','पुत्री':'daughter',
    'पति का नाम':'husband','पति':'husband','पत्नी':'wife','माता का नाम':'mother',
    'ग्राम':'residence','गाँव':'residence','गांव':'residence','निवासी':'residence',
    'निवास':'residence','अभियुक्त का पता':'residence','साक्षी का पता':'residence','पता':'residence','साक्षी का थाना':'person_police_station',
    'साक्षी का जनपद':'person_district','साक्षी का जिला':'person_district',
    'अभियुक्त का मोबाइल नंबर':'phone','साक्षी का मोबाइल नंबर':'phone','मोबाइल नंबर':'phone','मोबाइल नम्बर':'phone','मोबाइल':'phone','फोन':'phone',
    'साक्षी का क्रम':'role','साक्षी की भूमिका':'role','pno':'pno',
    'तारीख पेशी':'next_date','नियत तिथि':'next_date','पेशी तिथि':'next_date','अग्रिम तिथि':'next_date','अगली पेशी':'next_date',
    'अगली तारीख':'next_date','पेशी दिनांक':'next_date','next hearing date':'next_date',
    'पेशी का समय':'time','समय':'time','पेशी का उद्देश्य':'stage',
    'केस स्टेज':'stage','कार्यवाही की स्थिति':'stage','स्टेज':'stage',
    'टिप्पणी':'remarks','पैरवी की टिप्पणी':'remarks','अगली कार्यवाही':'next_action',
    'अभियोजन अधिकारी':'officer','पैरोकार':'officer',
    'आरोपपत्र दिनांक':'chargesheet_date','आरोप पत्र दिनांक':'chargesheet_date',
    'न्यायालय में आरोप पत्र प्रेषित करने की दिनांक':'chargesheet_date',
    'संज्ञान दिनांक':'cognizance_date','न्यायालय संज्ञान दिनांक':'cognizance_date',
    'आरोप गठन दिनांक':'charge_date','आरोप तय दिनांक':'charge_date',
    'मुख्य परीक्षा':'chief_exam','प्रति परीक्षा':'cross_exam','जिरह':'cross_exam',
    'पुनः परीक्षा':'re_exam','शेष साक्षी':'remaining_witnesses','फाइल श्रेणी':'file_category',
    'मुकदमे के निस्तारण की स्थिति':'disposal_status','निस्तारण विवरण':'disposal_note',
  };
  static final _labels = _aliases.keys.toList()..sort((a,b) => b.length.compareTo(a.length));
  static final _labelPattern = _labels.map(RegExp.escape).join('|');
  // The Case form has no guarantor slot. Still recognize an explicitly
  // labelled role as a boundary so its facts cannot reach a previous person.
  static const _unsupportedRolePattern =
      r'(?:जमानतदार(?:ों|गण)?|प्रतिभू(?:गण)?|surety|sureties|guarantors?)(?=\s|[:：–—-]|$)';
  static final _unsupportedRole = RegExp(
    r'^(?:[0-9०-९]+[.)]\s*)?' + _unsupportedRolePattern,
    caseSensitive: false,
  );
  static final _boundary = RegExp(
    r'[,;，；]\s*(?=(?:' + _labelPattern +
      r')(?=\s|[:：]|$)|(?:[0-9०-९]+[.)]\s*)?' + _unsupportedRolePattern +
      r'|(?:सरकार|राज्य|state(?: government)?)\s+(?:बनाम|vs\.?)\s+)',
    caseSensitive: false);
  static final _labelled = RegExp(
    r'^(' + _labelPattern + r')(?:\s*[:：]\s*|\s+)(.+)$', caseSensitive: false);
  static final _caption = RegExp(
    r'^((?:सरकार|राज्य|state(?: government)?))\s+(?:बनाम|vs\.?)\s+(.+)$',
    caseSensitive: false);
  static final _courtPattern = RegExp(
    r'^(CJM|सीजेएम|ACJM|एसीजेएम)(?:\s*\([^)]*\))?(?:\s*[-–]?\s*(\d+))?(?:\s+(.+))?$',
    caseSensitive: false);

  static String _clean(String raw) => raw.trim()
    .replaceAll('**','').replaceAll('__','')
    .replaceFirst(RegExp(r'^\s*(?:#{1,6}\s*|\d+[.)]\s+|[-•]\s+)'), '')
    .replaceFirst(RegExp(r'[,;।]+$'), '').trim();

  static bool _missing(String raw) => PairviAiRegistry.missing(raw) ||
    const {'अंकित नहीं है','अंकित नहीं','दर्ज नहीं','नहीं दिया गया','नहीं है','उल्लेख नहीं है'}
      .contains(raw.trim());
  static String _name(String raw) => _clean(raw).replaceFirst(
    RegExp(r'^(?:श्रीमान|श्री|श्रीमती|सुश्री|mr\.?|mrs\.?)\s+', caseSensitive:false), '');
  static String _compact(String value) => PairviAiCase.compact(value);
  static bool _validName(String value) =>
    value.isNotEmpty && value.length <= 120 &&
    RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$').hasMatch(value) &&
    !RegExp(r'(?:सम्मन|समन|निर्देश|निर्धारित तारीख|न्यायालय|उपस्थित|आधार कार्ड|साक्षी का विवरण|पेशी)').hasMatch(value);

  static CaseTextResult parse(String input, {Map<String,String> learned = const {}}) {
    if (input.trim().isEmpty || input.length > maxChars) {
      return const CaseTextResult(PairviAiCase([],[]),
        ['एक मुकदमे का अधिकतम 30,000 अक्षरों का विवरण पेस्ट करें।'], blocked:true);
    }
    final fields = <String, PairviAiValue>{};
    final clashes = <String>{};
    final warnings = <String>{};
    final people = <_PersonText>[];
    final plaintiffs = <String>{}, accusedNames = <String>{};
    final courtBases = <String>{}, courtNumbers = <String>{};
    final caseDistricts = <String>{}, times = <String>{}, locations = <String>{};
    final remarkLines = <String>{};
    final unsupportedPersonLines = <String>{};
    _PersonText? person;
    String? personKind;
    bool personScope = false;
    bool personTable = false;
    bool unsupportedPerson = false;

    const relations = {'father':'पिता','son':'पुत्र','daughter':'पुत्री',
      'husband':'पति','wife':'पत्नी','mother':'माता'};
    const personFields = {
      'residence','person_police_station','person_district','phone','role','pno',
    };

    void add(String key, String raw, String source) {
      if (_missing(raw)) return;
      final value = key == 'next_date'
          ? SmartParserCore.isoDate(raw, shortYear:true)
          : (key == 'case_no' || key == 'crime_no')
            ? SmartParserCore.caseNumber(raw)
            : PairviAiRegistry.normalize(key, raw);
      if (value == null) {
        if (source.length <= 1000) remarkLines.add(source.trim());
        warnings.add(PairviAiRegistry.label(key) + ': मान स्पष्ट नहीं, स्वयं जाँचें।');
        return;
      }
      final old = fields[key];
      if (old != null && _compact(old.value) != _compact(value)) {
        clashes.add(key);
        warnings.add(PairviAiRegistry.label(key) + ': अलग मान मिले (' + old.value +
          ' / ' + value + ')।');
      } else {
        fields.putIfAbsent(key, () => PairviAiValue(key,value,source,0));
      }
    }

    void beginPerson(String kind, String raw, String source) {
      unsupportedPerson = false;
      personScope = true;
      personKind = kind;
      person = null;
      final value = _name(raw);
      if (_missing(value)) return;
      final identity = LegalAliasParser.parse(value);
      final name = identity?.name ?? value;
      if (!_validName(name)) {
        warnings.add('अभियुक्त/साक्षी का नाम स्पष्ट नहीं; स्वयं भरें।');
        return;
      }
      final item = _PersonText(kind,name,source);
      people.add(item);
      person = item;
      if (kind == 'accused') accusedNames.add(name);
      if (identity != null) {
        for (final e in <String,String?>{
          'relationship': identity.relationship,'relative_name':identity.relativeName,
          'residence':identity.residence,'person_police_station':identity.policeStation,
          'person_district':identity.district,
        }.entries) {
          if (e.value?.isNotEmpty == true) item.add(e.key,e.value!,source);
        }
      }
    }

    void newCaseScope() {
      person = null;
      personKind = null;
      personScope = false;
      personTable = false;
      unsupportedPerson = false;
    }

    void beginUnsupportedPerson(String source) {
      newCaseScope();
      unsupportedPerson = true;
      unsupportedPersonLines.add(source.trim());
      warnings.add('जमानतदार/प्रतिभू का विवरण व्यक्ति फ़ील्ड में नहीं भरा गया; मूल पाठ की समीक्षा करें।');
    }

    void consume(String key, String raw, String source) {
      final value = _clean(raw);
      if (_missing(value)) return;
      if (unsupportedPerson &&
          (key == 'name' || key == 'station' || key == 'district' ||
            relations.containsKey(key) || personFields.contains(key))) {
        unsupportedPersonLines.add(source.trim());
        return;
      }
      if (key == 'name') {
        if (personKind == null) {
          warnings.add('नाम का व्यक्ति प्रकार स्पष्ट नहीं; स्वयं जाँचें।');
        } else { beginPerson(personKind!,value,source); }
        return;
      }
      final explicitKind = RegExp(r'^(?:\|[ ]*)?(अभियुक्त|साक्षी)\s+(?:के पिता|का मोबाइल|का पता)')
          .firstMatch(_clean(source));
      if (explicitKind != null && person?.kind !=
          (explicitKind[1] == 'अभियुक्त' ? 'accused' : 'witness')) {
        warnings.add('व्यक्ति का स्पष्ट नाम/प्रकार नहीं मिला; विवरण स्वयं जाँचें।');
        remarkLines.add(source.trim());
        return;
      }
      if (key == 'witness' || key == 'accused') {
        beginPerson(key,value,source);
        return;
      }
      if (key == 'station' || key == 'district') {
        if (personScope) {
          if (person == null) {
            warnings.add('व्यक्ति का थाना/जनपद बिना स्पष्ट नाम के छोड़ा गया।');
          } else {
            person!.add(key == 'station' ? 'person_police_station' : 'person_district',value,source);
          }
        } else if (key == 'station') {
          add('thana',value,source);
        } else {
          caseDistricts.add(value);
        }
        return;
      }
      if (relations.containsKey(key)) {
        if (person != null) {
          person!.add('relationship',relations[key]!,source);
          person!.add('relative_name',value,source);
        } else {
          warnings.add('संबंधित व्यक्ति का नाम बिना स्पष्ट व्यक्ति के छोड़ा गया।');
        }
        return;
      }
      if (personFields.contains(key)) {
        if (person == null) {
          warnings.add('व्यक्ति का विवरण बिना स्पष्ट नाम के छोड़ा गया।');
          return;
        }
        if (key == 'phone') {
          final digits = PrintedOcrParser.digits(value).replaceAll(RegExp(r'\s+'), '');
          if (!RegExp(r'^\d{10}$').hasMatch(digits)) {
            warnings.add('मोबाइल नंबर स्पष्ट नहीं; स्वयं जाँचें।');
            return;
          }
          person!.add(key,digits,source);
        } else {
          person!.add(key,value,source);
        }
        return;
      }
      // Explicit case-level labels terminate the person block.
      newCaseScope();
      if (key == 'caption') {
        final caption = _caption.firstMatch('सरकार बनाम ' + value);
        if (caption != null) {
          plaintiffs.add(caption[1]!);
          beginPerson('accused',caption[2]!,source);
          newCaseScope();
        }
      } else if (key == 'plaintiff') {
        plaintiffs.add(value);
      } else if (key == 'court') {
        final match = _courtPattern.firstMatch(PrintedOcrParser.digits(value));
        if (match != null) {
          final base = DakCourtMatch.key(match[1]!).toUpperCase();
          courtBases.add(base);
          if (match[2] != null) courtNumbers.add(match[2]!);
          if (match[3]?.trim().isNotEmpty == true) locations.add(match[3]!.trim());
        } else {
          courtBases.add(value);
        }
      } else if (key == 'court_number') {
        final number = PrintedOcrParser.digits(value);
        if (RegExp(r'^\d{1,4}$').hasMatch(number)) courtNumbers.add(number);
        else warnings.add('कोर्ट संख्या स्पष्ट नहीं है।');
      } else if (key == 'crime_no') {
        final normalized = SmartParserCore.caseNumber(value);
        if (normalized == null) {
          warnings.add('अपराध संख्या स्पष्ट नहीं है।');
          remarkLines.add(source.trim());
          return;
        }
        final pieces = normalized.split('/');
        add('crime_no',pieces.first,source);
        if (pieces.length == 2 && pieces.last.length == 4) {
          add('year',pieces.last,source);
        } else if (pieces.length == 2) {
          warnings.add('चार अंकों का अपराध वर्ष स्वयं जाँचें।');
          remarkLines.add(source.trim());
        }
      } else if (key == 'time') {
        times.add(value);
      } else if (key == 'remarks') {
        remarkLines.add(value);
      } else {
        add(key,value,source);
      }
    }

    for (final original in input.split(RegExp(r'\r?\n'))) {
      final line = _clean(original);
      if (line.isEmpty) continue;
      final heading = RegExp(r'^(साक्षी|गवाह|अभियुक्त)\s*(?:का|के)?\s*विवरण\s*[:：]?$').firstMatch(line);
      if (heading != null) {
        newCaseScope();
        person = null; personScope = true; personTable = true;
        personKind = heading[1] == 'अभियुक्त' ? 'accused' : 'witness';
        continue;
      }
      if (line.contains('|')) {
        final cells = line.split('|').map(_clean).toList();
        if (cells.isNotEmpty && cells.first.isEmpty) cells.removeAt(0);
        if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
        if (cells.isNotEmpty && _unsupportedRole.hasMatch(cells.first)) {
          beginUnsupportedPerson(cells.where((cell) => cell.isNotEmpty).join(': '));
          continue;
        }
        if (cells.length == 2) {
          final label = cells.first.toLowerCase().replaceFirst(RegExp(r'[:：]$'),'').trim();
          final key = _aliases[SmartParserCore.label(label)] ?? CaseParserLearning.field(label,learned);
          if (key != null) {
            final scoped = personTable || key == 'witness';
            consume(key,cells.last,original);
            if (key == 'accused' || key == 'witness') {
              personTable = scoped;
              personScope = scoped;
            }
          } else if (label.isNotEmpty && !_missing(cells.last) &&
              !RegExp(r'^[-: ]+$').hasMatch(label) &&
              !const {'विवरण','फ़ील्ड','फील्ड','प्राप्त जानकारी','field','label'}.contains(label)) {
            (unsupportedPerson ? unsupportedPersonLines : remarkLines)
                .add('$label: ${cells.last}');
          }
        }
        continue;
      }
      for (final rawPart in line.split(_boundary)) {
        final part = _clean(rawPart);
        if (part.isEmpty) continue;
        if (_unsupportedRole.hasMatch(part)) {
          beginUnsupportedPerson(part);
          continue;
        }
        if (RegExp(r'^साक्षी\s*(?:सम्मन|समन)\s*$',caseSensitive:false).hasMatch(part)) {
          newCaseScope(); continue;
        }
        if (RegExp(r'^(?:निर्देश|नोट)\s*[:：]').hasMatch(part)) {
          newCaseScope(); continue;
        }
        final caption = _caption.firstMatch(part);
        if (caption != null) {
          newCaseScope();
          plaintiffs.add(caption[1]!);
          beginPerson('accused',caption[2]!,part);
          newCaseScope();
          continue;
        }
        final match = _labelled.firstMatch(part);
        if (match != null) {
          consume(_aliases[match[1]!.toLowerCase()]!,match[2]!,part);
        } else {
          final pair = CaseParserLearning.explicit(part,learned);
          if (pair != null && !_missing(pair.value)) {
            final key = _aliases[SmartParserCore.label(pair.label)] ??
                CaseParserLearning.field(pair.label,learned);
            if (key != null) consume(key,pair.value,part);
            else (unsupportedPerson ? unsupportedPersonLines : remarkLines).add(part);
          } else if (unsupportedPerson) {
            unsupportedPersonLines.add(part);
          }
        }
      }
    }
    if (courtBases.length > 1 || courtNumbers.length > 1) {
      clashes.add('court'); warnings.add('अलग न्यायालय/कोर्ट संख्या मिली; एक मुकदमे का पाठ दें।');
    } else if (courtBases.length == 1) {
      final court = courtBases.single;
      final number = courtNumbers.isEmpty ? '' : courtNumbers.single;
      // Retain an explicit non-standard court name; append a separately
      // labelled number only if it is not already present.
      final result = number.isEmpty || court.endsWith('-' + number) ? court : court + '-' + number;
      add('court',result,result);
    } else if (courtNumbers.isNotEmpty) {
      warnings.add('कोर्ट संख्या मिली लेकिन न्यायालय का नाम नहीं।');
    }
    if (plaintiffs.length > 1) {
      clashes.add('parties');
      warnings.add('एक से अधिक वादी मिले; पक्षकार स्वयं जाँचें।');
    } else if (plaintiffs.length == 1 && accusedNames.isNotEmpty) {
      add('parties',plaintiffs.single + ' बनाम ' + accusedNames.join(', '),input);
    }
    if (caseDistricts.length == 1) remarkLines.add('जनपद: ' + caseDistricts.single);
    if (caseDistricts.length > 1) warnings.add('अलग जनपद मिले; टिप्पणी में नहीं भरा गया।');
    if (locations.length == 1 && !caseDistricts.contains(locations.single)) {
      remarkLines.add('न्यायालय स्थान: ' + locations.single);
    }
    if (times.length == 1) remarkLines.add('पेशी का समय: ' + times.single);
    if (times.length > 1) warnings.add('अलग पेशी समय मिले; स्वयं जाँचें।');
    // Keep unsupported facts clearly labelled for review; they alone must
    // not create an otherwise empty case draft. The full original stays in
    // sourceText, even when no additional comment can be proposed.
    if (unsupportedPersonLines.isNotEmpty &&
        (fields.keys.any((key) => !clashes.contains(key)) ||
            people.any((item) => !item.conflict))) {
      remarkLines.add('जमानतदार/प्रतिभू (स्वयं जाँचें):\n' +
          unsupportedPersonLines.join('\n'));
    }
    if (remarkLines.isNotEmpty) {
      final remarks = remarkLines.join('\n');
      fields['remarks'] = PairviAiValue('remarks',remarks,remarks,0);
    }

    final merged = <String,_PersonText>{};
    for (final p in people) {
      final key = p.kind + '|' + _compact(p.name);
      final old = merged[key];
      if (old == null) {
        merged[key] = p;
      } else {
        old.conflict |= p.conflict;
        for (final v in p.details.values) { old.add(v.key,v.value,v.evidence); }
      }
    }
    for (final p in merged.values.where((p) => p.conflict)) {
      warnings.add(p.name + ': अलग व्यक्तिगत विवरण मिले; इस व्यक्ति को स्वयं जाँचकर जोड़ें।');
    }
    final blocked = clashes.any((key) => PairviAiRegistry.identityFields.contains(key) ||
      key == 'court' || key == 'parties');
    if (blocked) warnings.add('पहचान में विरोध है। एक सही मुकदमे की जानकारी रखकर फिर पहचानें।');
    final proposed = PairviAiCase([
      for (final v in fields.values) if (!clashes.contains(v.key)) v,
    ], [
      for (final p in merged.values) if (!p.conflict)
        PairviAiPerson(p.kind,PairviAiValue('name',p.name,p.evidence,0),
          List.unmodifiable(p.details.values)),
    ]);
    return CaseTextResult(proposed,List.unmodifiable(warnings),blocked:blocked,sourceText:input);
  }
}

class _PersonText {
  _PersonText(this.kind,this.name,this.evidence);
  final String kind,name,evidence;
  final details = <String,PairviAiValue>{};
  bool conflict = false;
  void add(String key,String raw,String source) {
    final value = raw.trim();
    if (value.isEmpty || value.length > 500) return;
    final old = details[key];
    if (old != null && PairviAiCase.compact(old.value) != PairviAiCase.compact(value)) {
      // A labelled father and an explicit son/daughter of the same person
      // are compatible. Never infer a person's gender from a name.
      if (key == 'relationship' && old.value == 'पिता' &&
          const {'पुत्र','पुत्री'}.contains(value)) {
        details[key] = PairviAiValue(key,value,source,0);
        return;
      }
      if (key == 'relationship' && value == 'पिता' &&
          const {'पुत्र','पुत्री'}.contains(old.value)) return;
      conflict = true;
      return;
    }
    details.putIfAbsent(key,() => PairviAiValue(key,value,source,0));
  }
}
