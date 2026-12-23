part of 'dak_ocr_parser.dart';

abstract final class _DakFactEngine {
  static const _aliases = <String, String>{
    ...UniversalParserLabels.commonFields,
    ...UniversalParserLabels.dakFields,
    'आवेदक का नाम एवं पता': 'applicant_name',
    'साक्षी का नाम एवं पता': 'recipient_name',
    'संबंधित व्यक्ति': 'recipient_name',
    'वादी का नाम': 'recipient_name',
    'वादी': 'recipient_name',
    'अभियुक्त का नाम एवं पता': 'accused_name',
    'जमानतदार का नाम एवं पता': 'surety_name',
    'विपक्षीगण का नाम एवं पता': 'opponent_name',
    'अभियुक्त का पता': 'person_accused_address',
    'जमानतदार का पता': 'person_surety_address',
    'साक्षी का पता': 'person_witness_address',
    'पति का नाम': 'person_relative',
    'पत्नी का नाम': 'person_relative',
    'माता का नाम': 'person_relative',
    'साक्षी का मोबाइल नंबर': 'witness_phone',
    'गवाह का मोबाइल नंबर': 'witness_phone',
    'साक्षी का मोबाइल': 'witness_phone',
    'गवाह का फोन': 'witness_phone',
    'अपराध संख्या': 'crime_no',
    'अपराध सँख्या': 'crime_no',
    'अपराध संख्या०': 'crime_no',
    'अन्तर्गत धारा': 'sections',
    'अंतर्गत धारा': 'sections',
    'न्यायलय': 'court_name',
    'अभ्युक्त का नाम': 'accused_name',
    'साक्शी का नाम': 'recipient_name',
    'जमानत दार का नाम': 'surety_name',
    'नियत तिथि': 'next_date',
    'नियत दिनांक': 'next_date',
    'रिपोर्ट हेतु नियत तिथि': 'next_date',
    'उपस्थित होने की तिथि': 'next_date',
    'वाहन पंजीकरण संख्या': 'vehicle_no',
    'प्रतिवादी का नाम': 'opponent_name',
    'प्रतिवादी का पता': 'opponent_address',
    'विपक्षीगण का पता': 'opponent_address',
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
    'u/s': 'sections',
    'धाराएँ': 'sections',
    'धाराएं': 'sections',
    'sections': 'sections',
    'section': 'sections',
    'आवेदक का नाम': 'applicant_name',
    'प्रार्थी का नाम': 'applicant_name',
    'प्रार्थिनी का नाम': 'applicant_name',
    'आवेदिका का नाम': 'applicant_name',
    'आवेदक': 'applicant_name',
    'प्रार्थी': 'applicant_name',
    'प्रार्थी का पता': 'address',
    'प्रार्थिनी का पता': 'address',
    'आवेदिका का पता': 'address',
    'आवेदक का पता': 'address',
    'विपक्षीगण के नाम': 'opponent_name',
    'विपक्षीगण के पते': 'opponent_address',
    'अभियुक्त': 'accused_name',
    'जमानतदार': 'surety_name',
    'जमानतदार के नाम': 'surety_name',
    'साक्षीगण': 'recipient_name',
    'अभियुक्तगण': 'accused_name',
    'प्रतिभू': 'surety_name',
    'साक्षी': 'recipient_name',
    'गवाह': 'recipient_name',
    'applicant name': 'applicant_name',
    'न्यायालय का नाम': 'court_name',
    'प्राप्तकर्ता न्यायालय': 'court_name',
    'डाक प्राप्त होने का न्यायालय': 'court_name',
    'प्राप्ति न्यायालय': 'court_name',
    'receiving court': 'court_name',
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
    'आपराधिक अपील संख्या': 'appeal_no', 'criminal appeal no': 'appeal_no',
    'appeal no': 'appeal_no',
    'appeal number': 'appeal_no',
    'वादी बनाम': 'parties',
    'पक्षकार': 'parties',
    'वाद शीर्षक': 'parties',
    'केस शीर्षक': 'parties',
    'parties': 'parties',
    'विपक्षी का नाम': 'opponent_name',
    'विपक्षी संख्या': 'opponent_number',
    'विपक्षी क्रमांक': 'opponent_number',
    'प्रतिवादी संख्या': 'opponent_number', 'respondent number': 'opponent_number',
    'विपक्षी नाम': 'opponent_name',
    'विपक्षीगण': 'opponent_name',
    'विपक्षी': 'opponent_name',
    'opponent name': 'opponent_name',
    'विपक्षी का पता': 'opponent_address',
    'opponent address': 'opponent_address',
    'प्राप्तकर्ता का नाम': 'recipient_name',
    'प्राप्तकर्ता': 'recipient_name',
    'साक्षी का नाम': 'recipient_name',
    'साक्षी संख्या': 'witness_number',
    'साक्षी क्रमांक': 'witness_number',
    'गवाह संख्या': 'witness_number', 'witness number': 'witness_number',
    'sakshi sankhya': 'witness_number', 'sthai pata': 'person_permanent_address',
    'अभियुक्त संख्या': 'accused_number', 'अभियुक्त क्रमांक': 'accused_number', 'accused number': 'accused_number',
    'pno नंबर': 'person_pno', 'pno number': 'person_pno', 'pno': 'person_pno', 'पीएनओ नंबर': 'person_pno',
    'स्थायी पता': 'person_permanent_address', 'permanent address': 'person_permanent_address',
    'वर्तमान पता': 'address', 'current address': 'address',
    'कुल साक्षियों की संख्या': 'witness_total',
    'गवाह का नाम': 'recipient_name',
    'साक्षी नाम': 'recipient_name',
    'समन प्राप्तकर्ता': 'recipient_name',
    'recipient name': 'recipient_name',
    'witness name': 'recipient_name',
    'पिता का नाम': 'father_name',
    'अभियुक्त के पिता का नाम': 'father_name',
    'साक्षी के पिता का नाम': 'father_name',
    'विपक्षी के पिता का नाम': 'father_name',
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
    'पत्र का अन्य विवरण': 'document_details',
    'वाहन विवरण': 'document_details',
    'वाहन का विवरण': 'document_details',
    'वस्तु विवरण': 'document_details',
    'मोबाइल विवरण': 'document_details',
    'मोबाइल का विवरण': 'document_details',
    'मोबाइल संख्या': 'document_details',
    'मोबाइल नंबर': 'document_details',
    'imei': 'document_details',
    'आदेश तिथि': 'document_details',
    'आदेश दिनांक': 'document_details',
    'फैसला तिथि': 'document_details',
    'फैसला दिनांक': 'document_details',
    'निर्णय दिनांक': 'document_details',
    'निस्तारण': 'document_details',
    'परिणाम': 'document_details',
    'निर्णय': 'document_details',
    'प्रगति विवरण': 'document_details',
    'आख्या विवरण': 'document_details',
    'अनुपालन विवरण': 'document_details',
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

  /// Resolve only an exact registered column name for clipboard tables.
  static String? typedLabelKey(String label) => _labelKey(label, const {});

  static final _fuzzyScalars = <String, String>{
    for (final entry in _aliases.entries)
      if (const {'crime_no','case_no','appeal_no','sections','court_name'}.contains(entry.value))
        entry.key: entry.value,
  };
  static String? _fuzzyScalar(String label) =>
      SmartParserCore.uniqueLabel(label, _fuzzyScalars);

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
      final keys=labels.map((label) => _labelKey(label,learned) ?? SmartParserCore.tableField(label)).toList();
      final known=keys.whereType<String>().toList();
      if (known.length<2) { remaining.add(line); continue; }
      final scalarKeys = known.where((key) => key != 'document_details').toList();
      final normalizedLabels = labels.map(DakLearning.labelKey).toList();
      final invalidHeader = scalarKeys.toSet().length != scalarKeys.length ||
          normalizedLabels.toSet().length != normalizedLabels.length ||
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
    bool typed = false,
  }) {
    final pattern = learned.isEmpty ? _labelPattern : _buildLabelPattern(learned);
    final found = <RegExpMatch>[...pattern.allMatches(text)];
    // A colon is explicit even when an operator omitted the comma between
    // fields. Retain verbatim offsets and prefer the longer matched label.
    final aliases = <String>{
      ..._aliases.keys, ...DakRecord.fieldLabels.keys,
      ...DakRecord.fieldLabels.values, ...learned.keys,
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    final inlineLabels = aliases
        .map((label) => RegExp.escape(label).replaceAll(' ', r'[ \t]+'))
        .join('|');
    final inline = RegExp(
      r'([ \t]+)(' + inlineLabels + r')[ \t]*[:：][ \t]*',
      caseSensitive: false,
    );
    found.addAll(inline.allMatches(text));
    final generic = RegExp(
      r'(^|[\n\r,;।])[ \t]*([A-Za-z\u0900-\u097f\u200b-\u200d. ]{5,48})[ \t]*[:：][ \t]*',
      multiLine: true,
    );
    found.addAll(generic.allMatches(text).where((match) =>
      _labelKey(match.group(2)!, learned) == null &&
      _fuzzyScalar(match.group(2)!) != null));

    if (typed) {
      // A whitespace-only boundary is safe for well-known scalar labels
      // immediately followed by a number/date or an explicit court code.
      final scalar = RegExp(
        r'([ \t]+)(अपराध संख्या|मु\.अ\.सं\.|मुअसं|मुकदमा संख्या|मुकदमा नंबर|वाद संख्या|केस नंबर|crime no\.?|case no\.?|धारा|तारीख पेशी|अग्रिम तिथि|पेशी)(?=[ \t]+[0-9०-९])[ \t]+',
        caseSensitive: false,
      );
      final court = RegExp(
        r'([ \t]+)(न्यायालय का नाम|न्यायालय|कोर्ट|court name|court)(?=[ \t]+(?:CJM|ACJM|ADJ|ASJ|JM|DJ|ADR|सीजेएम|एसीजेएम|एडीजे)(?:[ \t0-9०-९-]|$))[ \t]+',
        caseSensitive: false,
      );
      found.addAll(scalar.allMatches(text));
      found.addAll(court.allMatches(text));
    }
    found.sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order != 0 ? order : b.end.compareTo(a.end);
    });
    final matches = <RegExpMatch>[];
    for (final match in found) {
      if (matches.isEmpty || match.start >= matches.last.end) matches.add(match);
    }
    final result = <DakLabelledValue>[];
    var consumedThrough = -1;
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      if (match.start < consumedThrough) continue;
      final label = DakLearning.labelKey(match.group(2)!);
      final key = _labelKey(label, learned) ?? _fuzzyScalar(label);
      if (key == null) continue;
      // A recognised standalone letter heading is not a person's name.
      // Inline comma-separated fields are independent of the letter heading.
      final lineStart = text.lastIndexOf(RegExp(r'[\r\n,;।]'), match.end - 1) + 1;
      final lineBreak = text.indexOf(RegExp(r'[\r\n,;।]'), match.end);
      final lineText = text.substring(lineStart, lineBreak < 0 ? text.length : lineBreak).trim();
      // Do not tokenize the suffix "न्यायालय:" / "court:" of the High
      // Court letterhead as the field for the receiving court.
      if (key == 'court_name' &&
          _DakFieldPolicy._highCourtHeading.hasMatch(lineText) &&
          (const {'न्यायालय', 'court'}.contains(label) ||
              _DakFieldPolicy._highCourtHeading.hasMatch(label))) continue;
      if (typed && key == 'surety_name' &&
          RegExp(r'^जमानत(?:दार)?\s*(?:का\s*)?सत्यापन$').hasMatch(lineText)) {
        continue;
      }
      if (!RegExp(r'[:：]').hasMatch(text.substring(match.start,match.end)) &&
          DakRecord.letterSubjectType(lineText) != null &&
          const {'accused_name','recipient_name','applicant_name'}.contains(key)) continue;

      // The new inline matcher can start in the middle of a qualified label
      // ("पिछली पेशी:", "previous hearing date:"). Do not lose the preceding
      // qualifier and turn an old/cancelled date into a current hearing.
      // A new clause after punctuation or a newline is independent.
      if (key == 'next_date' &&
          !RegExp(r'[\r\n,;।]').hasMatch(match.group(1) ?? '')) {
        final boundary = text.lastIndexOf(RegExp(r'[\r\n,;।]'), match.start);
        final prefix = text.substring(boundary + 1, match.start);
        if (RegExp(
          r'(?:पिछल[ीेा]|पूर्व|गत|बीती|निरस्त|रद्द|\b(?:previous|last|cancelled|canceled)\b)(?:\s+(?:सुनवाई\s+की|hearing))?\s*$',
          caseSensitive: false,
        ).hasMatch(prefix)) continue;
      }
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
      // Explicit numbered opposition: retain each name and its address as
      // one value. Nested addresses must not overwrite the applicant address.
      if (const {'opponent_name','surety_name','recipient_name','accused_name'}.contains(key) &&
          const {'विपक्षीगण','विपक्षीगण के नाम','जमानतदार के नाम','साक्षीगण','अभियुक्तगण'}.contains(label) &&
          value.isEmpty && newline == end &&
          RegExp(r'[:：]\s*$').hasMatch(text.substring(match.start, match.end))) {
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
            !nextValue.contains('|') && _DakCategoryEngine.categoriesIn(nextValue).isEmpty &&
            _DakFieldPolicy._normalize(key,nextValue)!=null &&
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
  static List<String> splitLetters(String text, {
    DakLearning learning = DakLearning.empty,
    bool preserveParagraphs = false,
  }) {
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
            r'।[ \t]+(?=(?:प्रार्थना\s*पत्र\s*आत्मसमर्पण|आत्मसमर्पण\s*(?:सूचना|आवेदन)|सूचना\s*आत्मसमर्पण|साक्षी\s*(?:समन|सम्मन)|मध्यस्थता\s*(?:केन्द्र|केंद्र)|जमानत(?:दार)?\s*सत्यापन|अग्रिम\s*जमानत|वाहन\s*रिलीज|प्रार्थना\s*पत्र\s*वास्ते\s*(?:आत्मसमर्पण|रिलीज़?|अवमुक्त)|बादहू\s*रिलीज़?|अवमुक्त\s*कि[एये]+\s*जाने\s*वाहन|मोबाइल\s*(?:फोन\s*)?रिलीज़?|पर्चा\s*फैसला|प्रगति\s*आख्या|उच्च\s*न्यायालय|(?:धारा\s*)?173\s*\(\s*4\s*\)))',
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
      final knownHeading = (!isField || DakRecord.letterSubjectType(unnumbered) != null || learning.categoryForHeading(unnumbered) != null) && _DakCategoryEngine.categoriesIn(unnumbered, learning: learning).isNotEmpty;
      final numberedOpponent = !knownHeading &&
          RegExp(r'^[0-9०-९]+[.)]\s*\S').hasMatch(value) &&
          current.any((line) => RegExp(r'^\s*विपक्षीगण\s*[:：]').hasMatch(line));
      if (current.isNotEmpty &&
          ((!preserveParagraphs && paragraphBreak && !isField && !numberedOpponent) ||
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

}
