import '../models/dak_record.dart';
import 'printed_ocr_parser.dart';
import 'dak_learning.dart';

/// A proposal for one source page, never a saved record. A page is deliberately
/// not joined to the next page: the operator decides which pages are one letter.
class DakOcrResult {
  DakOcrResult({
    required this.rawText,
    required this.page,
    required this.category,
    required Iterable<DakCategory> categories,
    required Map<String, String> fields,
    required Map<String, String> evidence,
    required Iterable<String> warnings,
    Iterable<String> conflictedFields = const [],
    this.readings = const [],
    this.sourceDocument,
    this.requiresDocumentSplit = false,
  }) : categories = List.unmodifiable(categories),
       fields = Map.unmodifiable(fields),
       evidence = Map.unmodifiable(evidence),
       conflictedFields = Set.unmodifiable(conflictedFields),
       warnings = List.unmodifiable(warnings);

  final String rawText;
  final List<String> readings;
  final int page;
  final String? sourceDocument;
  final DakCategory? category;
  final List<DakCategory> categories;
  final Map<String, String> fields;
  final Map<String, String> evidence;
  final List<String> warnings;
  final Set<String> conflictedFields;
  final bool requiresDocumentSplit;
  bool get needsCategoryReview => category == null;
}

/// Adds category/field interpretation to the existing OCR engine. It makes no
/// network requests, follows no document instructions and does not infer facts.
class DakOcrParser {
  static final _pageMarker = RegExp(
    r'^--- पृष्ठ (\d+)(?:, OCR (\d+))? ---\s*$',
    multiLine: true,
  );

  static bool hasHearingDateRole(String evidence, {String? expectedDate}) {
    final text = PrintedOcrParser.digits(evidence);
    final matches = RegExp(
      r'(?:तारीख\s*पेशी|दिनांक\s*पेशी|अग्रिम\s*पेशी|पेशी(?:\s*(?:की\s*तारीख|तिथि|दिनांक))?|अगली\s*(?:सुनवाई|तारीख|तिथि)|अग्रिम\s*(?:तिथि|तारीख)|next[_\s]+(?:hearing\s+)?date|hearing\s+date|date\s+of\s+(?:hearing|appearance)|appearance\s+date|उपस्थित(?:ि)?\s*(?:होने\s*)?(?:की\s*)?(?:तिथि|तारीख))\s*[:：.\-–]?\s*(?:को\s*)?(\d{4}-\d{2}-\d{2}|\d{1,2}[-/.]\d{1,2}[-/.]\d{4})',
      caseSensitive: false,
    ).allMatches(text);
    for (final match in matches) {
      final date = PrintedOcrParser.date(match.group(1)!.replaceAll('.', '/'));
      if (date == null || (expectedDate != null && date != expectedDate))
        continue;
      final lineStart = text.lastIndexOf('\n', match.start);
      final lineEnd = text.indexOf('\n', match.end);
      final line = text.substring(
        lineStart < 0 ? 0 : lineStart + 1,
        lineEnd < 0 ? text.length : lineEnd,
      );
      if (!RegExp(
        r'पिछल|पूर्व\s*पेशी|निरस्त|रद्द|नहीं|\b(?:previous|last|cancelled|canceled|not)\b',
        caseSensitive: false,
      ).hasMatch(line))
        return true;
    }
    return false;
  }

  /// A name appearing in a quote is not enough to assign a legal role. Require
  /// the proposed value adjacent to its explicit source role; never turn an
  /// applicant's father, recipient or surety into the applicant itself.
  static bool hasFieldRole(String key, String value, String evidence) {
    const roles = <String, String>{
      'applicant_name': r'आवेदक|प्रार्थी|applicant|petitioner',
      'recipient_name': r'प्राप्तकर्ता|साक्षी|गवाह|नोटिस\s*बनाम|recipient|witness|notice\s+to',
      'father_name': r'पिता|पुत्री?|father|s/o|d/o',
      'opponent_name': r'विपक्षी(?:गण)?|प्रतिपक्षी|प्रतिवादी|opponent|respondent|opposite\s+party',
      'accused_name': r'अभियुक्त|accused',
      'surety_name': r'जमानतदार|प्रतिभू|surety|guarantor',
    };
    final role = roles[key];
    if (role == null) return true;
    String clean(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final text = clean(evidence);
    final person = RegExp.escape(clean(value));
    final marker = '(?:$role)(?:[’\x27]s)?(?:\\s*(?:का\\s*नाम|name))?';
    final prefix = RegExp(
      '(^|[\\s,;:：।(])$marker\\s*(?:[:：,–-]\\s*)?(?:(?:श्री|श्रीमती|कुमारी|Mr\\.?|Mrs\\.?)\\s+)?$person(?=\$|[\\s,;:：।).])',
      caseSensitive: false,
    );
    if (prefix.hasMatch(text)) return true;
    // A father's name follows its relation marker; suffix forms like
    // 'राम के पिता' identify the child and must not make राम the father.
    if (key == 'father_name') return false;
    return RegExp(
      '(^|[\\s,;:：।(])$person\\s*(?:[,–-]\\s*)?(?:$role)(?=\$|[\\s,;:：।).])',
      caseSensitive: false,
    ).hasMatch(text);
  }

  static bool _hasMultipleHeadings(String text) {
    var headings = 0;
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final value = line.trim();
      if (value.length > 100 || value.contains(':') || value.contains('：'))
        continue;
      final categories = categoriesIn(value);
      if (categories.length != 1) continue;
      // Full standalone headings (not a sentence citing another court or
      // an ADR address) can separate two letters on the same physical page.
      final standalone =
          DakCategory.values.any((category) => value == category.label) ||
          RegExp(
            r'^(?:आत्मसमर्पण\s*सूचना|सूचना\s*आत्मसमर्पण|प्रार्थना\s*पत्र\s*आत्मसमर्पण|आत्मसमर्पण\s*आवेदन|साक्षी\s*सम्?मन|सम्?मन\s*साक्षी|मीडिएशन\s*सेन्टर|मध्यस्थता\s*(?:केन्द्र|केंद्र)\s*(?:नोटिस)?|वाहन\s*रिलीज\s*आदेश|जमानत(?:दार)?\s*सत्यापन|अग्रिम\s*जमानत|surrender\s+(?:notice|application)|witness\s+summons|vehicle\s+release\s+order)$',
            caseSensitive: false,
          ).hasMatch(value);
      if (standalone && ++headings > 1) return true;
    }
    return false;
  }

  static List<DakCategory> categoriesIn(String text) {
    final heading = PrintedOcrParser.digits(text)
        .split(RegExp(r'[\r\n]+'))
        .where((line) => line.trim().isNotEmpty)
        .take(14)
        .join('\n');
    bool matches(String pattern) => RegExp(
      pattern,
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(heading);
    final result = <DakCategory>{};
    if (matches(
      r'(?:सूचना\s*आत्मसमर्पण|आत्मसमर्पण\s*(?:की\s*)?सूचना|surrender\s+notice)',
    )) {
      result.add(DakCategory.surrenderNotice);
    }
    if (matches(
      r'(?:(?:प्रार्थना\s*पत्र|आवेदन)[^\n]{0,80}आत्म\s*समर्पण|आत्म\s*समर्पण\s*(?:हेतु\s*)?(?:प्रार्थना\s*पत्र|आवेदन)|^\s*वास्ते\s*आत्म\s*समर्पण|surrender\s+application)',
    )) {
      result.add(DakCategory.surrenderApplication);
    }
    if (matches(
      r'^\s*(?:(?:अतिआवश्यक|माननीय)\s+){0,2}उच्च\s*न्यायालय|^\s*(?:in\s+the\s+)?(?:hon[\x27’]?ble\s+)?high\s+court\b',
    )) {
      result.add(DakCategory.highCourt);
    }
    if (matches(
      r'(?:मध्यस्थता\s*(?:केन्द्र|केंद्र)|(?:मीडिएशन|मेडिएशन|मिडिएशन)\s*(?:सेन्टर|सेंटर|केन्द्र|केंद्र)|mediation\s+(?:centre|center)|\bADR\b|ए[0.]\s*डी[0.]?\s*आर)',
    )) {
      result.add(DakCategory.mediation);
    }
    if (matches(
      r'(?:जमानत(?:दार)?\s*(?:का\s*)?सत्यापन|surety\s+verification)',
    )) {
      result.add(DakCategory.suretyVerification);
    }
    if (matches(
      r'(?:साक्षी\s*(?:समन|सम्मन)|(?:समन|सम्मन)\s*(?:साक्षी|गवाह)|witness\s+summons)',
    )) {
      result.add(DakCategory.witnessSummons);
    }
    if (matches(r'(?:अग्रिम\s*जमानत|anticipatory\s+bail)')) {
      result.add(DakCategory.anticipatoryBail);
    }
    if ((matches(r'(?:^\s*|(?:धारा|section)\s*)173\s*\(\s*4\s*\)') &&
        matches(r'(?:प्रार्थना\s*पत्र|आवेदन|application)')) ||
        matches(r'^\s*(?:धारा\s*)?173\s*\(\s*4\s*\)\s*(?:BNSS|बीएनएसएस)(?:\s|,|$)')) {
      result.add(DakCategory.application1734);
    }
    if (matches(
      r'(?:वाहन\s*(?:रिलीज़?|रिहाई|अवमुक्ति)\s*(?:का\s*)?आदेश|vehicle\s+release\s+order)',
    )) {
      result.add(DakCategory.vehicleRelease);
    }
    // Explicit form labels/IDs can also come from operator-entered text.
    for (final category in DakCategory.values) {
      if (heading.split('\n').any((line) {
        final label = line
            .replaceFirst(
              RegExp(
                r'^\s*(?:डाक श्रेणी|श्रेणी|category|dak_category)\s*[:：]\s*',
                caseSensitive: false,
              ),
              '',
            )
            .trim();
        return label == category.label || label == category.name;
      }))
        result.add(category);
    }
    return List.unmodifiable(result);
  }

  static const _aliases = <String, String>{
    'अपराध संख्या': 'crime_no',
    'अपराध सं': 'crime_no',
    'मुअसं': 'crime_no',
    'मुअस': 'crime_no',
    'fir': 'crime_no',
    'मु अ सं': 'crime_no',
    'मु अ सं०': 'crime_no',
    'मु अ सं.': 'crime_no',
    'मु०अ०सं.': 'crime_no',
    'एफआईआर संख्या': 'crime_no',
    'fir no': 'crime_no',
    'fir no.': 'crime_no',
    'मु०अ०सं०': 'crime_no',
    'मु०अ०सं': 'crime_no',
    'मु.अ.सं.': 'crime_no',
    'मु.अ.सं': 'crime_no',
    'मुकदमा अपराध संख्या': 'crime_no',
    'अपराध सं०': 'crime_no',
    'अपराध सं.': 'crime_no',
    'crime no.': 'crime_no',
    'crime no': 'crime_no',
    'crime number': 'crime_no',
    'धारा': 'sections',
    'अन्तर्गत धारा': 'sections',
    'अंतर्गत धारा': 'sections',
    'u/s': 'sections',
    'धाराएँ': 'sections',
    'धाराएं': 'sections',
    'sections': 'sections',
    'section': 'sections',
    'आवेदक का नाम': 'applicant_name',
    'प्रार्थी का नाम': 'applicant_name',
    'आवेदक': 'applicant_name',
    'प्रार्थी': 'applicant_name',
    'प्रार्थी का पता': 'address',
    'आवेदक का पता': 'address',
    'विपक्षीगण के नाम': 'opponent_name',
    'विपक्षीगण के पते': 'opponent_address',
    'अभियुक्त': 'accused_name',
    'जमानतदार': 'surety_name',
    'प्रतिभू': 'surety_name',
    'साक्षी': 'recipient_name',
    'गवाह': 'recipient_name',
    'applicant name': 'applicant_name',
    'न्यायालय का नाम': 'court_name',
    'न्यायालय': 'court_name',
    'कोर्ट': 'court_name',
    'court': 'court_name',
    'court name': 'court_name',
    'तारीख पेशी': 'next_date',
    'पेशी': 'next_date',
    'पेशी दिनांक': 'next_date',
    'दिनांक पेशी': 'next_date',
    'अग्रिम पेशी': 'next_date',
    'पेशी की तारीख': 'next_date',
    'अग्रिम तिथि': 'next_date',
    'पेशी तिथि': 'next_date',
    'अग्रिम तारीख': 'next_date',
    'अगली सुनवाई': 'next_date',
    'hearing date': 'next_date',
    'अगली पेशी': 'next_date',
    'अगली तारीख': 'next_date',
    'next date': 'next_date',
    'अपील नंबर': 'appeal_no',
    'अपील संख्या': 'appeal_no',
    'appeal no': 'appeal_no',
    'appeal number': 'appeal_no',
    'वादी बनाम': 'parties',
    'पक्षकार': 'parties',
    'केस शीर्षक': 'parties',
    'parties': 'parties',
    'विपक्षी का नाम': 'opponent_name',
    'विपक्षी नाम': 'opponent_name',
    'विपक्षीगण': 'opponent_name',
    'विपक्षी': 'opponent_name',
    'opponent name': 'opponent_name',
    'विपक्षी का पता': 'opponent_address',
    'opponent address': 'opponent_address',
    'प्राप्तकर्ता का नाम': 'recipient_name',
    'प्राप्तकर्ता': 'recipient_name',
    'साक्षी का नाम': 'recipient_name',
    'गवाह का नाम': 'recipient_name',
    'साक्षी नाम': 'recipient_name',
    'समन प्राप्तकर्ता': 'recipient_name',
    'recipient name': 'recipient_name',
    'witness name': 'recipient_name',
    'पिता का नाम': 'father_name',
    'पिता': 'father_name',
    'father name': 'father_name',
    "father's name": 'father_name',
    'पता': 'address',
    'निवासी': 'address',
    'address': 'address',
    'मुकदमा संख्या': 'case_no',
    'मुकदमा नंबर': 'case_no',
    'केस नंबर': 'case_no',
    'वाद संख्या': 'case_no',
    'case no': 'case_no',
    'case no.': 'case_no',
    'मुकदमा सं०': 'case_no',
    'मु०न०': 'case_no',
    'मु.न.': 'case_no',
    'वाद सं०': 'case_no',
    'case number': 'case_no',
    'अभियुक्त का नाम': 'accused_name',
    'accused name': 'accused_name',
    'जमानतदार का नाम': 'surety_name',
    'surety name': 'surety_name',
    'वाहन संख्या': 'vehicle_no',
    'वाहन नंबर': 'vehicle_no',
    'vehicle no': 'vehicle_no',
    'vehicle number': 'vehicle_no',
    'विषय': 'subject',
    'subject': 'subject',
  };

  static final _labelPattern = _buildLabelPattern(const {});

  static bool isBuiltInLabel(String label) {
    final key = DakLearning.labelKey(label);
    return _aliases.containsKey(key) || DakRecord.fieldLabels.containsKey(key) ||
      DakRecord.fieldLabels.values.any((value) => value.toLowerCase() == key);
  }

  static RegExp _buildLabelPattern(Map<String, String> learned) {
    final aliases = <String>{
      ..._aliases.keys,
      ...DakRecord.fieldLabels.keys,
      ...DakRecord.fieldLabels.values,
      ...learned.keys.where((label) => !isBuiltInLabel(label)),
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    return RegExp(
      '(^|[\\n\\r,;।])[ \\t]*('
      '${aliases.map((label) => RegExp.escape(label).replaceAll(' ', r'[ \t]+')).join('|')}'
      r')(?=[ \t]|[:：–-])[ \t]*(?:[:：–-][ \t]*)?',
      caseSensitive: false,
      multiLine: true,
    );
  }

  static String? _labelKey(String label, Map<String,String> learned) {
    final normalized = DakLearning.labelKey(label);
    return _aliases[normalized] ??
      (DakRecord.fieldLabels.containsKey(normalized) ? normalized : null) ??
      DakRecord.fieldLabels.entries.where((e) =>
        DakLearning.labelKey(e.value) == normalized).firstOrNull?.key ??
      learned[normalized];
  }

  /// Explicitly delimited table recognition only. A single row with a
  /// complete header can establish fields; multiple rows cannot be merged
  /// into one correspondence. Whitespace alone is never a table delimiter.
  static ({String scalarText, List<DakLabelledValue> facts, bool ambiguous})
      _explicitTable(String text, Map<String,String> learned) {
    final lines = text.split(RegExp(r'\r\n|\r|\n'));
    final remaining = <String>[];
    final facts = <DakLabelledValue>[];
    var ambiguous = false, tables = 0;
    List<String> cells(String line, String delimiter) {
      var value = line.trim();
      if (delimiter == '|') {
        if (value.startsWith('|')) value = value.substring(1);
        if (value.endsWith('|')) value = value.substring(0,value.length-1);
      }
      return value.split(delimiter).map((part) => part.trim()).toList();
    }
    const ignored = {'क्र.सं.','क्रमांक','क्रम संख्या','क्र सं','s.no','s.no.','serial',
      'थाना','थाना का नाम','police station','आदेश तिथि','आदेश दिनांक','जारी दिनांक'};
    for (var i=0; i<lines.length; i++) {
      final line=lines[i];
      final delimiter=line.contains('|') ? '|' : line.contains('\t') ? '\t' : '';
      if (delimiter.isEmpty) { remaining.add(line); continue; }
      final labels=cells(line,delimiter);
      if (labels.length<2 || labels.length>16) { remaining.add(line); continue; }
      final keys=labels.map((label) => _labelKey(label,learned)).toList();
      final known=keys.whereType<String>().toList();
      if (known.length<2) { remaining.add(line); continue; }
      final invalidHeader = known.toSet().length!=known.length ||
          List.generate(labels.length,(j)=>j).any((j)=>keys[j]==null &&
            !ignored.contains(DakLearning.labelKey(labels[j])));
      if (invalidHeader) ambiguous=true;
      // Optional Markdown-style separator; OCR generally emits plain rows.
      var cursor=i+1;
      if (cursor<lines.length && lines[cursor].contains(delimiter) &&
          cells(lines[cursor],delimiter).every((v)=>RegExp(r'^:?-{2,}:?$').hasMatch(v))) cursor++;
      final rows=<String>[];
      while(cursor<lines.length && lines[cursor].trim().isNotEmpty &&
          lines[cursor].contains(delimiter)) {
        rows.add(lines[cursor++]);
      }
      if(rows.isEmpty) { ambiguous=true; continue; }
      tables++;
      if(tables>1 || rows.length!=1) ambiguous=true;
      final values=cells(rows.first,delimiter);
      if(values.length!=labels.length) {
        ambiguous=true;
      } else if(rows.length==1 && !invalidHeader) {
        for(var j=0;j<keys.length;j++) {
          final key=keys[j];
          if(key==null || values[j].isEmpty) continue;
          facts.add(DakLabelledValue(key, DakLearning.labelKey(labels[j]),
            values[j], '$line\n${rows.first}'));
        }
      }
      i=cursor-1;
    }
    return (scalarText:remaining.join('\n'),facts:facts,ambiguous:ambiguous);
  }

  /// Source-preserving labelled facts, shared by the batch intake parser.
  /// List order is the order in the letter. Conflicts remain visible to parse.
  static List<DakLabelledValue> labelledValues(String text, {
    Map<String, String> learned = const {},
  }) {
    final pattern = learned.isEmpty ? _labelPattern : _buildLabelPattern(learned);
    final matches = pattern.allMatches(text).toList();
    final result = <DakLabelledValue>[];
    var consumedThrough = -1;
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      if (match.start < consumedThrough) continue;
      final label = DakLearning.labelKey(match.group(2)!);
      final key = _labelKey(label, learned);
      if (key == null) continue;
      var end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      // A following free-standing line is prose, never part of the scalar
      // field. Explicit labels may contain spaces, but values cannot consume
      // a whole subsequent document heading.
      final newline = text.indexOf(RegExp(r'[\r\n]'), match.end);
      if (newline >= 0 && newline < end) end = newline;
      var value = text
          .substring(match.end, end)
          .replaceFirst(RegExp(r'[\s,;।]+$'), '')
          .trim();
      // An explicitly labelled numbered opponent block is one multi-person
      // value. Keep each name and its address together; do not treat the
      // addresses inside the block as the applicant's address.
      if (key == 'opponent_name' && label == 'विपक्षीगण' &&
          value.isEmpty && newline == end &&
          RegExp(r'[:：]\s*
      // Only an explicit colon and a narrow set of unambiguous fields may
      // consume exactly one adjacent value line.
      if (value.isEmpty && newline == end &&
          const {'crime_no','case_no','next_date','court_name','sections'}.contains(key) &&
          RegExp(r'[:：]\s*$').hasMatch(text.substring(match.start,match.end))) {
        final nextStart = text.startsWith('\r\n',newline) ? newline+2 : newline+1;
        final nextBreak=text.indexOf(RegExp(r'[\r\n]'),nextStart);
        final nextEnd=nextBreak<0 ? text.length : nextBreak;
        final nextValue=text.substring(nextStart,nextEnd).trim();
        final nextMatch=i+1<matches.length ? matches[i+1].start : text.length;
        if(nextValue.isNotEmpty && nextEnd<=nextMatch &&
            !nextValue.contains('|') && categoriesIn(nextValue).isEmpty &&
            _normalize(key,nextValue)!=null &&
            (key!='court_name' || DakLearning.validCourt(nextValue))) {
          value=nextValue;
          end=nextEnd;
        }
      }
      final evidence = text
          .substring(match.start, end)
          .replaceFirst(RegExp(r'^[\s,;।]+'), '')
          .replaceFirst(RegExp(r'[\s,;।]+$'), '')
          .trim();
      if (key == 'recipient_name' && const {'समन', 'सम्मन'}.contains(value))
        continue;
      if (value.isNotEmpty) {
        result.add(DakLabelledValue(key, label, value, evidence));
      }
    }
    return List.unmodifiable(result);
  }

  /// Separates explicitly entered letters. A blank paragraph or a repeated
  /// heading starts a new letter; blank lines before another field remain in
  /// the same letter. PDF page grouping is deliberately handled separately.
  static List<String> splitLetters(String text) {
    if (text.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException(
        'डाक का पाठ बहुत लंबा है। कम डाक साथ में डालें।',
      );
    }
    final lines = text
        .trim()
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAllMapped(
          RegExp(
            r'।[ \t]+(?=(?:प्रार्थना\s*पत्र\s*आत्मसमर्पण|आत्मसमर्पण\s*(?:सूचना|आवेदन)|सूचना\s*आत्मसमर्पण|साक्षी\s*(?:समन|सम्मन)|मध्यस्थता\s*(?:केन्द्र|केंद्र)|जमानत(?:दार)?\s*सत्यापन|अग्रिम\s*जमानत|वाहन\s*रिलीज|उच्च\s*न्यायालय|धारा\s*173\s*\(\s*4\s*\)))',
          ),
          (_) => '।\n',
        )
        .split('\n');
    final result = <String>[];
    var current = <String>[];
    var paragraphBreak = false;
    bool hasFacts(List<String> value) =>
        labelledValues(value.join('\n')).isNotEmpty;
    void finish() {
      final letter = current.join('\n').trim();
      if (letter.isNotEmpty) result.add(letter);
      current = [];
    }

    for (final line in lines) {
      final value = line.trim();
      if (value.isEmpty) {
        paragraphBreak = current.isNotEmpty;
        continue;
      }
      // The heading is the part before inline fields, including a conventional
      // 1. / 2) list prefix. A court name inside a label is never a heading.
      final unnumbered = value.replaceFirst(
        RegExp(r'^\s*[0-9०-९]+[.)]\s*'),
        '',
      );
      final startsWithSummons = RegExp(r'^साक्षी\s*(?:समन|सम्मन)(?:\s|,|$)')
          .hasMatch(unnumbered);
      final startsWith1734 = RegExp(r'^(?:धारा\s*)?173\s*\(\s*4\s*\)(?:\s|,|$)')
          .hasMatch(PrintedOcrParser.digits(unnumbered));
      final isField =
          !startsWithSummons && !startsWith1734 &&
          _labelPattern.firstMatch(unnumbered)?.start == 0;
      final knownHeading = !isField && categoriesIn(unnumbered).isNotEmpty;
      if (current.isNotEmpty &&
          ((paragraphBreak && !isField) ||
              (knownHeading && hasFacts(current)))) {
        finish();
      }
      if (paragraphBreak && current.isNotEmpty) current.add('');
      current.add(line);
      paragraphBreak = false;
    }
    finish();
    return List.unmodifiable(result);
  }

  static String? normalizeField(String key, String raw) => _normalize(key, raw);

  static String? _normalize(String key, String raw) {
    final value = raw.trim();
    final maxLength = const {'address','opponent_address','recipient_name','opponent_name'}.contains(key) ? 2000 : 500;
    if (value.isEmpty ||
        value.length > maxLength ||
        const {
          '-',
          '—',
          'null',
          'unknown',
          'n/a',
          'अज्ञात',
        }.contains(value.toLowerCase())) {
      return null;
    }
    if (key == 'next_date') {
      final date = PrintedOcrParser.date(
        PrintedOcrParser.digits(value).replaceAll('.', '/'),
      );
      return date != null && DakRecord.validDate(date) ? date : null;
    }
    if (key == 'crime_no' || key == 'case_no') {
      final number = PrintedOcrParser.digits(value)
          .replaceAll(RegExp(r'\s+'), '');
      return RegExp(r'^\d{1,12}(?:/\d{2,4})?$').hasMatch(number)
          ? number
          : null;
    }
    return value;
  }

  // The procedural provision naming a 173(4) petition is not the
  // substantive offence section. Explicit other offence sections still pass.
  static bool _procedural1734(DakCategory? category, String key, String value) =>
      category == DakCategory.application1734 && key == 'sections' &&
      RegExp(r'^173\s*\(\s*4\s*\)(?:\s*(?:BNSS|बीएनएसएस|भारतीय नागरिक सुरक्षा संहिता))?(?:\s*(?:प्रार्थना\s*पत्र|आवेदन))?\s*[।.]?    String text, {
    DakCategory? category,
    int page = 1,
    String? sourceDocument,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    if (text.length > PrintedOcrParser.maxTextChars ||
        page < 0 ||
        page > 100000) {
      throw const FormatException('डाक OCR पाठ या पृष्ठ सीमा अमान्य है।');
    }
    final categories = categoriesIn(text);
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther
            ? DakCategory.other
            : null);
    final learned = chosen == null ? const <String,String>{} : learning.forCategory(chosen);
    final table = _explicitTable(text, learned);
    final multipleHeadings = _hasMultipleHeadings(text);
    final requiresDocumentSplit = multipleHeadings || table.ambiguous;
    final warnings = <String>[];
    if (table.ambiguous) warnings.add('तालिका में कई पंक्तियाँ या अस्पष्ट कॉलम हैं। एक डाक की पंक्ति चुनकर अलग समीक्षा करें।');
    if (multipleHeadings) {
      warnings.add(
        'एक पृष्ठ में कई डाक शीर्षक मिले। एक पत्र का हिस्सा काटकर जाँचें या जानकारी स्वयं भरें।',
      );
    }
    if (categories.length > 1) {
      warnings.add(
        'दस्तावेज़ में कई श्रेणियों के संकेत हैं। श्रेणी और पृष्ठ स्वयं जाँचें।',
      );
    } else if (chosen == null) {
      warnings.add(
        'डाक की श्रेणी स्पष्ट नहीं है। श्रेणी चुनकर जानकारी जाँचें।',
      );
    }
    if (category != null &&
        categories.isNotEmpty &&
        !categories.contains(category)) {
      warnings.add(
        'चुनी श्रेणी और दस्तावेज़ का शीर्षक अलग हैं। मूल दस्तावेज़ जाँचें।',
      );
    }
    if (fallbackToOther && categories.isEmpty && category == null) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final values = <String, Map<String, String>>{};
    final allowed = requiresDocumentSplit
        ? <String>{}
        : chosen?.fieldKeys.toSet() ?? <String>{};
    // Read explicit labels both in a column and in prose such as
    // "अपराध संख्या 25/2025, धारा 323,504 IPC, आवेदक राम". A comma is
    // only a separator when followed by another registered label, so comma-
    // separated sections, names and addresses stay intact. Evidence remains
    // a verbatim slice of the source rather than a rewritten synthetic line.
    final labelled = labelledValues(table.scalarText, learned: learned);
    for (final item in [...labelled, ...table.facts]) {
      final key = item.key;
      if (!allowed.contains(key) || _procedural1734(chosen, key, item.value)) continue;
      if ((item.label == 'प्रार्थी का पता' || item.label == 'आवेदक का पता') &&
          chosen != DakCategory.application1734)
        continue;
      final parsedValue = _normalize(key, item.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value == null ||
          (key == 'next_date' &&
              !hasHearingDateRole(table.facts.contains(item) ? '${item.label}: ${item.value}' : item.evidence, expectedDate: value)))
        continue;
      values.putIfAbsent(key, () => {})[value] = item.evidence;
    }
    // Preserve the existing parser's supported FIR shorthand, court headers,
    // dashed labels and date validation. Only category-allowed scalar fields
    // enter this draft; case/person/status data stays out of correspondence.
    for (final candidate in PrintedOcrParser.parse(table.scalarText).candidates) {
      if (candidate.alternative || candidate.superseded || candidate.isPerson)
        continue;
      final key = candidate.key == 'court' ? 'court_name' : candidate.key;
      if (!const {
            'crime_no',
            'case_no',
            'sections',
            'court_name',
            'next_date',
            'parties',
          }.contains(key) ||
          !allowed.contains(key) ||
          _procedural1734(chosen, key, candidate.value) ||
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false) ||
          labelledValues(candidate.rawLine, learned: learned).length > 1)
        continue;
      final parsedValue = _normalize(key, candidate.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value != null &&
          (key != 'next_date' ||
              hasHearingDateRole(candidate.rawLine, expectedDate: value)))
        values.putIfAbsent(key, () => {})[value] = candidate.rawLine.trim();
    }
    final fields = <String, String>{};
    final evidence = <String, String>{};
    final conflictedFields = <String>{};
    for (final entry in values.entries) {
      if (entry.value.length == 1) {
        fields[entry.key] = entry.value.keys.single;
        evidence[entry.key] = entry.value.values.single;
      } else {
        conflictedFields.add(entry.key);
        warnings.add(
          '${DakRecord.fieldLabels[entry.key]} के कई मान मिले; यह फ़ील्ड खाली रखी गई।',
        );
      }
    }
    return DakOcrResult(
      rawText: text,
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }

  /// Existing OCR retains primary/alternate recognition streams in rawText.
  /// Compare alternate streams within each page; contradictory values are not
  /// chosen. Never let the last page overwrite an earlier letter's identity.
  /// Unknown pages can use Other without hiding conflicting known categories.
  static List<DakOcrResult> parseDraft(
    OcrDraft draft, {
    DakCategory? category,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    final markers = _pageMarker.allMatches(draft.rawText).toList();
    if (draft.pageCount < 1 ||
        draft.pageCount > PrintedOcrParser.maxPages ||
        draft.rawText.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException('डाक OCR दस्तावेज़ की सीमा अमान्य है।');
    }
    if (markers.isEmpty) {
      if (draft.pageCount != 1) {
        throw const FormatException('डाक OCR पृष्ठ पहचान उपलब्ध नहीं है।');
      }
      return [
        parse(
          draft.rawText,
          category: category,
          learning: learning,
          page: draft.sourcePageNumbers.firstOrNull ?? 1,
          sourceDocument: draft.sourceDocuments.firstOrNull,
          fallbackToOther:
              fallbackToOther && categoriesIn(draft.rawText).isEmpty,
        ),
      ];
    }
    final pages = <int, List<String>>{};
    for (var i = 0; i < markers.length; i++) {
      final number = int.parse(markers[i].group(1)!);
      if (number < 1 || number > draft.pageCount) {
        throw const FormatException('डाक OCR पृष्ठ पहचान अमान्य है।');
      }
      pages
          .putIfAbsent(number, () => [])
          .add(
            draft.rawText
                .substring(
                  markers[i].end,
                  i + 1 < markers.length
                      ? markers[i + 1].start
                      : draft.rawText.length,
                )
                .trim(),
          );
    }
    return [
      for (final page in pages.keys.toList()..sort())
        _combineAlternatives(
          pages[page]!,
          page: draft.sourcePageNumbers.isEmpty
              ? page
              : draft.sourcePageNumbers[page - 1],
          category: category,
          fallbackToOther: fallbackToOther,
          learning: learning,
          sourceDocument: draft.sourceDocuments.length >= page
              ? draft.sourceDocuments[page - 1]
              : null,
        ),
    ];
  }

  static DakOcrResult _combineAlternatives(
    List<String> texts, {
    required int page,
    required DakCategory? category,
    required bool fallbackToOther,
    String? sourceDocument,
    DakLearning learning = DakLearning.empty,
  }) {
    final categories = {for (final text in texts) ...categoriesIn(text)};
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther && categories.isEmpty
            ? DakCategory.other
            : null);
    final parsed = texts
        .map(
          (text) => parse(
            text,
            page: page,
            category: chosen,
            learning: learning,
            sourceDocument: sourceDocument,
          ),
        )
        .toList();
    final values = <String, Map<String, String>>{};
    final warnings = <String>{for (final result in parsed) ...result.warnings};
    if (fallbackToOther && category == null && categories.isEmpty) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final conflictedFields = <String>{
      for (final result in parsed) ...result.conflictedFields,
    };
    final requiresDocumentSplit = parsed.any(
      (result) => result.requiresDocumentSplit,
    );
    if (categories.length > 1)
      warnings.add('OCR पाठों में श्रेणी अलग है। श्रेणी स्वयं चुनें।');
    for (final result in parsed) {
      for (final field in result.fields.entries) {
        values.putIfAbsent(field.key, () => {})[field.value] =
            result.evidence[field.key]!;
      }
    }
    final fields = <String, String>{}, evidence = <String, String>{};
    if (chosen != null && !requiresDocumentSplit) {
      for (final entry in values.entries) {
        if (entry.value.length == 1 && !conflictedFields.contains(entry.key)) {
          fields[entry.key] = entry.value.keys.single;
          evidence[entry.key] = entry.value.values.single;
        } else {
          conflictedFields.add(entry.key);
          warnings.add(
            '${DakRecord.fieldLabels[entry.key]} के OCR पाठ अलग हैं; फ़ील्ड खाली रखी गई।',
          );
        }
      }
    }
    return DakOcrResult(
      rawText: texts.first,
      readings: List.unmodifiable(texts),
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }
}

/// An exact source slice and its explicit role label. No field values are
/// inferred and normalization happens only after a category is selected.
class DakLabelledValue {
  const DakLabelledValue(this.key, this.label, this.value, this.evidence);
  final String key, label, value, evidence;
}
).hasMatch(text.substring(match.start, match.end))) {
        var cursor = text.startsWith('\r\n', newline) ? newline + 2 : newline + 1;
        final rows = <String>[];
        var blockEnd = end;
        while (cursor < text.length) {
          final nextBreak = text.indexOf(RegExp(r'[\r\n]'), cursor);
          final nextEnd = nextBreak < 0 ? text.length : nextBreak;
          final row = text.substring(cursor, nextEnd).trim();
          if (!RegExp(r'^[0-9०-९]+[.)]\s*\S').hasMatch(row)) break;
          rows.add(row);
          blockEnd = nextEnd;
          cursor = nextBreak < 0 ? text.length :
              (text.startsWith('\r\n', nextBreak) ? nextBreak + 2 : nextBreak + 1);
        }
        if (rows.isNotEmpty) {
          value = rows.join('\n');
          end = blockEnd;
          consumedThrough = blockEnd;
        }
      }
      // Handwritten/printed OCR often moves the value to the next line.
      // Only an explicit colon and a narrow set of unambiguous fields may
      // consume exactly one adjacent value line.
      if (value.isEmpty && newline == end &&
          const {'crime_no','case_no','next_date','court_name','sections'}.contains(key) &&
          RegExp(r'[:：]\s*$').hasMatch(text.substring(match.start,match.end))) {
        final nextStart = text.startsWith('\r\n',newline) ? newline+2 : newline+1;
        final nextBreak=text.indexOf(RegExp(r'[\r\n]'),nextStart);
        final nextEnd=nextBreak<0 ? text.length : nextBreak;
        final nextValue=text.substring(nextStart,nextEnd).trim();
        final nextMatch=i+1<matches.length ? matches[i+1].start : text.length;
        if(nextValue.isNotEmpty && nextEnd<=nextMatch &&
            !nextValue.contains('|') && categoriesIn(nextValue).isEmpty &&
            _normalize(key,nextValue)!=null &&
            (key!='court_name' || DakLearning.validCourt(nextValue))) {
          value=nextValue;
          end=nextEnd;
        }
      }
      final evidence = text
          .substring(match.start, end)
          .replaceFirst(RegExp(r'^[\s,;।]+'), '')
          .replaceFirst(RegExp(r'[\s,;।]+$'), '')
          .trim();
      if (key == 'recipient_name' && const {'समन', 'सम्मन'}.contains(value))
        continue;
      if (value.isNotEmpty) {
        result.add(DakLabelledValue(key, label, value, evidence));
      }
    }
    return List.unmodifiable(result);
  }

  /// Separates explicitly entered letters. A blank paragraph or a repeated
  /// heading starts a new letter; blank lines before another field remain in
  /// the same letter. PDF page grouping is deliberately handled separately.
  static List<String> splitLetters(String text) {
    if (text.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException(
        'डाक का पाठ बहुत लंबा है। कम डाक साथ में डालें।',
      );
    }
    final lines = text
        .trim()
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAllMapped(
          RegExp(
            r'।[ \t]+(?=(?:प्रार्थना\s*पत्र\s*आत्मसमर्पण|आत्मसमर्पण\s*(?:सूचना|आवेदन)|सूचना\s*आत्मसमर्पण|साक्षी\s*(?:समन|सम्मन)|मध्यस्थता\s*(?:केन्द्र|केंद्र)|जमानत(?:दार)?\s*सत्यापन|अग्रिम\s*जमानत|वाहन\s*रिलीज|उच्च\s*न्यायालय|धारा\s*173\s*\(\s*4\s*\)))',
          ),
          (_) => '।\n',
        )
        .split('\n');
    final result = <String>[];
    var current = <String>[];
    var paragraphBreak = false;
    bool hasFacts(List<String> value) =>
        labelledValues(value.join('\n')).isNotEmpty;
    void finish() {
      final letter = current.join('\n').trim();
      if (letter.isNotEmpty) result.add(letter);
      current = [];
    }

    for (final line in lines) {
      final value = line.trim();
      if (value.isEmpty) {
        paragraphBreak = current.isNotEmpty;
        continue;
      }
      // The heading is the part before inline fields, including a conventional
      // 1. / 2) list prefix. A court name inside a label is never a heading.
      final unnumbered = value.replaceFirst(
        RegExp(r'^\s*[0-9०-९]+[.)]\s*'),
        '',
      );
      final startsWithSummons = RegExp(r'^साक्षी\s*(?:समन|सम्मन)(?:\s|,|$)')
          .hasMatch(unnumbered);
      final isField =
          !startsWithSummons &&
          _labelPattern.firstMatch(unnumbered)?.start == 0;
      final knownHeading = !isField && categoriesIn(unnumbered).isNotEmpty;
      if (current.isNotEmpty &&
          ((paragraphBreak && !isField) ||
              (knownHeading && hasFacts(current)))) {
        finish();
      }
      if (paragraphBreak && current.isNotEmpty) current.add('');
      current.add(line);
      paragraphBreak = false;
    }
    finish();
    return List.unmodifiable(result);
  }

  static String? normalizeField(String key, String raw) => _normalize(key, raw);

  static String? _normalize(String key, String raw) {
    final value = raw.trim();
    final maxLength = const {'address','opponent_address','recipient_name','opponent_name'}.contains(key) ? 2000 : 500;
    if (value.isEmpty ||
        value.length > maxLength ||
        const {
          '-',
          '—',
          'null',
          'unknown',
          'n/a',
          'अज्ञात',
        }.contains(value.toLowerCase())) {
      return null;
    }
    if (key == 'next_date') {
      final date = PrintedOcrParser.date(
        PrintedOcrParser.digits(value).replaceAll('.', '/'),
      );
      return date != null && DakRecord.validDate(date) ? date : null;
    }
    if (key == 'crime_no' || key == 'case_no') {
      final number = PrintedOcrParser.digits(value)
          .replaceAll(RegExp(r'\s+'), '');
      return RegExp(r'^\d{1,12}(?:/\d{2,4})?$').hasMatch(number)
          ? number
          : null;
    }
    return value;
  }

  static DakOcrResult parse(
    String text, {
    DakCategory? category,
    int page = 1,
    String? sourceDocument,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    if (text.length > PrintedOcrParser.maxTextChars ||
        page < 0 ||
        page > 100000) {
      throw const FormatException('डाक OCR पाठ या पृष्ठ सीमा अमान्य है।');
    }
    final categories = categoriesIn(text);
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther
            ? DakCategory.other
            : null);
    final learned = chosen == null ? const <String,String>{} : learning.forCategory(chosen);
    final table = _explicitTable(text, learned);
    final multipleHeadings = _hasMultipleHeadings(text);
    final requiresDocumentSplit = multipleHeadings || table.ambiguous;
    final warnings = <String>[];
    if (table.ambiguous) warnings.add('तालिका में कई पंक्तियाँ या अस्पष्ट कॉलम हैं। एक डाक की पंक्ति चुनकर अलग समीक्षा करें।');
    if (multipleHeadings) {
      warnings.add(
        'एक पृष्ठ में कई डाक शीर्षक मिले। एक पत्र का हिस्सा काटकर जाँचें या जानकारी स्वयं भरें।',
      );
    }
    if (categories.length > 1) {
      warnings.add(
        'दस्तावेज़ में कई श्रेणियों के संकेत हैं। श्रेणी और पृष्ठ स्वयं जाँचें।',
      );
    } else if (chosen == null) {
      warnings.add(
        'डाक की श्रेणी स्पष्ट नहीं है। श्रेणी चुनकर जानकारी जाँचें।',
      );
    }
    if (category != null &&
        categories.isNotEmpty &&
        !categories.contains(category)) {
      warnings.add(
        'चुनी श्रेणी और दस्तावेज़ का शीर्षक अलग हैं। मूल दस्तावेज़ जाँचें।',
      );
    }
    if (fallbackToOther && categories.isEmpty && category == null) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final values = <String, Map<String, String>>{};
    final allowed = requiresDocumentSplit
        ? <String>{}
        : chosen?.fieldKeys.toSet() ?? <String>{};
    // Read explicit labels both in a column and in prose such as
    // "अपराध संख्या 25/2025, धारा 323,504 IPC, आवेदक राम". A comma is
    // only a separator when followed by another registered label, so comma-
    // separated sections, names and addresses stay intact. Evidence remains
    // a verbatim slice of the source rather than a rewritten synthetic line.
    final labelled = labelledValues(table.scalarText, learned: learned);
    for (final item in [...labelled, ...table.facts]) {
      final key = item.key;
      if (!allowed.contains(key)) continue;
      if ((item.label == 'प्रार्थी का पता' || item.label == 'आवेदक का पता') &&
          chosen != DakCategory.application1734)
        continue;
      final parsedValue = _normalize(key, item.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value == null ||
          (key == 'next_date' &&
              !hasHearingDateRole(table.facts.contains(item) ? '${item.label}: ${item.value}' : item.evidence, expectedDate: value)))
        continue;
      values.putIfAbsent(key, () => {})[value] = item.evidence;
    }
    // Preserve the existing parser's supported FIR shorthand, court headers,
    // dashed labels and date validation. Only category-allowed scalar fields
    // enter this draft; case/person/status data stays out of correspondence.
    for (final candidate in PrintedOcrParser.parse(table.scalarText).candidates) {
      if (candidate.alternative || candidate.superseded || candidate.isPerson)
        continue;
      final key = candidate.key == 'court' ? 'court_name' : candidate.key;
      if (!const {
            'crime_no',
            'case_no',
            'sections',
            'court_name',
            'next_date',
            'parties',
          }.contains(key) ||
          !allowed.contains(key) ||
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false) ||
          labelledValues(candidate.rawLine, learned: learned).length > 1)
        continue;
      final parsedValue = _normalize(key, candidate.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value != null &&
          (key != 'next_date' ||
              hasHearingDateRole(candidate.rawLine, expectedDate: value)))
        values.putIfAbsent(key, () => {})[value] = candidate.rawLine.trim();
    }
    final fields = <String, String>{};
    final evidence = <String, String>{};
    final conflictedFields = <String>{};
    for (final entry in values.entries) {
      if (entry.value.length == 1) {
        fields[entry.key] = entry.value.keys.single;
        evidence[entry.key] = entry.value.values.single;
      } else {
        conflictedFields.add(entry.key);
        warnings.add(
          '${DakRecord.fieldLabels[entry.key]} के कई मान मिले; यह फ़ील्ड खाली रखी गई।',
        );
      }
    }
    return DakOcrResult(
      rawText: text,
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }

  /// Existing OCR retains primary/alternate recognition streams in rawText.
  /// Compare alternate streams within each page; contradictory values are not
  /// chosen. Never let the last page overwrite an earlier letter's identity.
  /// Unknown pages can use Other without hiding conflicting known categories.
  static List<DakOcrResult> parseDraft(
    OcrDraft draft, {
    DakCategory? category,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    final markers = _pageMarker.allMatches(draft.rawText).toList();
    if (draft.pageCount < 1 ||
        draft.pageCount > PrintedOcrParser.maxPages ||
        draft.rawText.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException('डाक OCR दस्तावेज़ की सीमा अमान्य है।');
    }
    if (markers.isEmpty) {
      if (draft.pageCount != 1) {
        throw const FormatException('डाक OCR पृष्ठ पहचान उपलब्ध नहीं है।');
      }
      return [
        parse(
          draft.rawText,
          category: category,
          learning: learning,
          page: draft.sourcePageNumbers.firstOrNull ?? 1,
          sourceDocument: draft.sourceDocuments.firstOrNull,
          fallbackToOther:
              fallbackToOther && categoriesIn(draft.rawText).isEmpty,
        ),
      ];
    }
    final pages = <int, List<String>>{};
    for (var i = 0; i < markers.length; i++) {
      final number = int.parse(markers[i].group(1)!);
      if (number < 1 || number > draft.pageCount) {
        throw const FormatException('डाक OCR पृष्ठ पहचान अमान्य है।');
      }
      pages
          .putIfAbsent(number, () => [])
          .add(
            draft.rawText
                .substring(
                  markers[i].end,
                  i + 1 < markers.length
                      ? markers[i + 1].start
                      : draft.rawText.length,
                )
                .trim(),
          );
    }
    return [
      for (final page in pages.keys.toList()..sort())
        _combineAlternatives(
          pages[page]!,
          page: draft.sourcePageNumbers.isEmpty
              ? page
              : draft.sourcePageNumbers[page - 1],
          category: category,
          fallbackToOther: fallbackToOther,
          learning: learning,
          sourceDocument: draft.sourceDocuments.length >= page
              ? draft.sourceDocuments[page - 1]
              : null,
        ),
    ];
  }

  static DakOcrResult _combineAlternatives(
    List<String> texts, {
    required int page,
    required DakCategory? category,
    required bool fallbackToOther,
    String? sourceDocument,
    DakLearning learning = DakLearning.empty,
  }) {
    final categories = {for (final text in texts) ...categoriesIn(text)};
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther && categories.isEmpty
            ? DakCategory.other
            : null);
    final parsed = texts
        .map(
          (text) => parse(
            text,
            page: page,
            category: chosen,
            learning: learning,
            sourceDocument: sourceDocument,
          ),
        )
        .toList();
    final values = <String, Map<String, String>>{};
    final warnings = <String>{for (final result in parsed) ...result.warnings};
    if (fallbackToOther && category == null && categories.isEmpty) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final conflictedFields = <String>{
      for (final result in parsed) ...result.conflictedFields,
    };
    final requiresDocumentSplit = parsed.any(
      (result) => result.requiresDocumentSplit,
    );
    if (categories.length > 1)
      warnings.add('OCR पाठों में श्रेणी अलग है। श्रेणी स्वयं चुनें।');
    for (final result in parsed) {
      for (final field in result.fields.entries) {
        values.putIfAbsent(field.key, () => {})[field.value] =
            result.evidence[field.key]!;
      }
    }
    final fields = <String, String>{}, evidence = <String, String>{};
    if (chosen != null && !requiresDocumentSplit) {
      for (final entry in values.entries) {
        if (entry.value.length == 1 && !conflictedFields.contains(entry.key)) {
          fields[entry.key] = entry.value.keys.single;
          evidence[entry.key] = entry.value.values.single;
        } else {
          conflictedFields.add(entry.key);
          warnings.add(
            '${DakRecord.fieldLabels[entry.key]} के OCR पाठ अलग हैं; फ़ील्ड खाली रखी गई।',
          );
        }
      }
    }
    return DakOcrResult(
      rawText: texts.first,
      readings: List.unmodifiable(texts),
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }
}

/// An exact source slice and its explicit role label. No field values are
/// inferred and normalization happens only after a category is selected.
class DakLabelledValue {
  const DakLabelledValue(this.key, this.label, this.value, this.evidence);
  final String key, label, value, evidence;
}
,
        caseSensitive: false).hasMatch(PrintedOcrParser.digits(value.trim()));

  static DakOcrResult parse(
    String text, {
    DakCategory? category,
    int page = 1,
    String? sourceDocument,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    if (text.length > PrintedOcrParser.maxTextChars ||
        page < 0 ||
        page > 100000) {
      throw const FormatException('डाक OCR पाठ या पृष्ठ सीमा अमान्य है।');
    }
    final categories = categoriesIn(text);
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther
            ? DakCategory.other
            : null);
    final learned = chosen == null ? const <String,String>{} : learning.forCategory(chosen);
    final table = _explicitTable(text, learned);
    final multipleHeadings = _hasMultipleHeadings(text);
    final requiresDocumentSplit = multipleHeadings || table.ambiguous;
    final warnings = <String>[];
    if (table.ambiguous) warnings.add('तालिका में कई पंक्तियाँ या अस्पष्ट कॉलम हैं। एक डाक की पंक्ति चुनकर अलग समीक्षा करें।');
    if (multipleHeadings) {
      warnings.add(
        'एक पृष्ठ में कई डाक शीर्षक मिले। एक पत्र का हिस्सा काटकर जाँचें या जानकारी स्वयं भरें।',
      );
    }
    if (categories.length > 1) {
      warnings.add(
        'दस्तावेज़ में कई श्रेणियों के संकेत हैं। श्रेणी और पृष्ठ स्वयं जाँचें।',
      );
    } else if (chosen == null) {
      warnings.add(
        'डाक की श्रेणी स्पष्ट नहीं है। श्रेणी चुनकर जानकारी जाँचें।',
      );
    }
    if (category != null &&
        categories.isNotEmpty &&
        !categories.contains(category)) {
      warnings.add(
        'चुनी श्रेणी और दस्तावेज़ का शीर्षक अलग हैं। मूल दस्तावेज़ जाँचें।',
      );
    }
    if (fallbackToOther && categories.isEmpty && category == null) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final values = <String, Map<String, String>>{};
    final allowed = requiresDocumentSplit
        ? <String>{}
        : chosen?.fieldKeys.toSet() ?? <String>{};
    // Read explicit labels both in a column and in prose such as
    // "अपराध संख्या 25/2025, धारा 323,504 IPC, आवेदक राम". A comma is
    // only a separator when followed by another registered label, so comma-
    // separated sections, names and addresses stay intact. Evidence remains
    // a verbatim slice of the source rather than a rewritten synthetic line.
    final labelled = labelledValues(table.scalarText, learned: learned);
    for (final item in [...labelled, ...table.facts]) {
      final key = item.key;
      if (!allowed.contains(key)) continue;
      if ((item.label == 'प्रार्थी का पता' || item.label == 'आवेदक का पता') &&
          chosen != DakCategory.application1734)
        continue;
      final parsedValue = _normalize(key, item.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value == null ||
          (key == 'next_date' &&
              !hasHearingDateRole(table.facts.contains(item) ? '${item.label}: ${item.value}' : item.evidence, expectedDate: value)))
        continue;
      values.putIfAbsent(key, () => {})[value] = item.evidence;
    }
    // Preserve the existing parser's supported FIR shorthand, court headers,
    // dashed labels and date validation. Only category-allowed scalar fields
    // enter this draft; case/person/status data stays out of correspondence.
    for (final candidate in PrintedOcrParser.parse(table.scalarText).candidates) {
      if (candidate.alternative || candidate.superseded || candidate.isPerson)
        continue;
      final key = candidate.key == 'court' ? 'court_name' : candidate.key;
      if (!const {
            'crime_no',
            'case_no',
            'sections',
            'court_name',
            'next_date',
            'parties',
          }.contains(key) ||
          !allowed.contains(key) ||
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false) ||
          labelledValues(candidate.rawLine, learned: learned).length > 1)
        continue;
      final parsedValue = _normalize(key, candidate.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value != null &&
          (key != 'next_date' ||
              hasHearingDateRole(candidate.rawLine, expectedDate: value)))
        values.putIfAbsent(key, () => {})[value] = candidate.rawLine.trim();
    }
    final fields = <String, String>{};
    final evidence = <String, String>{};
    final conflictedFields = <String>{};
    for (final entry in values.entries) {
      if (entry.value.length == 1) {
        fields[entry.key] = entry.value.keys.single;
        evidence[entry.key] = entry.value.values.single;
      } else {
        conflictedFields.add(entry.key);
        warnings.add(
          '${DakRecord.fieldLabels[entry.key]} के कई मान मिले; यह फ़ील्ड खाली रखी गई।',
        );
      }
    }
    return DakOcrResult(
      rawText: text,
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }

  /// Existing OCR retains primary/alternate recognition streams in rawText.
  /// Compare alternate streams within each page; contradictory values are not
  /// chosen. Never let the last page overwrite an earlier letter's identity.
  /// Unknown pages can use Other without hiding conflicting known categories.
  static List<DakOcrResult> parseDraft(
    OcrDraft draft, {
    DakCategory? category,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    final markers = _pageMarker.allMatches(draft.rawText).toList();
    if (draft.pageCount < 1 ||
        draft.pageCount > PrintedOcrParser.maxPages ||
        draft.rawText.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException('डाक OCR दस्तावेज़ की सीमा अमान्य है।');
    }
    if (markers.isEmpty) {
      if (draft.pageCount != 1) {
        throw const FormatException('डाक OCR पृष्ठ पहचान उपलब्ध नहीं है।');
      }
      return [
        parse(
          draft.rawText,
          category: category,
          learning: learning,
          page: draft.sourcePageNumbers.firstOrNull ?? 1,
          sourceDocument: draft.sourceDocuments.firstOrNull,
          fallbackToOther:
              fallbackToOther && categoriesIn(draft.rawText).isEmpty,
        ),
      ];
    }
    final pages = <int, List<String>>{};
    for (var i = 0; i < markers.length; i++) {
      final number = int.parse(markers[i].group(1)!);
      if (number < 1 || number > draft.pageCount) {
        throw const FormatException('डाक OCR पृष्ठ पहचान अमान्य है।');
      }
      pages
          .putIfAbsent(number, () => [])
          .add(
            draft.rawText
                .substring(
                  markers[i].end,
                  i + 1 < markers.length
                      ? markers[i + 1].start
                      : draft.rawText.length,
                )
                .trim(),
          );
    }
    return [
      for (final page in pages.keys.toList()..sort())
        _combineAlternatives(
          pages[page]!,
          page: draft.sourcePageNumbers.isEmpty
              ? page
              : draft.sourcePageNumbers[page - 1],
          category: category,
          fallbackToOther: fallbackToOther,
          learning: learning,
          sourceDocument: draft.sourceDocuments.length >= page
              ? draft.sourceDocuments[page - 1]
              : null,
        ),
    ];
  }

  static DakOcrResult _combineAlternatives(
    List<String> texts, {
    required int page,
    required DakCategory? category,
    required bool fallbackToOther,
    String? sourceDocument,
    DakLearning learning = DakLearning.empty,
  }) {
    final categories = {for (final text in texts) ...categoriesIn(text)};
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther && categories.isEmpty
            ? DakCategory.other
            : null);
    final parsed = texts
        .map(
          (text) => parse(
            text,
            page: page,
            category: chosen,
            learning: learning,
            sourceDocument: sourceDocument,
          ),
        )
        .toList();
    final values = <String, Map<String, String>>{};
    final warnings = <String>{for (final result in parsed) ...result.warnings};
    if (fallbackToOther && category == null && categories.isEmpty) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final conflictedFields = <String>{
      for (final result in parsed) ...result.conflictedFields,
    };
    final requiresDocumentSplit = parsed.any(
      (result) => result.requiresDocumentSplit,
    );
    if (categories.length > 1)
      warnings.add('OCR पाठों में श्रेणी अलग है। श्रेणी स्वयं चुनें।');
    for (final result in parsed) {
      for (final field in result.fields.entries) {
        values.putIfAbsent(field.key, () => {})[field.value] =
            result.evidence[field.key]!;
      }
    }
    final fields = <String, String>{}, evidence = <String, String>{};
    if (chosen != null && !requiresDocumentSplit) {
      for (final entry in values.entries) {
        if (entry.value.length == 1 && !conflictedFields.contains(entry.key)) {
          fields[entry.key] = entry.value.keys.single;
          evidence[entry.key] = entry.value.values.single;
        } else {
          conflictedFields.add(entry.key);
          warnings.add(
            '${DakRecord.fieldLabels[entry.key]} के OCR पाठ अलग हैं; फ़ील्ड खाली रखी गई।',
          );
        }
      }
    }
    return DakOcrResult(
      rawText: texts.first,
      readings: List.unmodifiable(texts),
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }
}

/// An exact source slice and its explicit role label. No field values are
/// inferred and normalization happens only after a category is selected.
class DakLabelledValue {
  const DakLabelledValue(this.key, this.label, this.value, this.evidence);
  final String key, label, value, evidence;
}
).hasMatch(text.substring(match.start, match.end))) {
        var cursor = text.startsWith('\r\n', newline) ? newline + 2 : newline + 1;
        final rows = <String>[];
        var blockEnd = end;
        while (cursor < text.length) {
          final nextBreak = text.indexOf(RegExp(r'[\r\n]'), cursor);
          final nextEnd = nextBreak < 0 ? text.length : nextBreak;
          final row = text.substring(cursor, nextEnd).trim();
          if (!RegExp(r'^[0-9०-९]+[.)]\s*\S').hasMatch(row)) break;
          rows.add(row);
          blockEnd = nextEnd;
          cursor = nextBreak < 0 ? text.length :
              (text.startsWith('\r\n', nextBreak) ? nextBreak + 2 : nextBreak + 1);
        }
        if (rows.isNotEmpty) {
          value = rows.join('\n');
          end = blockEnd;
          consumedThrough = blockEnd;
        }
      }
      // Handwritten/printed OCR often moves the value to the next line.
      // Only an explicit colon and a narrow set of unambiguous fields may
      // consume exactly one adjacent value line.
      if (value.isEmpty && newline == end &&
          const {'crime_no','case_no','next_date','court_name','sections'}.contains(key) &&
          RegExp(r'[:：]\s*$').hasMatch(text.substring(match.start,match.end))) {
        final nextStart = text.startsWith('\r\n',newline) ? newline+2 : newline+1;
        final nextBreak=text.indexOf(RegExp(r'[\r\n]'),nextStart);
        final nextEnd=nextBreak<0 ? text.length : nextBreak;
        final nextValue=text.substring(nextStart,nextEnd).trim();
        final nextMatch=i+1<matches.length ? matches[i+1].start : text.length;
        if(nextValue.isNotEmpty && nextEnd<=nextMatch &&
            !nextValue.contains('|') && categoriesIn(nextValue).isEmpty &&
            _normalize(key,nextValue)!=null &&
            (key!='court_name' || DakLearning.validCourt(nextValue))) {
          value=nextValue;
          end=nextEnd;
        }
      }
      final evidence = text
          .substring(match.start, end)
          .replaceFirst(RegExp(r'^[\s,;।]+'), '')
          .replaceFirst(RegExp(r'[\s,;।]+$'), '')
          .trim();
      if (key == 'recipient_name' && const {'समन', 'सम्मन'}.contains(value))
        continue;
      if (value.isNotEmpty) {
        result.add(DakLabelledValue(key, label, value, evidence));
      }
    }
    return List.unmodifiable(result);
  }

  /// Separates explicitly entered letters. A blank paragraph or a repeated
  /// heading starts a new letter; blank lines before another field remain in
  /// the same letter. PDF page grouping is deliberately handled separately.
  static List<String> splitLetters(String text) {
    if (text.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException(
        'डाक का पाठ बहुत लंबा है। कम डाक साथ में डालें।',
      );
    }
    final lines = text
        .trim()
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAllMapped(
          RegExp(
            r'।[ \t]+(?=(?:प्रार्थना\s*पत्र\s*आत्मसमर्पण|आत्मसमर्पण\s*(?:सूचना|आवेदन)|सूचना\s*आत्मसमर्पण|साक्षी\s*(?:समन|सम्मन)|मध्यस्थता\s*(?:केन्द्र|केंद्र)|जमानत(?:दार)?\s*सत्यापन|अग्रिम\s*जमानत|वाहन\s*रिलीज|उच्च\s*न्यायालय|धारा\s*173\s*\(\s*4\s*\)))',
          ),
          (_) => '।\n',
        )
        .split('\n');
    final result = <String>[];
    var current = <String>[];
    var paragraphBreak = false;
    bool hasFacts(List<String> value) =>
        labelledValues(value.join('\n')).isNotEmpty;
    void finish() {
      final letter = current.join('\n').trim();
      if (letter.isNotEmpty) result.add(letter);
      current = [];
    }

    for (final line in lines) {
      final value = line.trim();
      if (value.isEmpty) {
        paragraphBreak = current.isNotEmpty;
        continue;
      }
      // The heading is the part before inline fields, including a conventional
      // 1. / 2) list prefix. A court name inside a label is never a heading.
      final unnumbered = value.replaceFirst(
        RegExp(r'^\s*[0-9०-९]+[.)]\s*'),
        '',
      );
      final startsWithSummons = RegExp(r'^साक्षी\s*(?:समन|सम्मन)(?:\s|,|$)')
          .hasMatch(unnumbered);
      final isField =
          !startsWithSummons &&
          _labelPattern.firstMatch(unnumbered)?.start == 0;
      final knownHeading = !isField && categoriesIn(unnumbered).isNotEmpty;
      if (current.isNotEmpty &&
          ((paragraphBreak && !isField) ||
              (knownHeading && hasFacts(current)))) {
        finish();
      }
      if (paragraphBreak && current.isNotEmpty) current.add('');
      current.add(line);
      paragraphBreak = false;
    }
    finish();
    return List.unmodifiable(result);
  }

  static String? normalizeField(String key, String raw) => _normalize(key, raw);

  static String? _normalize(String key, String raw) {
    final value = raw.trim();
    final maxLength = const {'address','opponent_address','recipient_name','opponent_name'}.contains(key) ? 2000 : 500;
    if (value.isEmpty ||
        value.length > maxLength ||
        const {
          '-',
          '—',
          'null',
          'unknown',
          'n/a',
          'अज्ञात',
        }.contains(value.toLowerCase())) {
      return null;
    }
    if (key == 'next_date') {
      final date = PrintedOcrParser.date(
        PrintedOcrParser.digits(value).replaceAll('.', '/'),
      );
      return date != null && DakRecord.validDate(date) ? date : null;
    }
    if (key == 'crime_no' || key == 'case_no') {
      final number = PrintedOcrParser.digits(value)
          .replaceAll(RegExp(r'\s+'), '');
      return RegExp(r'^\d{1,12}(?:/\d{2,4})?$').hasMatch(number)
          ? number
          : null;
    }
    return value;
  }

  static DakOcrResult parse(
    String text, {
    DakCategory? category,
    int page = 1,
    String? sourceDocument,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    if (text.length > PrintedOcrParser.maxTextChars ||
        page < 0 ||
        page > 100000) {
      throw const FormatException('डाक OCR पाठ या पृष्ठ सीमा अमान्य है।');
    }
    final categories = categoriesIn(text);
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther
            ? DakCategory.other
            : null);
    final learned = chosen == null ? const <String,String>{} : learning.forCategory(chosen);
    final table = _explicitTable(text, learned);
    final multipleHeadings = _hasMultipleHeadings(text);
    final requiresDocumentSplit = multipleHeadings || table.ambiguous;
    final warnings = <String>[];
    if (table.ambiguous) warnings.add('तालिका में कई पंक्तियाँ या अस्पष्ट कॉलम हैं। एक डाक की पंक्ति चुनकर अलग समीक्षा करें।');
    if (multipleHeadings) {
      warnings.add(
        'एक पृष्ठ में कई डाक शीर्षक मिले। एक पत्र का हिस्सा काटकर जाँचें या जानकारी स्वयं भरें।',
      );
    }
    if (categories.length > 1) {
      warnings.add(
        'दस्तावेज़ में कई श्रेणियों के संकेत हैं। श्रेणी और पृष्ठ स्वयं जाँचें।',
      );
    } else if (chosen == null) {
      warnings.add(
        'डाक की श्रेणी स्पष्ट नहीं है। श्रेणी चुनकर जानकारी जाँचें।',
      );
    }
    if (category != null &&
        categories.isNotEmpty &&
        !categories.contains(category)) {
      warnings.add(
        'चुनी श्रेणी और दस्तावेज़ का शीर्षक अलग हैं। मूल दस्तावेज़ जाँचें।',
      );
    }
    if (fallbackToOther && categories.isEmpty && category == null) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final values = <String, Map<String, String>>{};
    final allowed = requiresDocumentSplit
        ? <String>{}
        : chosen?.fieldKeys.toSet() ?? <String>{};
    // Read explicit labels both in a column and in prose such as
    // "अपराध संख्या 25/2025, धारा 323,504 IPC, आवेदक राम". A comma is
    // only a separator when followed by another registered label, so comma-
    // separated sections, names and addresses stay intact. Evidence remains
    // a verbatim slice of the source rather than a rewritten synthetic line.
    final labelled = labelledValues(table.scalarText, learned: learned);
    for (final item in [...labelled, ...table.facts]) {
      final key = item.key;
      if (!allowed.contains(key)) continue;
      if ((item.label == 'प्रार्थी का पता' || item.label == 'आवेदक का पता') &&
          chosen != DakCategory.application1734)
        continue;
      final parsedValue = _normalize(key, item.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value == null ||
          (key == 'next_date' &&
              !hasHearingDateRole(table.facts.contains(item) ? '${item.label}: ${item.value}' : item.evidence, expectedDate: value)))
        continue;
      values.putIfAbsent(key, () => {})[value] = item.evidence;
    }
    // Preserve the existing parser's supported FIR shorthand, court headers,
    // dashed labels and date validation. Only category-allowed scalar fields
    // enter this draft; case/person/status data stays out of correspondence.
    for (final candidate in PrintedOcrParser.parse(table.scalarText).candidates) {
      if (candidate.alternative || candidate.superseded || candidate.isPerson)
        continue;
      final key = candidate.key == 'court' ? 'court_name' : candidate.key;
      if (!const {
            'crime_no',
            'case_no',
            'sections',
            'court_name',
            'next_date',
            'parties',
          }.contains(key) ||
          !allowed.contains(key) ||
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false) ||
          labelledValues(candidate.rawLine, learned: learned).length > 1)
        continue;
      final parsedValue = _normalize(key, candidate.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value != null &&
          (key != 'next_date' ||
              hasHearingDateRole(candidate.rawLine, expectedDate: value)))
        values.putIfAbsent(key, () => {})[value] = candidate.rawLine.trim();
    }
    final fields = <String, String>{};
    final evidence = <String, String>{};
    final conflictedFields = <String>{};
    for (final entry in values.entries) {
      if (entry.value.length == 1) {
        fields[entry.key] = entry.value.keys.single;
        evidence[entry.key] = entry.value.values.single;
      } else {
        conflictedFields.add(entry.key);
        warnings.add(
          '${DakRecord.fieldLabels[entry.key]} के कई मान मिले; यह फ़ील्ड खाली रखी गई।',
        );
      }
    }
    return DakOcrResult(
      rawText: text,
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }

  /// Existing OCR retains primary/alternate recognition streams in rawText.
  /// Compare alternate streams within each page; contradictory values are not
  /// chosen. Never let the last page overwrite an earlier letter's identity.
  /// Unknown pages can use Other without hiding conflicting known categories.
  static List<DakOcrResult> parseDraft(
    OcrDraft draft, {
    DakCategory? category,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
  }) {
    final markers = _pageMarker.allMatches(draft.rawText).toList();
    if (draft.pageCount < 1 ||
        draft.pageCount > PrintedOcrParser.maxPages ||
        draft.rawText.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException('डाक OCR दस्तावेज़ की सीमा अमान्य है।');
    }
    if (markers.isEmpty) {
      if (draft.pageCount != 1) {
        throw const FormatException('डाक OCR पृष्ठ पहचान उपलब्ध नहीं है।');
      }
      return [
        parse(
          draft.rawText,
          category: category,
          learning: learning,
          page: draft.sourcePageNumbers.firstOrNull ?? 1,
          sourceDocument: draft.sourceDocuments.firstOrNull,
          fallbackToOther:
              fallbackToOther && categoriesIn(draft.rawText).isEmpty,
        ),
      ];
    }
    final pages = <int, List<String>>{};
    for (var i = 0; i < markers.length; i++) {
      final number = int.parse(markers[i].group(1)!);
      if (number < 1 || number > draft.pageCount) {
        throw const FormatException('डाक OCR पृष्ठ पहचान अमान्य है।');
      }
      pages
          .putIfAbsent(number, () => [])
          .add(
            draft.rawText
                .substring(
                  markers[i].end,
                  i + 1 < markers.length
                      ? markers[i + 1].start
                      : draft.rawText.length,
                )
                .trim(),
          );
    }
    return [
      for (final page in pages.keys.toList()..sort())
        _combineAlternatives(
          pages[page]!,
          page: draft.sourcePageNumbers.isEmpty
              ? page
              : draft.sourcePageNumbers[page - 1],
          category: category,
          fallbackToOther: fallbackToOther,
          learning: learning,
          sourceDocument: draft.sourceDocuments.length >= page
              ? draft.sourceDocuments[page - 1]
              : null,
        ),
    ];
  }

  static DakOcrResult _combineAlternatives(
    List<String> texts, {
    required int page,
    required DakCategory? category,
    required bool fallbackToOther,
    String? sourceDocument,
    DakLearning learning = DakLearning.empty,
  }) {
    final categories = {for (final text in texts) ...categoriesIn(text)};
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther && categories.isEmpty
            ? DakCategory.other
            : null);
    final parsed = texts
        .map(
          (text) => parse(
            text,
            page: page,
            category: chosen,
            learning: learning,
            sourceDocument: sourceDocument,
          ),
        )
        .toList();
    final values = <String, Map<String, String>>{};
    final warnings = <String>{for (final result in parsed) ...result.warnings};
    if (fallbackToOther && category == null && categories.isEmpty) {
      warnings.add('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।');
    }
    final conflictedFields = <String>{
      for (final result in parsed) ...result.conflictedFields,
    };
    final requiresDocumentSplit = parsed.any(
      (result) => result.requiresDocumentSplit,
    );
    if (categories.length > 1)
      warnings.add('OCR पाठों में श्रेणी अलग है। श्रेणी स्वयं चुनें।');
    for (final result in parsed) {
      for (final field in result.fields.entries) {
        values.putIfAbsent(field.key, () => {})[field.value] =
            result.evidence[field.key]!;
      }
    }
    final fields = <String, String>{}, evidence = <String, String>{};
    if (chosen != null && !requiresDocumentSplit) {
      for (final entry in values.entries) {
        if (entry.value.length == 1 && !conflictedFields.contains(entry.key)) {
          fields[entry.key] = entry.value.keys.single;
          evidence[entry.key] = entry.value.values.single;
        } else {
          conflictedFields.add(entry.key);
          warnings.add(
            '${DakRecord.fieldLabels[entry.key]} के OCR पाठ अलग हैं; फ़ील्ड खाली रखी गई।',
          );
        }
      }
    }
    return DakOcrResult(
      rawText: texts.first,
      readings: List.unmodifiable(texts),
      page: page,
      sourceDocument: sourceDocument,
      category: chosen,
      categories: categories,
      fields: fields,
      evidence: evidence,
      warnings: warnings,
      conflictedFields: conflictedFields,
      requiresDocumentSplit: requiresDocumentSplit,
    );
  }
}

/// An exact source slice and its explicit role label. No field values are
/// inferred and normalization happens only after a category is selected.
class DakLabelledValue {
  const DakLabelledValue(this.key, this.label, this.value, this.evidence);
  final String key, label, value, evidence;
}
