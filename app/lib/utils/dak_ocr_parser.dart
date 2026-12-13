import '../models/dak_record.dart';
import 'printed_ocr_parser.dart';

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
    this.sourceDocument,
    this.requiresDocumentSplit = false,
  }) : categories = List.unmodifiable(categories),
       fields = Map.unmodifiable(fields),
       evidence = Map.unmodifiable(evidence),
       conflictedFields = Set.unmodifiable(conflictedFields),
       warnings = List.unmodifiable(warnings);

  final String rawText;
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
      r'(?:तारीख\s*पेशी|पेशी(?:\s*(?:की\s*तारीख|तिथि|दिनांक))?|अगली\s*(?:सुनवाई|तारीख|तिथि)|अग्रिम\s*(?:तिथि|तारीख)|next[_\s]+(?:hearing\s+)?date|hearing\s+date|date\s+of\s+(?:hearing|appearance)|appearance\s+date|उपस्थित(?:ि)?\s*(?:होने\s*)?(?:की\s*)?(?:तिथि|तारीख))\s*[:：.\-–]?\s*(?:को\s*)?(\d{4}-\d{2}-\d{2}|\d{1,2}[-/.]\d{1,2}[-/.]\d{4})',
      caseSensitive: false,
    ).allMatches(text);
    for (final match in matches) {
      final date = PrintedOcrParser.date(match.group(1)!.replaceAll('.', '/'));
      if (date == null || (expectedDate != null && date != expectedDate)) continue;
      final lineStart = text.lastIndexOf('\n', match.start);
      final lineEnd = text.indexOf('\n', match.end);
      final line = text.substring(lineStart < 0 ? 0 : lineStart + 1,
        lineEnd < 0 ? text.length : lineEnd);
      if (!RegExp(r'पिछल|पूर्व\s*पेशी|निरस्त|रद्द|नहीं|\b(?:previous|last|cancelled|canceled|not)\b',
          caseSensitive: false).hasMatch(line)) return true;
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
      r'(?:(?:प्रार्थना\s*पत्र|आवेदन)[^\n]{0,80}आत्मसमर्पण|आत्मसमर्पण\s*(?:हेतु\s*)?(?:प्रार्थना\s*पत्र|आवेदन)|surrender\s+application)',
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
    if (matches(r'(?:जमानत(?:दार)?\s*(?:का\s*)?सत्यापन|surety\s+verification)')) {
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
    if (matches(r'(?:^\s*|(?:धारा|section)\s*)173\s*\(\s*4\s*\)') &&
        matches(r'(?:प्रार्थना\s*पत्र|आवेदन|application)')) {
      result.add(DakCategory.application1734);
    }
    if (matches(r'(?:वाहन\s*(?:रिलीज|रिहाई|अवमुक्ति)|vehicle\s+release)')) {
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
    'मु अ सं': 'crime_no',
    'crime no': 'crime_no',
    'crime number': 'crime_no',
    'धारा': 'sections',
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
    'court': 'court_name',
    'court name': 'court_name',
    'तारीख पेशी': 'next_date',
    'पेशी दिनांक': 'next_date',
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
    'parties': 'parties',
    'विपक्षी का नाम': 'opponent_name',
    'विपक्षी नाम': 'opponent_name',
    'विपक्षीगण': 'opponent_name',
    'opponent name': 'opponent_name',
    'विपक्षी का पता': 'opponent_address',
    'opponent address': 'opponent_address',
    'प्राप्तकर्ता का नाम': 'recipient_name',
    'प्राप्तकर्ता': 'recipient_name',
    'साक्षी का नाम': 'recipient_name',
    'गवाह का नाम': 'recipient_name',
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
    'वाद संख्या': 'case_no',
    'case no': 'case_no',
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

  static String? _normalize(String key, String raw) {
    final value = raw.trim();
    if (value.isEmpty ||
        value.length > 500 ||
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
  }) {
    if (text.length > PrintedOcrParser.maxTextChars ||
        page < 0 ||
        page > 100000) {
      throw const FormatException('डाक OCR पाठ या पृष्ठ सीमा अमान्य है।');
    }
    final categories = categoriesIn(text);
    final chosen =
        category ?? (categories.length == 1 ? categories.single : null);
    final warnings = <String>[];
    final requiresDocumentSplit = _hasMultipleHeadings(text);
    if (requiresDocumentSplit) {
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
    final values = <String, Map<String, String>>{};
    final allowed = requiresDocumentSplit
        ? <String>{}
        : chosen?.fieldKeys.toSet() ?? <String>{};
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final match = RegExp(r'^\s*([^:：–-]+?)\s*[:：–-]\s*(.+?)\s*$')
          .firstMatch(line);
      if (match == null) continue;
      final label = match
          .group(1)!
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'\s+'), ' ');
      final key =
          _aliases[label] ??
          (DakRecord.fieldLabels.containsKey(label) ? label : null) ??
          DakRecord.fieldLabels.entries
              .where((e) => e.value == label)
              .firstOrNull
              ?.key;
      if (key == null || !allowed.contains(key)) continue;
      if ((label == 'प्रार्थी का पता' || label == 'आवेदक का पता') &&
          chosen != DakCategory.application1734) continue;
      final value = _normalize(key, match.group(2)!);
      if (value == null || (key == 'next_date' &&
          !hasHearingDateRole(line, expectedDate: value))) continue;
      values.putIfAbsent(key, () => {})[value] = line.trim();
    }
    // Preserve the existing parser's supported FIR shorthand, court headers,
    // dashed labels and date validation. Only category-allowed scalar fields
    // enter this draft; case/person/status data stays out of correspondence.
    for (final candidate in PrintedOcrParser.parse(text).candidates) {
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
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false))
        continue;
      final value = _normalize(key, candidate.value);
      if (value != null && (key != 'next_date' ||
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
  static List<DakOcrResult> parseDraft(
    OcrDraft draft, {
    DakCategory? category,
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
          page: draft.sourcePageNumbers.firstOrNull ?? 1,
          sourceDocument: draft.sourceDocuments.firstOrNull,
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
    String? sourceDocument,
  }) {
    final categories = {for (final text in texts) ...categoriesIn(text)};
    final chosen =
        category ?? (categories.length == 1 ? categories.single : null);
    final parsed = texts
        .map(
          (text) => parse(
            text,
            page: page,
            category: chosen,
            sourceDocument: sourceDocument,
          ),
        )
        .toList();
    final values = <String, Map<String, String>>{};
    final warnings = <String>{for (final result in parsed) ...result.warnings};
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
