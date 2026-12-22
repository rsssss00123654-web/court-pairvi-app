import '../utils/parser_person_match.dart';
import '../utils/parser_conflicts.dart';
import '../utils/universal_parser_labels.dart';
import '../utils/printed_ocr_parser.dart';
import '../utils/legal_alias_parser.dart';
import '../utils/dak_court_match.dart';
import 'pairvi_ai.dart';
import 'case_parser_learning.dart';
import '../utils/smart_parser_core.dart';
import '../utils/flexible_paste_text.dart';
import '../utils/secure_settings.dart';
part 'case_text_scalar_fields.dart';
part 'case_text_learning_labels.dart';

/// Offline, single-case text entry. The user may paste a Markdown key/value
/// table or a comma-separated summons. Person-local labels are scoped to the
/// current person. No network, inferred identity, or persisted new fields.
class CaseTextResult {
  const CaseTextResult(this.proposal, this.warnings, {this.blocked = false, this.sourceText = '', this.teachable = const [], this.requestAi = false});
  final PairviAiCase proposal;
  final List<String> warnings;
  final bool blocked;
  final bool requestAi;
  final String sourceText;
  final List<({String label, String value})> teachable;
  bool get canFill => !blocked &&
      (proposal.fields.isNotEmpty || proposal.people.isNotEmpty);
}

class CaseTextEntry {
  static const maxChars = 30000;
  static const _aliases = <String, String>{
    ...UniversalParserLabels.commonFields,
    ...UniversalParserLabels.caseFields,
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
    'साक्षी संख्या':'witness_number','साक्षी क्रमांक':'witness_number',
    'अभियुक्त संख्या':'accused_number','अभियुक्त क्रमांक':'accused_number','accused number':'accused_number','आरोपी संख्या':'accused_number',
    'गवाह संख्या':'witness_number','witness number':'witness_number','witness no':'witness_number',
    'कुल साक्षियों की संख्या':'witness_total','कुल साक्षी संख्या':'witness_total',
    'total witnesses':'witness_total',
    'स्थायी पता':'permanent_address','स्थायी निवास':'permanent_address',
    'permanent address':'permanent_address','वर्तमान पता':'residence','current address':'residence',
    'साक्ष्य का प्रकार':'witness_evidence_type','साक्षी का प्रकार':'witness_evidence_type',
    'type of evidence':'witness_evidence_type','evidence type':'witness_evidence_type',
    'pno no.':'pno','पी.एन.ओ. नंबर':'pno','पिता का पूरा नाम':'father','father’s name':'father',
    'witness address':'residence','present address':'residence','designation name':'role',
    'sakshi sankhya':'witness_number','sthai pata':'permanent_address','साक्षी का पूर्ण नाम':'witness',
    'pno नंबर':'pno','pno नम्बर':'pno','pno संख्या':'pno','pno number':'pno',
    'पदनाम':'role','designation':'role',
    'तारीख पेशी':'next_date','नियत तिथि':'next_date','पेशी तिथि':'next_date','अग्रिम तिथि':'next_date','अगली पेशी':'next_date',
    'अगली तारीख':'next_date','पेशी दिनांक':'next_date','next hearing date':'next_date',
    'पेशी का समय':'time','समय':'time','पेशी का उद्देश्य':'stage',
    'केस स्टेज':'stage','कार्यवाही की स्थिति':'stage','स्टेज':'stage',
    'टिप्पणी':'remarks','पैरवी की टिप्पणी':'remarks','अगली कार्यवाही':'next_action',
    'अभियोजन अधिकारी':'officer','पैरोकार':'officer',
    'आरोपपत्र दिनांक':'review_only','आरोप पत्र दिनांक':'review_only',
    'आरोप पत्र की तिथि':'review_only','आरोप-पत्र की तिथि':'review_only',
    'आरोप पत्र की तारीख':'review_only','आरोप-पत्र दिनांक':'review_only',
    'आरोप पत्र संख्या':'review_only','आरोपपत्र संख्या':'review_only',
    'आरोप पत्र हस्ताक्षर दिनांक':'review_only','एफआईआर दिनांक':'review_only',
    'एफआईआर की तिथि':'review_only','घटना दिनांक':'review_only',
    'घटना की तिथि':'review_only','मुकदमा पंजीकरण दिनांक':'review_only',
    'आरोप पत्र प्रेषित दिनांक':'chargesheet_date',
    'आरोप पत्र प्रेषण दिनांक':'chargesheet_date',
    'आरोपपत्र प्रेषित दिनांक':'chargesheet_date',
    'न्यायालय में आरोप पत्र प्रेषित करने की दिनांक':'chargesheet_date',
    'न्यायालय में आरोप पत्र प्रेषित करने की तिथि':'chargesheet_date',
    'chargesheet dispatch date':'chargesheet_date',
    'charge sheet dispatch date':'chargesheet_date',
    'संज्ञान दिनांक':'cognizance_date','न्यायालय संज्ञान दिनांक':'cognizance_date',
    'आरोप गठन दिनांक':'charge_date','आरोप तय दिनांक':'charge_date',
    'मुख्य परीक्षा':'chief_exam','प्रति परीक्षा':'cross_exam','जिरह':'cross_exam',
    'पुनः परीक्षा':'re_exam','शेष साक्षी':'remaining_witnesses','फाइल श्रेणी':'file_category',
    'मुकदमे के निस्तारण की स्थिति':'disposal_status','निस्तारण विवरण':'disposal_note',
    'मुकदमा सं':'case_no','मुकदमा सं.':'case_no','मुकदमा सं०':'case_no',
    'वाद सं':'case_no','वाद सं.':'case_no','केस नं':'case_no','केस नंबर':'case_no',
    'अपराध सं':'crime_no','अपराध सं.':'crime_no','एफआईआर':'crime_no',
    'मु०अ०सं०':'crime_no','मु.अ.सं':'crime_no','मु अ सं':'crime_no',
    'कोर्ट नं':'court_number','कोर्ट नं.':'court_number','कोर्ट':'court',
    'धाराएं':'sections','u/s':'sections','पीएस':'station','पी.एस.':'station',
    'आरोपी':'accused','मुल्जिम':'accused','accused':'accused','witness':'witness',
    'name':'name','पूरा नाम':'name','नाम व पता':'name','नाम एवं पता':'name',
    'साक्षी का नाम व पता':'witness','गवाह का नाम व पता':'witness',
    'अभियुक्त का नाम व पता':'accused','नाम व विवरण':'name',
    'नाम / पद':'name','नाम व पद':'name','नाम एवं पद':'name','full name':'name',
    'father name':'father',
    'husband name':'husband','माता':'mother','पिता/पति का नाम':'relative_name',
    'पिता/पति':'relative_name','संबंध':'relationship','रिश्ता':'relationship',
    'relative name':'relative_name','relationship':'relationship',
    'address':'residence','पूरा पता':'residence',
    'मो.':'phone','मो०':'phone','मोबाइल नं':'phone','मोबाइल नं.':'phone',
    'mobile':'phone','mobile no':'phone','phone':'phone','पद':'role',
    'साक्षी क्रम':'role','भूमिका':'role',
    'पीएनओ':'pno','पी एन ओ':'pno','पी.एन.ओ.':'pno','पीएनओ संख्या':'pno',
    'पीएनओ नंबर':'pno','pno no':'pno','p.n.o.':'pno',
    'पेशी':'next_date','पेशी की तारीख':'next_date','पेशी की तिथि':'next_date',
    'अगली तिथि':'next_date','अगली पेशी की तारीख':'next_date',
    'अगली पेशी की तिथि':'next_date','next date':'next_date',
    'hearing date':'next_date','न्यायालय संज्ञान की तिथि':'cognizance_date',
    'संज्ञान की तिथि':'cognizance_date','आरोप गठन की तिथि':'charge_date',
  };
  static final _labels = _aliases.keys.toList()..sort((a,b) => b.length.compareTo(a.length));
  static final _labelPattern = _labels.map(RegExp.escape).join('|');
  static final _pasteAliases = <String, String>{
    for (final e in _aliases.entries) FlexiblePasteText.labelKey(e.key): e.value,
  };
  static const _roleHeaders = <String>{
    'प्रकार', 'व्यक्ति प्रकार', 'व्यक्ति का प्रकार', 'भूमिका', 'पक्ष', 'role', 'type', 'person type',
  };
  static final _roleHeading = RegExp(
    r'^(साक्षी\s*/\s*गवाह|साक्षी(?:गण)?|साक्षियों|गवाह(?:ों)?|अभियुक्त(?:गण|ों)?|आरोपी(?:गण|यों)?|witness(?:es)?|accused)(?:\s+(?:(?:का|के|की)\s+)?(?:विवरण|सूची|नाम|details|list))?\s*[:：–—-]?$', caseSensitive:false);
  static final _indexedRole = RegExp(
    r'^(साक्षी|गवाह|अभियुक्त|आरोपी|witness|accused)(?:\s*(?:संख्या|क्रमांक|#|-)\s*|\s+)([0-9०-९]+)\s*[:：.)–—-]\s*(.*)$',
    caseSensitive:false);
  static final _alternative = RegExp(r'\s+(?:या|अथवा|or)\s+', caseSensitive:false);
  static bool _uncertain(String value) =>
      FlexiblePasteText.isUncertain(value) || _alternative.hasMatch(value);
  static final _numbered = RegExp(r'^\s*(?:[0-9०-९]+[.)]|\([0-9०-९]+\))\s+(.+)$');
  static final _paragraphDash = RegExp(
    r'\s+[–—]\s+(?=(?:' + _labelPattern + r')(?=\s|[:：]|$))',
    caseSensitive:false);
  // A generic role heading may contain a shorter built-in alias (नाम).
  // Match the longest whole heading first so it reaches the reviewed-role
  // resolver intact rather than producing a second, spurious person.
  static final _inlineLabels = <String>{
    ..._labels, ...CaseParserLearning.genericPersonLabels,
  }.toList()..sort((a,b) => b.length.compareTo(a.length));
  static final _inlineExplicit = RegExp(
    r'(?:^|\s+)(?:' + _inlineLabels.map(RegExp.escape).join('|') + r')\s*[:：]',
    caseSensitive:false);
  static final _freeTextLabel = RegExp(
    r'^(?:निर्देश|नोट|टिप्पणी|पैरवी की टिप्पणी|अगली कार्यवाही|note|remarks)\s*[:：]',
    caseSensitive:false);

  static Iterable<String> _inlineParts(String raw) sync* {
    final text = raw.trim();
    if (_freeTextLabel.hasMatch(text)) {
      yield text;
      return;
    }
    var start = 0;
    final matches = _inlineExplicit.allMatches(text).toList();
    // An unrecognised prefix (for example prose notes) is not permission to
    // lift any case-looking date or court token found farther along that line.
    if (matches.isEmpty || (matches.first.start != 0 &&
        !_labelled.hasMatch(text) && !_unsupportedRole.hasMatch(text))) {
      yield text;
      return;
    }
    for (final match in matches) {
      if (match.start == 0) continue;
      final tail = text.substring(match.start).trimLeft();
      yield text.substring(start,match.start);
      start = match.start;
      if (_freeTextLabel.hasMatch(tail)) break;
    }
    yield text.substring(start);
  }
  static final _sentenceEnd = RegExp(r'[।!](?:\s+|$)|\.\s+(?=(?:' +
      _labelPattern + r')(?=\s|[:：]|$))', caseSensitive:false);
  static final _paragraphLead = RegExp(
    r'^(?:इस\s+मुकदमे\s+में\s+|इस\s+प्रकरण\s+में\s+|इस\s+केस\s+में\s+|उक्त\s+मुकदमे\s+में\s+)',
    caseSensitive:false);
  static final _conditionalEnd = RegExp(
    r'\s+(?:दर्ज(?:\s+है)?|पंजीकृत(?:\s+है)?|स्थित\s+है|नियत\s+है|मुक़र्रर\s+है|को\s+है|है|हैं)\s*$');
  static String? _roleKind(String raw) {
    final match = _roleHeading.firstMatch(raw.trim());
    if (match == null) return null;
    return RegExp(r'^(?:अभियुक्त|आरोपी|accused)', caseSensitive:false)
        .hasMatch(match[1]!) ? 'accused' : 'witness';
  }

  static String? _knownKey(String raw) =>
      _aliases[SmartParserCore.label(raw)] ??
      _pasteAliases[FlexiblePasteText.labelKey(raw)];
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
    r'^(' + _labelPattern + r')(?:\s*[:：=–—-]\s*|\s+)(.+)$', caseSensitive: false);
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
    RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$')
        .hasMatch(LegalAliasParser.nameForValidation(value)) &&
    !RegExp(r'(?:सम्मन|समन|निर्देश|निर्धारित तारीख|न्यायालय|उपस्थित|आधार कार्ड|साक्षी का विवरण|पेशी|अज्ञात|अपठनीय)').hasMatch(value);

  /// Keep the parser's entire built-in dictionary immutable, even when a
  /// caller directly asks to teach a target not offered in the preview.
  static Future<bool> teach(String label, String value, String key,
      {SecureValueStore? store}) {
    if (_knownKey(label) != null || _unsupportedRole.hasMatch(label) ||
        _roleKind(label) != null) return Future.value(false);
    return CaseParserLearning.teachPaste(label,value,key,store:store);
  }

  /// Learn unknown, generic headings only after a reviewed Case is saved.
  /// The source is re-parsed with the same person/conflict boundaries; no
  /// sample value or original source is persisted in learning storage.
  static Future<void> learnReviewed(
    Iterable<String> sources, Map<String,String> saved, {SecureValueStore? store,
      Map<String,List<String>> savedPeople = const {}}
  ) async {
    final learned = await CaseParserLearning.readPaste(store:store);
    final candidates = <String, ({String label, String value, String key})>{};
    final conflicts = <String>{};
    final taughtRoles = <String>{};
    for (final source in sources.take(20)) {
      if (source.length > maxChars) continue;
      final preview = parse(source, learned: learned);
      if (preview.blocked) continue;
      // Only an exact, independently saved person name can confirm a
      // generic role heading. Conflicting/multiple matching names never teach.
      for (final line in source.split(RegExp(r'[\r\n]+'))) {
        final pair = CaseParserLearning.explicit(line,learned);
        if (pair == null) continue;
        final role = CaseParserLearning.genericPersonRole(pair.label);
        if (role == null || !_validName(pair.value) || _uncertain(pair.value)) continue;
        final label = SmartParserCore.label(pair.label);
        if (learned[label] != null || taughtRoles.contains(label) || taughtRoles.length >= 12) continue;
        if (await CaseParserLearning.teachReviewedRole(pair.label, pair.value,
            savedPeople[role] ?? const [], store:store)) taughtRoles.add(label);
      }
      for (final item in preview.teachable) {
        final key = CaseParserLearning.semanticTarget(item.label);
        if (key == null || !CaseParserLearning.validPasteTarget(item.label,item.value,key)) continue;
        final id = FlexiblePasteText.labelKey(item.label);
        final old = candidates[id];
        if (old != null && (old.key != key || old.value != item.value)) conflicts.add(id);
        candidates[id] = (label:item.label,value:item.value,key:key);
      }
    }
    for (final entry in candidates.entries.take(12)) {
      final item = entry.value;
      if (!conflicts.contains(entry.key) &&
          CaseParserLearning.confirmsSaved(item.key,item.value,saved)) {
        await teach(item.label,item.value,item.key,store:store);
      }
    }
  }

  /// Split only complete, explicitly titled Case blocks. No guessed break
  /// at a blank line or at a person's list, and no auto-save of any block.
  static List<String> splitRecords(String input, {Map<String,String> learned = const {}}) {
    if (input.length > maxChars) return [input];
    final heading = RegExp(
      r'^(?:\s*#{1,6}\s*)?(?:[0-9०-९]+[.)]\s*)?(?:मुकदमे का विवरण|मुकदमा विवरण|case details|case summary|मुकदमा\s+[0-9०-९]+|case\s+[0-9]+)\s*[:：]?\s*$',
      caseSensitive:false, multiLine:true);
    final matches = heading.allMatches(input).toList();
    if (matches.length < 2 || matches.length > 100 ||
        input.substring(0,matches.first.start).trim().isNotEmpty) return [input];
    final records = <String>[
      for (var i = 0; i < matches.length; i++)
        input.substring(matches[i].start, i + 1 < matches.length ? matches[i+1].start : input.length).trim(),
    ];
    for (final record in records) {
      final result = parse(record,learned:learned);
      if (!result.canFill || !{'case_no','crime_no','cnr'}.any(
          (key) => result.proposal.value(key).isNotEmpty)) return [input];
    }
    return List.unmodifiable(records);
  }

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
    final unfilledLines = <String>{};
    final teachable = <String, ({String label, String value})>{};
    final reviewLabels = _CaseTeachableLabels(teachable);
    void offerLabel(String label, String value) => reviewLabels.offerLabel(label, value);
    _PersonText? person;
    String? personKind;
    bool personScope = false;
    bool personTable = false;
    bool unsupportedPerson = false;
    String? personListKind;
    String? pendingWitnessNumber;
    final seenOrdinals = <String, Set<int>>{};
    int? declaredWitnessCount;

    const relations = {'father':'पिता','son':'पुत्र','daughter':'पुत्री',
      'husband':'पति','wife':'पत्नी','mother':'माता'};
    const personFields = {
      'residence','person_police_station','person_district','phone','role','pno',
      'relative_name','relationship','permanent_address','witness_evidence_type',
    };

    final scalars = _CaseScalarFields(fields, clashes, warnings, remarkLines);
    void add(String key, String raw, String source) => scalars.add(key, raw, source);

    void beginPerson(String kind, String raw, String source) {
      unsupportedPerson = false;
      personScope = true;
      final witnessNumber = personKind == kind ? pendingWitnessNumber : null;
      if (pendingWitnessNumber != null && witnessNumber == null) {
        warnings.add('व्यक्ति क्रमांक और भूमिका अलग मिले; मूल पाठ जाँचें।');
      }
      personKind = kind;
      person = null;
      pendingWitnessNumber = null;
      final value = _name(raw);
      if (_missing(value)) return;
      final pnoMarker = RegExp(r'\s+(?:\(?P\s*\.?\s*N\s*\.?\s*[O0]\.?|\(?पी\s*एन\s*ओ)(?=\s|[:：])',
          caseSensitive:false).firstMatch(value);
      final suffix = pnoMarker == null ? '' : value.substring(pnoMarker.start);
      // Hold an ambiguous PNO without discarding the otherwise clear name.
      final uncertainPno = _uncertain(suffix);
      final core = pnoMarker != null && uncertainPno
          ? value.substring(0,pnoMarker.start).trim()
          : LegalAliasParser.withoutPno(value);
      final identity = LegalAliasParser.parse(core);
      final name = identity?.name ?? core;
      if (_uncertain(name) || !_validName(name)) {
        warnings.add('अभियुक्त/साक्षी का नाम स्पष्ट नहीं; स्वयं भरें।');
        if (source.length <= 1000) unfilledLines.add(source.trim());
        return;
      }
      final item = _PersonText(kind,name,source);
      people.add(item);
      person = item;
      if (witnessNumber != null) {
        item.add('witness_number',witnessNumber,source);
      }
      if (kind == 'witness') {
        final pno = LegalAliasParser.pno(value);
        if (!uncertainPno && pno != null && RegExp(r'^\d{6,12}$').hasMatch(pno)) {
          item.add('pno',pno,source);
        } else if (pnoMarker != null) {
          warnings.add('PNO स्पष्ट नहीं; स्वयं जाँचें।');
          if (source.length <= 1000) unfilledLines.add(source.trim());
        }
      }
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
      personListKind = null;
      pendingWitnessNumber = null;
    }

    void beginUnsupportedPerson(String source) {
      newCaseScope();
      unsupportedPerson = true;
      unsupportedPersonLines.add(source.trim());
      warnings.add('जमानतदार/प्रतिभू का विवरण व्यक्ति फ़ील्ड में नहीं भरा गया; मूल पाठ की समीक्षा करें।');
    }

    void consume(String key, String raw, String source) {
      final value = _clean(raw);
      if (key == 'witness_number' || key == 'accused_number' || key == 'witness_total') {
        newCaseScope();
        final number = ParserPersonMatch.ordinal(value);
        if (number == null || number < 1 || number > 1000) {
          if (source.length <= 1000) unfilledLines.add(source.trim());
          warnings.add('साक्षी का क्रम/कुल संख्या स्पष्ट नहीं; स्वयं जाँचें।');
          return;
        }
        if (key == 'witness_total') {
          if (declaredWitnessCount != null && declaredWitnessCount != number) {
            warnings.add('कुल साक्षियों की अलग-अलग संख्या मिली; स्वयं जाँचें।');
          }
          declaredWitnessCount = number;
        } else {
          personScope = true;
          personTable = true;
          personKind = key == 'accused_number' ? 'accused' : 'witness';
          final seen = seenOrdinals.putIfAbsent(personKind!, () => <int>{});
          if (!seen.add(number)) warnings.add('व्यक्ति क्रमांक $number दो बार मिला; मूल पाठ जाँचें।');
          pendingWitnessNumber = number.toString();
        }
        return;
      }
      if (key == 'review_only') {
        newCaseScope();
        if (!_missing(value)) unfilledLines.add(source.trim());
        return;
      }
      if (key == 'accused' || key == 'witness') {
        beginPerson(key,value,source);
        return;
      }
      if (key == 'name') {
        if (personKind != null) {
          beginPerson(personKind!,value,source);
        } else if (unsupportedPerson && !_missing(value)) {
          unsupportedPersonLines.add(source.trim());
        } else if (!_missing(value)) {
          warnings.add('नाम का व्यक्ति प्रकार स्पष्ट नहीं; स्वयं जाँचें।');
        }
        return;
      }
      if (_missing(value)) return;
      if (unsupportedPerson &&
          (key == 'name' || key == 'station' || key == 'district' ||
            relations.containsKey(key) || personFields.contains(key))) {
        unsupportedPersonLines.add(source.trim());
        return;
      }
      final explicitKind = RegExp(
        r'^(?:\|[ ]*)?(अभियुक्त|साक्षी|गवाह|आरोपी)\s+(?:के पिता|का मोबाइल|का पता)')
          .firstMatch(_clean(source));
      if (explicitKind != null && person?.kind !=
          (const {'अभियुक्त','आरोपी'}.contains(explicitKind[1]) ? 'accused' : 'witness')) {
        warnings.add('व्यक्ति का स्पष्ट नाम/प्रकार नहीं मिला; विवरण स्वयं जाँचें।');
        unfilledLines.add(source.trim());
        return;
      }
      if (key != 'remarks' && _uncertain(value)) {
        if (!personFields.contains(key) && !relations.containsKey(key) &&
            key != 'station' && key != 'district') newCaseScope();
        warnings.add((key == 'pno' ? 'PNO' : PairviAiRegistry.label(key)) +
            ': मान स्पष्ट नहीं, स्वयं जाँचें।');
        if (source.length <= 1000) unfilledLines.add(source.trim());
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
        if (person != null && _validName(value)) {
          person!.add('relationship',relations[key]!,source);
          person!.add('relative_name',value,source);
        } else {
          warnings.add('संबंधित व्यक्ति या उसका नाम स्पष्ट नहीं; स्वयं जाँचें।');
          unfilledLines.add(source.trim());
        }
        return;
      }
      if (personFields.contains(key)) {
        if (person == null) {
          warnings.add('व्यक्ति का विवरण बिना स्पष्ट नाम के छोड़ा गया।');
          return;
        }
        if (person!.kind == 'accused' && const {'pno','phone','role','witness_evidence_type'}.contains(key)) {
          unfilledLines.add(person!.name + ' — ' + source.trim());
          warnings.add('अभियुक्त का मोबाइल, PNO या भूमिका फॉर्म में उपलब्ध नहीं; टिप्पणी जाँचें।');
          return;
        }
        if (key == 'pno' || key == 'phone') {
          final digits = PrintedOcrParser.digits(value).replaceAll(RegExp(r'[\s-]+'), '');
          final valid = key == 'pno' ? RegExp(r'^\d{6,12}$') : RegExp(r'^\d{10}$');
          if (!valid.hasMatch(digits)) {
            warnings.add((key == 'pno' ? 'PNO' : 'मोबाइल नंबर') + ' स्पष्ट नहीं; स्वयं जाँचें।');
            unfilledLines.add(source.trim());
            return;
          }
          person!.add(key,digits,source);
        } else if (key == 'relationship') {
          if (relations.containsValue(value)) person!.add(key,value,source);
          else { warnings.add('रिश्ता स्पष्ट नहीं; स्वयं जाँचें।'); unfilledLines.add(source.trim()); }
        } else if (key == 'relative_name' && !_validName(value)) {
          warnings.add('संबंधित व्यक्ति का नाम स्पष्ट नहीं; स्वयं जाँचें।');
          unfilledLines.add(source.trim());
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

    String? fieldKey(String label) {
      if (UniversalParserLabels.historicalHearingLabel(label)) return 'review_only';
      if (UniversalParserLabels.isDispatchDateLabel(label)) return 'chargesheet_date';
      final known = _knownKey(label);
      if (known != null) return known;
      final learnedKey = CaseParserLearning.pasteField(label,learned);
      // This form stores dispatch date, not signature/preparation date. An
      // old or fuzzy label cannot turn the latter into the former.
      return learnedKey == 'chargesheet_date' ? 'review_only' : learnedKey;
    }

    bool personDetail(String? key) =>
        personFields.contains(key) || relations.containsKey(key) ||
        key == 'station' || key == 'district';

    void headingScope(String kind) {
      newCaseScope();
      personScope = true;
      personTable = true;
      personKind = kind;
      personListKind = kind;
    }

    void keyValue(String rawLabel, String rawValue, String source) {
      final label = _clean(rawLabel);
      if (_unsupportedRole.hasMatch(label)) {
        beginUnsupportedPerson(rawValue.trim().isEmpty ? label : '$label: $rawValue');
        return;
      }
      final kind = _roleKind(label);
      final key = fieldKey(label);
      if (kind != null && _missing(rawValue)) {
        headingScope(kind);
      } else if (key != null) {
        final scoped = personTable || key == 'witness';
        consume(key,rawValue,source);
        if (key == 'accused' || key == 'witness') {
          personTable = scoped;
          personScope = scoped;
        }
      } else if (label.isNotEmpty && !_missing(rawValue) &&
          !RegExp(r'^[-: ]+$').hasMatch(label)) {
        (unsupportedPerson ? unsupportedPersonLines : unfilledLines).add('$label: $rawValue');
        if (!personScope && !unsupportedPerson) offerLabel(label,rawValue);
      }
    }

    void readTable(PasteTable table) {
      final headers = table.headers;
      final headerKeys = headers.map(FlexiblePasteText.labelKey).toList();
      final keys = headers.map(fieldKey).toList();
      final keyValueHeader = headers.length == 2 &&
          const {'विवरण','फ़ील्ड','फील्ड','कॉलम','field','label','प्रविष्टि','detail'}
              .map(FlexiblePasteText.labelKey).contains(headerKeys.first) &&
          const {'प्राप्त जानकारी','मान','जानकारी','विवरण','value','detail','details'}
              .map(FlexiblePasteText.labelKey).contains(headerKeys.last);
      if (keyValueHeader) {
        for (var i = 0; i < table.rows.length; i++) {
          keyValue(table.rows[i][0],table.rows[i][1],table.rowSources[i]);
        }
        return;
      }
      final inheritedKind = personListKind;
      final inheritedUnsupported = unsupportedPerson;
      final explicitNames = <int>[
        for (var i = 0; i < keys.length; i++)
          if (keys[i] == 'accused' || keys[i] == 'witness') i,
      ];
      final genericNames = <int>[
        for (var i = 0; i < keys.length; i++) if (keys[i] == 'name') i,
      ];
      final unsupportedNames = <int>[
        for (var i = 0; i < headers.length; i++)
          if (_unsupportedRole.hasMatch(_clean(headers[i]))) i,
      ];
      final roleColumns = <int>[
        for (var i = 0; i < headers.length; i++)
          if (_roleHeaders.map(FlexiblePasteText.labelKey).contains(headerKeys[i]) &&
              table.rows.any((row) => _roleKind(row[i]) != null ||
                  _unsupportedRole.hasMatch(_clean(row[i])))) i,
      ];
      final hasPersonColumns = inheritedKind != null || inheritedUnsupported ||
          explicitNames.isNotEmpty || genericNames.isNotEmpty ||
          unsupportedNames.isNotEmpty || roleColumns.isNotEmpty;
      final rowIndexes = const {'क्र सं','क्र०सं०','क्रम','क्रमांक','क्रम संख्या',
        's no','sr no','serial','number'}.map(FlexiblePasteText.labelKey).toSet();
      for (var i = 0; i < table.rows.length; i++) {
        newCaseScope();
        final row = table.rows[i];
        final source = table.rowSources[i];
        // Case-level fields close any active person block; parse them first so
        // that visual column order cannot reassign the row's identity details.
        for (var column = 0; column < keys.length; column++) {
          final key = keys[column];
          if (key == null) {
            if (!_missing(row[column]) && !rowIndexes.contains(headerKeys[column]) &&
                !roleColumns.contains(column) && !unsupportedNames.contains(column)) {
              unfilledLines.add(headers[column] + ': ' + row[column]);
              if (!hasPersonColumns) offerLabel(headers[column],row[column]);
            }
            continue;
          }
          final caseLocation = !hasPersonColumns && (key == 'station' || key == 'district');
          if (key == 'name' || key == 'witness' || key == 'accused' || key == 'witness_number' || key == 'accused_number' ||
              (!caseLocation && personDetail(key))) continue;
          consume(key,row[column],key == 'review_only' ? headers[column] + ': ' + row[column] : source);
        }
        for (var column = 0; column < keys.length; column++) {
          if (const {'witness_number','accused_number'}.contains(keys[column]) && !_missing(row[column])) {
            consume(keys[column]!,row[column],source);
          }
        }
        final roleValue = roleColumns.length == 1 ? row[roleColumns.single] : '';
        final rowKind = _roleKind(roleValue);
        final genericKind = roleColumns.isEmpty ? (inheritedKind ?? (pendingWitnessNumber != null ? personKind : null)) : rowKind;
        final unsupported = inheritedUnsupported ||
            _unsupportedRole.hasMatch(_clean(roleValue)) ||
            unsupportedNames.any((index) => !_missing(row[index]));
        final named = explicitNames.where((index) => !_missing(row[index])).toList();
        final generic = genericNames.where((index) => !_missing(row[index])).toList();
        if (unsupported && named.isEmpty) {
          beginUnsupportedPerson(source);
          continue;
        }
        if (named.length > 1) {
          for (final index in named) {
            beginPerson(keys[index]!,row[index],source);
          }
        } else if (named.isNotEmpty && !unsupported &&
            (roleColumns.isEmpty || rowKind == keys[named.single])) {
          beginPerson(keys[named.single]!,row[named.single],source);
        } else if (generic.length == 1 && named.isEmpty && !unsupported &&
            roleColumns.length <= 1 && genericKind != null) {
          beginPerson(genericKind,row[generic.single],source);
        }
        if (person != null && !unsupported && named.length <= 1 &&
            generic.length + named.length == 1 && roleColumns.length <= 1) {
          for (var column = 0; column < keys.length; column++) {
            final key = keys[column];
            if (key != null && personDetail(key) &&
                !roleColumns.contains(column)) {
              final headerScope = RegExp(r'^(अभियुक्त|आरोपी|साक्षी|गवाह)\s+')
                  .firstMatch(_clean(headers[column]));
              if (headerScope != null && _roleKind(headerScope[1]!) != person!.kind) {
                if (!_missing(row[column])) {
                  warnings.add('तालिका के व्यक्तिगत कॉलम की भूमिका नहीं मिली; स्वयं जाँचें।');
                  unfilledLines.add(headers[column] + ': ' + row[column]);
                }
                continue;
              }
              consume(key,row[column],source);
            }
          }
        } else {
          final hasUnscopedDetails = keys.asMap().entries.any((entry) =>
              personDetail(entry.value) && !roleColumns.contains(entry.key) &&
              (hasPersonColumns || !const {'station','district'}.contains(entry.value)) &&
              !_missing(row[entry.key]));
          if (hasUnscopedDetails || named.isNotEmpty ||
              generic.isNotEmpty || unsupported) {
            warnings.add('तालिका में नाम या व्यक्ति की भूमिका स्पष्ट नहीं; विवरण स्वयं जाँचें।');
            unfilledLines.add(source.trim());
          }
        }
      }
      newCaseScope();
    }

    for (final entry in FlexiblePasteText.scan(input, knownLabels: [
      ...learned.keys,
      for (final e in _aliases.entries)
        if (const {'witness_number','accused_number','witness_total','permanent_address','witness_evidence_type','pno'}.contains(e.value)) e.key,
    ])) {
      if (entry is PasteTable) {
        readTable(entry);
        continue;
      }
      final original = entry.source;
      final visible = (entry as PasteLine).text;
      final line = _clean(visible);
      if (line.isEmpty) {
        if (person != null) newCaseScope();
        continue;
      }
      final heading = _roleKind(line);
      if (heading != null) {
        headingScope(heading);
        continue;
      }
      if (line.contains('|') || visible.contains('\t')) {
        final separator = visible.contains('\t') ? '\t' : '|';
        final cells = visible.split(separator).map(_clean).toList();
        if (separator == '|') {
          if (cells.isNotEmpty && cells.first.isEmpty) cells.removeAt(0);
          if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
        }
        if (cells.length == 2 && (fieldKey(cells.first) != null ||
            _unsupportedRole.hasMatch(cells.first) || personTable ||
            CaseParserLearning.safePasteLabel(cells.first,cells.last))) {
          keyValue(cells.first,cells.last,original);
          continue;
        }
        // An unknown or uneven row must never attach its values to the
        // previous witness.
        newCaseScope();
        if (original.length <= 1000) unfilledLines.add(original.trim());
        warnings.add('तालिका की पंक्ति नहीं पढ़ी गई; मूल पाठ से जाँचें।');
        continue;
      }
      if (RegExp(r'^(?:निर्देश|नोट|note)\s*[:：]', caseSensitive:false).hasMatch(line)) {
        newCaseScope();
        if (line.length <= 1000) unfilledLines.add(line);
        continue;
      }
      final addressLine = RegExp(
        r'^(स्थायी पता|स्थायी निवास|permanent address|वर्तमान पता|current address|साक्षी का पता|पता)\s*[:：=]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (person != null && addressLine != null &&
          _inlineExplicit.allMatches(line).length <= 1 &&
          (fieldKey(addressLine[1]!) == 'permanent_address' ||
              person!.details.containsKey('witness_number'))) {
        consume(fieldKey(addressLine[1]!)!, addressLine[2]!, line);
        continue;
      }
      final fragments = _freeTextLabel.hasMatch(line) ? [line] : <String>[
        for (final sentence in line.split(_sentenceEnd))
          for (final commaPart in sentence.split(_boundary))
            for (final dashPart in commaPart.split(_paragraphDash))
              ..._inlineParts(dashPart.replaceFirst(_paragraphLead,'')),
      ];
      for (var i = 0; i < fragments.length; i++) {
        final candidate = fragments[i];
        final part = _clean(candidate).replaceFirst(_paragraphLead,'');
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
          beginPerson('accused',caption[2]!.replaceFirst(_conditionalEnd,''),part);
          newCaseScope();
          continue;
        }
        final indexed = _indexedRole.firstMatch(part);
        if (indexed != null) {
          final kind = _roleKind(indexed[1]!)!;
          consume(kind == 'witness' ? 'witness_number' : 'accused_number', indexed[2]!, part);
          if (indexed[3]!.trim().isNotEmpty) beginPerson(kind,indexed[3]!,part);
          continue;
        }
        final pair = CaseParserLearning.explicit(part,learned);
        // A colon can delimit a genuinely new, longer heading even when
        // the heading starts with a shorter, known field name.
        if (pair != null && !_missing(pair.value) && _knownKey(pair.label) == null &&
            (CaseParserLearning.safePasteLabel(pair.label,pair.value) ||
             CaseParserLearning.genericPersonRole(pair.label) != null)) {
          final learnedKey = fieldKey(pair.label);
          if (learnedKey != null) {
            consume(learnedKey,pair.value.replaceFirst(_conditionalEnd,''),part);
          } else {
            unfilledLines.add(part);
            if (CaseParserLearning.genericPersonRole(pair.label) != null) {
              newCaseScope();
              warnings.add('नई व्यक्ति-भूमिका का लेबल मिला; नाम और विवरण स्वयं जाँचें।');
            } else if (!personScope && !unsupportedPerson) {
              offerLabel(pair.label,pair.value);
            }
          }
          continue;
        }
        final match = _labelled.firstMatch(part);
        if (match != null) {
          final key = _aliases[match[1]!.toLowerCase()]!;
          final rawValue = match[2]!;
          final value = key == 'remarks' || key == 'next_action'
              ? rawValue : rawValue.replaceFirst(_conditionalEnd,'');
          consume(key,value,part);
          continue;
        }
        if (pair != null && !_missing(pair.value)) {
          final key = fieldKey(pair.label);
          if (key != null) consume(key,pair.value,part);
          else {
            (unsupportedPerson ? unsupportedPersonLines : unfilledLines).add(part);
            if (!personScope && !unsupportedPerson) offerLabel(pair.label,pair.value);
          }
          continue;
        }
        final listed = i == 0 && (_numbered.hasMatch(visible) ||
            RegExp(r'^\s*[-*+•◦▪‣]\s+').hasMatch(original));
        if (listed && personListKind != null) {
          final value = part.replaceFirst(RegExp(r'^\([0-9०-९]+\)\s+'),'')
              .replaceFirst(RegExp(r'^[0-9०-९]+[.)]\s+'),'');
          if (LegalAliasParser.parse(value) != null ||
              value.split(RegExp(r'\s+')).length <= 4) {
            final numberText = RegExp(r'^\s*\(?([0-9०-९]+)[.)]').firstMatch(visible)?[1];
            final kind = personListKind!;
            if (numberText != null) {
              final number = ParserPersonMatch.ordinal(numberText);
              if (number != null) {
                final seen = seenOrdinals.putIfAbsent(kind, () => <int>{});
                if (!seen.add(number)) warnings.add('व्यक्ति क्रमांक दो बार मिला; मूल पाठ जाँचें।');
                personKind = kind;
                pendingWitnessNumber = number.toString();
              }
            }
            beginPerson(kind,value,part);
          } else {
            person = null;
            warnings.add('क्रमांकित व्यक्ति का विवरण स्पष्ट नहीं; स्वयं जाँचें।');
            unfilledLines.add(part);
          }
        } else if (unsupportedPerson) {
          unsupportedPersonLines.add(part);
        } else if (personListKind != null && part.length <= 1000) {
          person = null;
          unfilledLines.add(part);
          warnings.add('व्यक्ति की सूची में अपुष्ट पंक्ति स्वयं जाँचें।');
        } else if (part.length <= 1000 && RegExp(r'[a-zA-Z\u0900-\u097f]').hasMatch(part)) {
          unfilledLines.add(part);
        }
      }
    }
    accusedNames.addAll(people.where((p) => p.kind == 'accused' && !p.conflict).map((p) => p.name));
    var reviewPerson = false;
    for (final part in FlexiblePasteText.scan(input, reviewUnknownTabHeaders:true)) {
      if (part is PasteLine) {
        final line = _clean(part.text);
        final explicit = CaseParserLearning.explicit(line);
        final key = explicit == null ? null : _knownKey(explicit.label);
        if (_roleKind(line) != null || _unsupportedRole.hasMatch(line) ||
            const {'name','accused','witness'}.contains(key)) {
          reviewPerson = true;
        } else if (key != null && CaseParserLearning.pasteFields.containsKey(key) &&
            key != 'thana') {
          reviewPerson = false;
        }
        continue;
      }
      if (reviewPerson) continue;
      if (part is! PasteTable || !part.source.contains('\t') ||
          part.headers.any((label) => _roleKind(label) != null ||
              _unsupportedRole.hasMatch(label) ||
              const {'name','accused','witness'}.contains(_knownKey(label)))) continue;
      for (var column = 0; column < part.headers.length; column++) {
        final label = part.headers[column];
        if (fieldKey(label) != null) continue;
        for (final row in part.rows) { offerLabel(label,row[column]); }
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
    if (unfilledLines.isNotEmpty &&
        (fields.keys.any((key) => !clashes.contains(key)) ||
            people.any((item) => !item.conflict))) {
      remarkLines.add('अपने आप नहीं भरा (स्वयं जाँचें):\n' + unfilledLines.join('\n'));
    }
    if (remarkLines.isNotEmpty) {
      final remarks = remarkLines.join('\n');
      fields['remarks'] = PairviAiValue('remarks',remarks,remarks,0);
    }

    final merged = <String,_PersonText>{};
    for (final p in people) {
      final ordinal = p.details['witness_number']?.value;
      final pno = p.details['pno']?.value;
      var key = p.kind + '|' + _compact(p.name) +
          (ordinal != null ? '|number:$ordinal' : pno != null ? '|pno:$pno' : '');
      var old = merged[key];
      if (old != null && ordinal == null && pno == null) {
        final a = {for (final e in old.details.entries) e.key:e.value.value};
        final b = {for (final e in p.details.entries) e.key:e.value.value};
        if (ParserPersonMatch.contradicts(a,b,const ['relative_name']) &&
            ParserPersonMatch.contradicts(a,b,const ['residence','person_police_station','person_district'])) {
          key += '|complete:' + ParserPersonMatch.key(b['relative_name'] ?? '') +
              '|' + ParserPersonMatch.key(b['residence'] ?? '') +
              '|' + ParserPersonMatch.key(b['person_police_station'] ?? '') +
              '|' + ParserPersonMatch.key(b['person_district'] ?? '');
          old = merged[key];
        }
      }
      if (old == null) {
        merged[key] = p;
      } else {
        old.conflict |= p.conflict;
        old.ambiguous.addAll(p.ambiguous);
        for (final key in old.ambiguous) { old.details.remove(key); }
        for (final v in p.details.values) { old.add(v.key,v.value,v.evidence); }
      }
    }
    for (final p in merged.values.where((p) => p.conflict)) {
      warnings.add(p.name + ': अलग व्यक्तिगत विवरण मिले; इस व्यक्ति को स्वयं जाँचकर जोड़ें।');
    }
    for (final p in merged.values.where((p) => p.ambiguous.isNotEmpty)) {
      warnings.add('${p.name}: संदिग्ध कॉलम छोड़े गए — ${p.ambiguous.join(', ')}।');
    }
    for (final entry in seenOrdinals.entries) {
      final numbers = entry.value.toList()..sort();
      if (numbers.length > 1 && numbers.last - numbers.first + 1 != numbers.length) {
        warnings.add('व्यक्ति क्रमांकों के बीच संख्या छूटी है; मूल पाठ जाँचें।');
      }
    }
    final recognizedWitnesses = merged.values.where((p) => p.kind == 'witness' && !p.conflict).length;
    if (declaredWitnessCount != null && declaredWitnessCount != recognizedWitnesses) {
      warnings.add('कुल $declaredWitnessCount साक्षी लिखे हैं; $recognizedWitnesses पहचाने गए। बाकी का मूल पाठ जाँचें।');
    }
    final blocked = clashes.any((key) => PairviAiRegistry.identityFields.contains(key) ||
      key == 'court' || key == 'parties');
    if (blocked) warnings.add('पहचान में विरोध है। एक सही मुकदमे की जानकारी रखकर फिर पहचानें।');
    final proposed = PairviAiCase([
      for (final v in fields.values) if (!clashes.contains(v.key)) v,
    ], [
      for (final p in merged.values) if (!p.conflict)
        PairviAiPerson(p.kind,PairviAiValue('name',p.name,p.evidence,0),
          List.unmodifiable(p.projectedDetails())),
    ]);
    return CaseTextResult(proposed,List.unmodifiable(warnings),blocked:blocked,sourceText:input,
        teachable: blocked ? const [] : List.unmodifiable(teachable.values));
  }
}

class _PersonText {
  _PersonText(this.kind,this.name,this.evidence);
  final String kind,name,evidence;
  final details = <String,PairviAiValue>{};
  bool conflict = false;
  final ambiguous = <String>{};

  // Keep distinct address roles and witness metadata during extraction.
  // Project only existing model fields; neither the database nor AI schema
  // gains columns. A single residence text safely retains both addresses.
  Iterable<PairviAiValue> projectedDetails() sync* {
    const internal = {'permanent_address','witness_number','witness_evidence_type'};
    for (final v in details.values) {
      if (!internal.contains(v.key) && v.key != 'residence' && v.key != 'role') yield v;
    }
    final address = details['residence'];
    final permanent = details['permanent_address'];
    if (permanent == null) {
      if (address != null) yield address;
    } else {
      final text = [if (address != null) address.value, 'स्थायी पता: ${permanent.value}'].join('; ');
      yield PairviAiValue('residence', text,
        [if (address != null) address.evidence, permanent.evidence].join('\n'), 0);
    }
    final role = details['role'];
    final number = details['witness_number'];
    final type = details['witness_evidence_type'];
    if ((number == null || kind != 'witness') && type == null) {
      if (role != null) yield role;
    } else {
      final fields = [if (number != null) 'साक्षी संख्या: ${number.value}',
        if (role != null) role.value,
        if (type != null) 'साक्ष्य का प्रकार: ${type.value}'];
      yield PairviAiValue('role', fields.join('; '),
        [if (number != null) number.evidence, if (role != null) role.evidence,
         if (type != null) type.evidence].join('\n'), 0);
    }
  }

  void add(String key,String raw,String source) {
    final value = raw.trim();
    if (value.isEmpty || value.length > (const {'residence','permanent_address'}.contains(key) ? 1200 : 500) || ambiguous.contains(key)) return;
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
      // A numbered block safely identifies a person even when one component
      // conflicts. Leave only that component blank, never choose its last value.
      if (details.containsKey('witness_number') && key != 'witness_number') {
        ambiguous.add(key);
        details.remove(key);
      } else {
        conflict = true;
      }
      return;
    }
    details.putIfAbsent(key,() => PairviAiValue(key,value,source,0));
  }
}
