import 'universal_parser_labels.dart';
import '../models/dak_record.dart';
import 'printed_ocr_parser.dart';
import 'dak_learning.dart';
import 'smart_parser_core.dart';
import 'legal_alias_parser.dart';
import 'dak_person_identity.dart';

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
  /// Evidence quality, not a probability of OCR correctness.
  String fieldReview(String key) => conflictedFields.contains(key) ? 'conflict' :
      fields.containsKey(key) && evidence[key]?.trim().isNotEmpty == true
          ? 'source_evidence' : 'missing';

  /// Heuristic evidence points (not percentages). An exact scalar/date/role
  /// anchor is stronger than a candidate reconstructed from a text block.
  /// A conflict always has zero usable evidence, even if other engines agree.
  int fieldEvidencePoints(String key) {
    if (fieldReview(key) != 'source_evidence') return 0;
    final quote = evidence[key]!, value = fields[key]!;
    if (key == 'next_date') return DakOcrParser.hasHearingDateRole(quote, expectedDate: value) ? 80 : 30;
    if (const {'applicant_name','recipient_name','father_name','opponent_name','accused_name','surety_name'}.contains(key)) {
      return DakOcrParser.hasFieldRole(key, value, quote) ? 80 : 40;
    }
    final direct = SmartParserCore.label(SmartParserCore.digits(quote))
        .contains(SmartParserCore.label(SmartParserCore.digits(value)));
    return direct ? 70 : 40;
  }

  Set<String> get expectedReviewKeys {
    final type = category;
    if (type == null) return const {};
    return switch (type) {
      DakCategory.application1734 => {'applicant_name','opponent_name'},
      DakCategory.highCourt => {'appeal_no','parties','next_date'},
      DakCategory.mediation => {'recipient_name','next_date'},
      DakCategory.suretyVerification => {'court_name','crime_no','sections','accused_name','surety_name','next_date'},
      DakCategory.witnessSummons => {'court_name','recipient_name','case_no','next_date'},
      DakCategory.surrenderApplication || DakCategory.anticipatoryBail => {'court_name','applicant_name','next_date'},
      DakCategory.surrenderNotice => {'court_name','accused_name','next_date'},
      DakCategory.vehicleRelease => {'subject','court_name','vehicle_no','applicant_name'},
      DakCategory.other => switch (DakRecord.letterSubjectType(fields['subject'] ?? '')) {
        DakRecord.nbwType || DakRecord.bwType || DakRecord.arrestType ||
        DakRecord.accusedSummonsType => {'subject','court_name','accused_name','next_date'},
        DakRecord.mobileApplicationType => {'subject','court_name','applicant_name','document_details'},
        DakRecord.decisionType => {'subject','court_name','case_no','document_details'},
        _ => {'subject','court_name','recipient_name','next_date'},
      },
    };
  }

  Set<String> get missingReviewKeys =>
      expectedReviewKeys.where((key) => fieldReview(key) != 'source_evidence').toSet();
  Set<String> get weakReviewKeys => expectedReviewKeys.where((key) =>
      fieldReview(key) == 'source_evidence' && fieldEvidencePoints(key) < 60).toSet();
  bool get needsFieldReview => needsCategoryReview || requiresDocumentSplit ||
      conflictedFields.isNotEmpty || missingReviewKeys.isNotEmpty || weakReviewKeys.isNotEmpty;
}

/// Adds category/field interpretation to the existing OCR engine. It makes no
/// network requests, follows no document instructions and does not infer facts.
class DakOcrParser {
  static final _pageMarker = RegExp(
    r'^--- पृष्ठ (\d+)(?:, OCR (\d+))? ---\s*$',
    multiLine: true,
  );

  static bool hasHearingDateRole(String evidence, {String? expectedDate}) {
    final text = SmartParserCore.digits(evidence).replaceAll('／', '/');
    final matches = RegExp(
      r'(?:next hearing|date of next hearing|next listing date|scheduled hearing date|अगली सुनवाई का दिनांक|अगली सुनवाई की दिनांक|पेशी के लिए निर्धारित तिथि|tarikh peshi|agli peshi|peshi date|नियत\s*(?:तिथि|दिनांक)|तारीख\s*पेशी|दिनांक\s*पेशी|अग्रिम\s*पेशी|पेशी(?:\s*(?:की\s*तारीख|तिथि|दिनांक))?|अगली\s*(?:सुनवाई|तारीख|तिथि)|अग्रिम\s*(?:तिथि|तारीख)|next[_\s]+(?:hearing\s+)?date|hearing\s+date|date\s+of\s+(?:hearing|appearance)|appearance\s+date|उपस्थित(?:ि)?\s*(?:होने\s*)?(?:की\s*)?(?:तिथि|तारीख))\s*[:：.\-–]?\s*(?:को\s*)?(\d{4}-\d{2}-\d{2}|\d{1,2}[-/.]\d{1,2}[-/.](?:\d{4}|\d{2})|\d{1,2}(?:st|nd|rd|th)?[ -]+[a-z\u0900-\u097f]+\.?[ -]+\d{4})(?!\d)',
      caseSensitive: false,
    ).allMatches(text);
    for (final match in matches) {
      final date = SmartParserCore.isoDate(match.group(1)!, shortYear: true);
      if (date == null || (expectedDate != null && date != expectedDate))
        continue;
      final lineStart = text.lastIndexOf('\n', match.start);
      final lineEnd = text.indexOf('\n', match.end);
      final line = text.substring(
        lineStart < 0 ? 0 : lineStart + 1,
        lineEnd < 0 ? text.length : lineEnd,
      );
      if (!RegExp(
        r'पिछल|(?:पूर्व|गत|बीती)\s*(?:(?:तारीख|दिनांक)\s*)?पेशी|निरस्त|रद्द|नहीं|\b(?:previous|last|cancelled|canceled|not)\b',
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
    if (key == 'witness_phone') {
      final number = DakPersonIdentity.witnessPhone(value);
      if (number == null) return false;
      // AI may not promote an unlabelled number, a device number, or a
      // generic contact quoted without the witness role.
      final direct = RegExp(
        r'(?:साक्षी|गवाह)\s*(?:का\s*)?(?:मोबाइल|फोन)(?:\s*(?:नंबर|नम्बर|संख्या))?\s*[:：]?\s*([+0-9०-९() -]{10,24})',
        caseSensitive: false,
      ).allMatches(evidence).toList();
      return direct.length == 1 &&
          DakPersonIdentity.witnessPhone(direct.single[1]!) == number;
    }
    const roles = <String, String>{
      'applicant_name': r'आवेदक|प्रार्थी|applicant|petitioner',
      'recipient_name': r'प्राप्तकर्ता|संबंधित\s*व्यक्ति|साक्षी(?:गण)?|गवाह|वादी|नोटिस\s*बनाम|recipient|witness|notice\s+to',
      'father_name': r'पिता|पुत्री?|father|s/o|d/o',
      'opponent_name': r'विपक्षी(?:गण)?|प्रतिपक्षी|प्रतिवादी|opponent|respondent|opposite\s+party',
      'accused_name': r'अभियुक्त(?:गण)?|accused',
      'surety_name': r'जमानतदार|प्रतिभू|surety|guarantor',
    };
    final role = roles[key];
    if (role == null) return true;
    if (_roleKeys.contains(key) && value.contains('\n')) {
      final rows = value.trim().split(RegExp(r'\r?\n'));
      final numbered = RegExp(r'^\s*[0-9०-९]+[.)]\s*\S');
      if (rows.length > 25 || rows.any((row) => !numbered.hasMatch(row))) return false;
      final compatibleHeadings = switch (key) {
        'recipient_name' => r'साक्षीगण|गवाह(?:ों)?|witness(?:es)?',
        'opponent_name' => r'विपक्षीगण|प्रतिवादीगण|opponents',
        'accused_name' => r'अभियुक्तगण|accused',
        'surety_name' => r'जमानतदार(?:ों)?|प्रतिभू|sureties',
        _ => r'आवेदक(?:गण|ों)?|applicants',
      };
      final lines = evidence.split(RegExp(r'\r?\n'));
      final heading = RegExp(r'^\s*(?:' + compatibleHeadings +
          r')(?:\s*के\s*नाम)?\s*[:：]?\s*$', caseSensitive: false);
      final at = lines.indexWhere(heading.hasMatch);
      if (at < 0 || at + rows.length >= lines.length) return false;
      for (var i = 0; i < rows.length; i++) {
        if (lines[at + i + 1].trim() != rows[i].trim()) return false;
      }
      return true;
    }
    String clean(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final text = clean(evidence);
    final person = RegExp.escape(clean(value));
    final marker = '(?:$role)(?:[’\x27]s)?(?:\\s*(?:का\\s*नाम(?:\\s*एवं\\s*पता)?|name))?';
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

  static bool _hasMultipleHeadings(String text, DakLearning learning) {
    var headings = 0;
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final value = line.trim();
      if (value.length > 100 || value.contains(':') || value.contains('：'))
        continue;
      final categories = categoriesIn(value, learning: learning);
      if (categories.length != 1) continue;
      // Full standalone headings (not a sentence citing another court or
      // an ADR address) can separate two letters on the same physical page.
      final standalone =
          learning.categoryForHeading(value) != null ||
          DakCategory.values.any((category) => value == category.label) ||
          DakRecord.letterSubjectType(value) != null ||
          RegExp(
            r'^(?:आत्मसमर्पण\s*सूचना|सूचना\s*आत्मसमर्पण|प्रार्थना\s*पत्र\s*आत्मसमर्पण|आत्मसमर्पण\s*आवेदन|साक्षी\s*सम्?मन|सम्?मन\s*साक्षी|मीडिएशन\s*सेन्टर|मध्यस्थता\s*(?:केन्द्र|केंद्र)\s*(?:नोटिस)?|वाहन\s*रिलीज\s*आदेश|जमानत(?:दार)?\s*सत्यापन|अग्रिम\s*जमानत|surrender\s+(?:notice|application)|witness\s+summons|vehicle\s+release\s+order)$',
            caseSensitive: false,
          ).hasMatch(value);
      if (standalone && ++headings > 1) return true;
    }
    return false;
  }

  static List<DakCategory> categoriesIn(String text, {DakLearning learning = DakLearning.empty}) {
    final heading = PrintedOcrParser.digits(text.replaceAll(RegExp(r'[\u200b-\u200d\ufeff]'), '').replaceAll('\u00a0', ' '))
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
      r'(?:सूचना\s*आत्म\s*समर्प[णन]|आत्म\s*समर्प[णन]\s*(?:की\s*)?सूचना|surrender\s+notice)',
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
    // An ADR mention in someone's address (or in the body citing another
    // court) is not a second letter. Recognize headings and explicit court/
    // subject labels, including a labelled field in comma-separated input.
    const adrName = r'(?:मध्यस्थता[ \t]*(?:केन्द्र|केंद्र)|(?:मीडिएशन|मेडिएशन|मिडिएशन)[ \t]*(?:सेन्टर|सेंटर|केन्द्र|केंद्र)|mediation[ \t]+(?:centre|center)|ADR|ए[0.]?[ \t]*डी[0.]?[ \t]*आर[0.]?)';
    if (matches(
      r'^[ \t]*(?:(?:जिला|जनपद|न्यायालय|district)[ \t]+)?' +
          adrName +
          r'(?:[ \t]+(?:(?:के[ \t]+)?नोटिस|notice|भवन))?(?:[ \t]*\([^\n)]*\))?[ \t]*[:：.]?[ \t]*(?:$|[,;।])',
    ) || matches(
      r'(?:^|[,;])[ \t]*(?:(?:माननीय[ \t]+)?न्यायालय(?:[ \t]+का[ \t]+नाम)?|कोर्ट|court(?:[ \t]+name)?|विषय|subject)[ \t]*[:：\-]?[ \t]*' +
          adrName +
          r'(?=[ \t,;।(:：\-]|$)',
    )) {
      result.add(DakCategory.mediation);
    }
    if (matches(
      r'(?:जमानत(?:दार)?\s*(?:का\s*)?सत्यापन|surety\s+verification)',
    )) {
      result.add(DakCategory.suretyVerification);
    }
    if (matches(
      r'(?:(?:साक्षी|साक्शी)\s*(?:समन|सम्मन)|(?:समन|सम्मन)\s*(?:साक्षी|गवाह)|witness\s+summons)',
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
    for (final line in heading.split('\n')) {
      final type = DakRecord.letterSubjectType(line);
      if (DakRecord.vehicleTypes.contains(type)) {
        result.add(DakCategory.vehicleRelease);
      } else if (DakRecord.knownOtherTypes.contains(type)) {
        result.add(DakCategory.other);
      }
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
    // Only standalone, short generic headings may be fuzzily recognized.
    // Never use this mechanism on names, legal numbers or document contents.
    if (result.isEmpty) {
      const headings = <String, DakCategory>{
        'साक्षी सम्मन': DakCategory.witnessSummons,
        'जमानतदार सत्यापन': DakCategory.suretyVerification,
        'आत्मसमर्पण सूचना': DakCategory.surrenderNotice,
        'प्रार्थना पत्र आत्मसमर्पण': DakCategory.surrenderApplication,
        'अग्रिम जमानत प्रार्थना पत्र': DakCategory.anticipatoryBail,
        'मध्यस्थता केन्द्र के नोटिस': DakCategory.mediation,
      };
      for (final line in heading.split('\n').take(5)) {
        final candidate = line.split(RegExp(r'[,;।]')).first.trim();
        if (candidate.length < 5 || candidate.length > 48 ||
            RegExp(r'[0-9०-९:：]').hasMatch(candidate)) continue;
        final hit = SmartParserCore.uniqueLabel(candidate,
            headings.map((key, value) => MapEntry(key, value.name)));
        if (hit != null) {
          result.add(DakCategory.values.firstWhere((value) => value.name == hit));
        }
      }
    }
    // Learned rules only match exact generic title lines. An explicit built-in
    // rule is never overwritten: conflicting evidence remains reviewable.
    for (final line in heading.split('\n').take(14)) {
      final candidate = line.trim().split(RegExp(r'[,;।]')).first.trim();
      final learned = learning.categoryForHeading(candidate);
      if (learned != null) result.add(learned);
    }
    return List.unmodifiable(result);
  }

  /// Weighted evidence for ordering category suggestions, not a probability.
  /// Never discard a conflicting category solely due to its lower score.
  static Map<DakCategory, int> categoryScores(String text, {
      DakLearning learning = DakLearning.empty}) {
    if (text.length > PrintedOcrParser.maxTextChars) return const {};
    final categories = categoriesIn(text, learning: learning);
    final scores = {for (final category in categories) category: 10};
    final lines = text.split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim()).where((line) => line.isNotEmpty).take(14).toList();
    for (var index = 0; index < lines.length; index++) {
      final heading = lines[index].split(RegExp(r'[,;।]')).first.trim();
      if (heading.length > 100) continue;
      for (final category in categoriesIn(heading, learning: learning)) {
        if (!scores.containsKey(category)) continue;
        final exact = SmartParserCore.label(heading) == SmartParserCore.label(category.label);
        final subtype = DakRecord.letterSubjectType(heading);
        final subjectMatch = category == DakCategory.vehicleRelease &&
            DakRecord.vehicleTypes.contains(subtype) ||
            category == DakCategory.other && DakRecord.knownOtherTypes.contains(subtype);
        final confirmed = learning.categoryForHeading(heading) == category;
        final weight = (exact || subjectMatch ? 80 : confirmed ? 65 : 35) +
            (index < 3 ? 15 : index < 6 ? 8 : 0);
        // Repeated words cannot inflate score indefinitely.
        final candidate = 10 + weight;
        if (candidate > scores[category]!) scores[category] = candidate;
      }
    }
    // Role evidence is secondary. Count only explicitly labelled fields that
    // distinguish a category rather than common court/number/date fields.
    final keys = labelledValues(text).map((fact) => fact.key).toSet();
    const distinctive = <DakCategory, Set<String>>{
      DakCategory.suretyVerification: {'surety_name'},
      DakCategory.witnessSummons: {'recipient_name'},
      DakCategory.highCourt: {'appeal_no'},
      DakCategory.mediation: {'recipient_name','father_name'},
      DakCategory.application1734: {'opponent_name','opponent_address'},
      DakCategory.anticipatoryBail: {'applicant_name'},
      DakCategory.surrenderApplication: {'applicant_name'},
      DakCategory.vehicleRelease: {'vehicle_no'},
    };
    for (final category in categories) {
      scores[category] = scores[category]! +
          (distinctive[category] ?? const <String>{}).intersection(keys).length * 5;
    }
    return Map.unmodifiable(scores);
  }

  static List<DakCategory> rankedCategories(String text, {
      DakLearning learning = DakLearning.empty}) {
    final scores = categoryScores(text, learning: learning);
    return scores.keys.toList()..sort((a, b) {
      final ranked = scores[b]!.compareTo(scores[a]!);
      return ranked != 0 ? ranked : a.index.compareTo(b.index);
    });
  }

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
    'आवेदक': 'applicant_name',
    'प्रार्थी': 'applicant_name',
    'प्रार्थी का पता': 'address',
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
      final knownHeading = (!isField || DakRecord.letterSubjectType(unnumbered) != null || learning.categoryForHeading(unnumbered) != null) && categoriesIn(unnumbered, learning: learning).isNotEmpty;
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

  /// A person block may contain literal relationship/address markers on
  /// adjacent lines. Never borrow details from another person.
  static List<DakLabelledValue> _roleFacts(
      List<DakLabelledValue> facts, String source, DakCategory? category) {
    final result = <DakLabelledValue>[];
    for (final fact in facts) {
      if (!const {'applicant_name','recipient_name','opponent_name','accused_name','surety_name'}.contains(fact.key)) {
        result.add(fact); continue;
      }
      if (fact.value.contains('\n')) {
        // Split only a complete, explicitly numbered opponent list where
        // every row has its own unambiguous address. Preserve row identifiers
        // so no address can migrate to another person. Otherwise retain the
        // entire verbatim block for editing and do not invent separate fields.
        if (fact.key == 'opponent_name' && category == DakCategory.application1734 &&
            !facts.any((item) => item.key == 'opponent_address')) {
          final names = <String>[], addresses = <String>[];
          final numbers = <String>{};
          for (final row in fact.value.split('\n')) {
            final match = RegExp(r'^([0-9०-९]+)[.)]\s*(.+)$').firstMatch(row.trim());
            if (match == null || !numbers.add(SmartParserCore.digits(match[1]!))) break;
            final value = match[2]!.replaceAll(RegExp(r',\s*(?=निवासी|पुत्र|पिता|थाना|जनपद)'), ' ');
            final identity = LegalAliasParser.parse(value);
            if (identity == null || identity.residence == null) break;
            final number = match[1]!;
            names.add('$number. $value');
            addresses.add('$number. ' + [
              identity.residence!,
              if (identity.policeStation != null) 'थाना ' + identity.policeStation!,
              if (identity.district != null) 'जनपद ' + identity.district!,
            ].join(', '));
          }
          if (names.length == fact.value.split('\n').length && names.length > 1) {
            result.add(DakLabelledValue(fact.key, fact.label, names.join('\n'), fact.evidence));
            result.add(DakLabelledValue('opponent_address', fact.label, addresses.join('\n'), fact.evidence));
            continue;
          }
        }
        result.add(fact); continue;
      }
      final offset = source.indexOf(fact.evidence);
      if (offset < 0 || source.indexOf(fact.evidence, offset + fact.evidence.length) >= 0) {
        result.add(fact); continue;
      }
      var block = fact.value;
      var evidence = fact.evidence;
      final suffix = source.substring(offset + fact.evidence.length);
      for (final line in (suffix.split('\n').first.trim().isEmpty
          ? suffix.split('\n').skip(1).take(3) : const <String>[])) {
        final next = line.trim();
        if (!RegExp(r'^(?:पुत्री?|पिता|पति|पत्नी|माता|निवासी|थाना|जनपद|district|[swd]/o|r/o|p/s)(?=\s|[:：])',
            caseSensitive: false).hasMatch(next)) break;
        if (next.contains('|') || next.contains('\t')) break;
        block += ' $next';
        evidence += '\n$line';
      }
      final identity = LegalAliasParser.parse(block);
      if (identity == null) { result.add(fact); continue; }
      final ownsAddress = fact.key == 'recipient_name' &&
          (category == DakCategory.witnessSummons || category == DakCategory.mediation) ||
          fact.key == 'applicant_name' && category == DakCategory.application1734 ||
          fact.key == 'opponent_name' && category == DakCategory.application1734;
      // Preserve the complete source identity in the existing person field.
      // Retain structured legacy address fields for compatibility.
      result.add(DakLabelledValue(fact.key, fact.label, block.trim(), evidence));
      if (!ownsAddress) continue;
      final address = [
        if (identity.residence != null) identity.residence!,
        if (identity.policeStation != null) 'थाना ' + identity.policeStation!,
        if (identity.district != null) 'जनपद ' + identity.district!,
      ].join(', ');
      if (address.isNotEmpty) {
        final key = fact.key == 'opponent_name' ? 'opponent_address' : 'address';
        if (!facts.any((item) => item.key == key)) {
          result.add(DakLabelledValue(key, fact.label, address, evidence));
        }
      }
      if (fact.key == 'recipient_name' &&
          const {'पुत्र','पुत्री','पिता'}.contains(identity.relationship) &&
          identity.relativeName != null &&
          !facts.any((item) => item.key == 'father_name')) {
        result.add(DakLabelledValue('father_name', fact.label, identity.relativeName!, evidence));
      }
    }
    return result;
  }

  static bool isPlaintiffLabel(String label) =>
      const {'वादी', 'वादी का नाम'}.contains(DakLearning.labelKey(label));

  static const _roleKeys = {
    'applicant_name', 'recipient_name', 'opponent_name', 'accused_name', 'surety_name',
  };

  /// Join adjacent explicitly scoped facts inside ONE reading of ONE letter.
  /// No shared father/address/phone is applied to multiple people.
  static List<DakLabelledValue> _scopedIdentityFacts(List<DakLabelledValue> facts,
      DakCategory category, String subject, String source, List<String> warnings,
      {bool typed = false}) {
    final result = <DakLabelledValue>[];
    final people = <String, List<DakLabelledValue>>{};
    final contacts = <DakLabelledValue>[];
    final declaredRoles = category.personIdentityLabels(subject);
    DakLabelledValue? current;
    final parts = <DakLabelledValue>[];
    String span(Iterable<String> evidence) {
      final quotes = evidence.toSet().where((value) => value.isNotEmpty).toList();
      if (quotes.isEmpty) return '';
      final start = source.indexOf(quotes.first);
      if (start < 0) return quotes.first;
      var end = start + quotes.first.length;
      for (final quote in quotes.skip(1)) {
        if (source.substring(start, end).contains(quote)) continue;
        final offset = source.indexOf(quote, end);
        if (offset < 0 || offset + quote.length - start > 4000) return quotes.first;
        end = offset + quote.length;
      }
      return source.substring(start, end);
    }
    void finish() {
      final person = current;
      if (person == null) return;
      current = null;
      String? one(String key) {
        final values = parts.where((p) => p.key == key).map((p) => p.value.trim()).toSet();
        if (values.length > 1) warnings.add('एक व्यक्ति के विवरण में अलग-अलग मान मिले; मूल से जाँचें।');
        return values.length == 1 ? values.single : null;
      }
      final identity = DakPersonIdentity.combine(person.value,
        relative: one('relative') ?? '', address: one('residence') ?? '');
      final quote = span([person.evidence, ...parts.map((p) => p.evidence)]);
      String role = person.key;
      var text = identity;
      final type = DakRecord.letterSubjectType(subject);
      if (role == 'surety_name' &&
          (category == DakCategory.vehicleRelease || category == DakCategory.other) &&
          [DakRecord.vehicleOrderType, DakRecord.vehicleUnspecifiedType].contains(type)) {
        role = 'applicant_name';
        text = 'जमानतदार: $text';
      }
      people.putIfAbsent(role, () => []).add(DakLabelledValue(role, person.label, text, quote));
      parts.clear();
    }
    final witnessPhones = const {'मोबाइल नंबर','मोबाइल संख्या','मोबाइल नम्बर'};
    var rejectedTypedPlaintiff = false;
    for (final fact in facts) {
      final key = fact.key;
      if (_roleKeys.contains(key)) {
        finish();
        if (typed && category == DakCategory.witnessSummons &&
            key == 'recipient_name' && isPlaintiffLabel(fact.label)) {
          // The plaintiff is not by itself proof of the witness role.
          rejectedTypedPlaintiff = true;
          continue;
        }
        rejectedTypedPlaintiff = false;
        current = fact;
        continue;
      }
      if (rejectedTypedPlaintiff &&
          const {'father_name', 'address', 'opponent_address', 'person_relative',
            'person_witness_address', 'witness_phone', 'document_details'}.contains(key)) {
        continue;
      }
      final owner = current?.key;
      if (category == DakCategory.witnessSummons &&
          (key == 'witness_phone' || key == 'document_details' && witnessPhones.contains(fact.label))) {
        if ((key == 'witness_phone' || owner == 'recipient_name') &&
            DakPersonIdentity.witnessPhone(fact.value) != null) contacts.add(fact);
        continue;
      }
      final explicitAddressRole = const {
        'person_accused_address': 'accused_name',
        'person_surety_address': 'surety_name',
        'person_witness_address': 'recipient_name',
      }[key];
      if (key == 'address' || key == 'opponent_address' ||
          key == 'father_name' || key == 'person_relative' || explicitAddressRole != null) {
        final explicitOpponent = key == 'opponent_address';
        final legacyOwner = category.personLegacyOwner(key, subject);
        final explicitlyApplicant = const {'आवेदक का पता','प्रार्थी का पता'}.contains(fact.label);
        final ambiguousBailComponent = category == DakCategory.suretyVerification &&
            explicitAddressRole == null && const {'address','father_name','person_relative'}.contains(key) &&
            facts.any((item) => item.key == 'accused_name') &&
            facts.any((item) => item.key == 'surety_name') &&
            !(current?.value.contains(fact.value) ?? false);
        final ownerMatches = owner != null && !ambiguousBailComponent &&
          (explicitAddressRole == null || owner == explicitAddressRole) &&
          (!explicitOpponent || owner == 'opponent_name') &&
          (!explicitlyApplicant || owner == 'applicant_name');
        if (ownerMatches) {
          final relative = key == 'father_name' || key == 'person_relative';
          parts.add(DakLabelledValue(relative ? 'relative' : 'residence', fact.label,
            key == 'person_relative' ? '${fact.label.split(' ').first} ${fact.value}' : fact.value,
            fact.evidence));
        }
        // Keep familiar legacy fields where the owner is defined. Scoped
        // details for a different role exist only in that role's text.
        if (key != 'person_relative' && (owner == null || owner == legacyOwner ||
            explicitlyApplicant && legacyOwner == 'applicant_name')) {
          result.add(fact);
        } else if (owner == 'opponent_name' && key == 'address' && !explicitlyApplicant &&
            category == DakCategory.application1734) {
          result.add(DakLabelledValue('opponent_address', fact.label, fact.value, fact.evidence));
        }
        continue;
      }
      finish();
      result.add(fact);
    }
    finish();
    for (final entry in people.entries) {
      final rows = <String, DakLabelledValue>{
        for (final row in entry.value) if (row.value.isNotEmpty) row.value: row,
      }.values.toList();
      if (rows.length <= 1) {
        result.addAll(rows);
        continue;
      }
      // Repetition alone can be conflicting OCR or typed values for one
      // name box (e.g. "आवेदक राम, आवेदक श्याम"). Numbered lists are already
      // kept as a single verbatim fact above. For repeated labels, enough
      // independent role-scoped detail must establish that this is a list.
      // Two independently detailed witnesses can establish a third bare-name
      // witness in the same list; arbitrary bare values alone cannot.
      final names = rows.map((row) => DakPersonIdentity.namesOnly(row.value)).toSet();
      final scopedRows = rows.where((row) =>
          DakPersonIdentity.hasRelative(row.value) || DakPersonIdentity.hasAddress(row.value)).length;
      final separatelyScoped = scopedRows == rows.length ||
          (category == DakCategory.witnessSummons && entry.key == 'recipient_name' &&
              scopedRows >= 2 && scopedRows == rows.length - 1);
      final separateVehicleRoles = entry.key == 'applicant_name' &&
          rows.length == 2 &&
          rows.where((row) => row.value.startsWith('जमानतदार: ')).length == 1;
      if (!declaredRoles.containsKey(entry.key) || rows.length > 25 ||
          rows.any((row) => row.value.contains('\n')) ||
          names.contains('') || names.length != rows.length ||
          (!separatelyScoped && !separateVehicleRoles)) {
        result.removeWhere((fact) => category.personLegacyOwner(fact.key, subject) == entry.key);
        result.addAll(rows); // preserve the normal scalar-conflict behavior
        continue;
      }
      final text = [for (var i = 0; i < rows.length; i++) '${i + 1}. ${rows[i].value}'].join('\n');
      if (text.length > DakPersonIdentity.maxLength) {
        result.addAll(rows);
        continue;
      }
      result.add(DakLabelledValue(entry.key, rows.first.label, text,
        span(rows.map((row) => row.evidence))));
      // A role-local legacy component must not be shared by distinct people.
      result.removeWhere((fact) => category.personLegacyOwner(fact.key, subject) == entry.key);
    }
    final witnesses = people['recipient_name'] ?? const <DakLabelledValue>[];
    final numbers = contacts.map((c) => DakPersonIdentity.witnessPhone(c.value)!).toSet();
    if (category == DakCategory.witnessSummons && witnesses.length == 1 &&
        !witnesses.single.value.contains('\n') && numbers.length == 1) {
      result.add(DakLabelledValue('witness_phone', contacts.first.label, numbers.single, contacts.first.evidence));
    } else if (contacts.isNotEmpty) {
      warnings.add('साक्षी का एक स्पष्ट मोबाइल नंबर नहीं मिला; स्वयं सत्यापित करें।');
    }
    return result;
  }

  static String? normalizeField(String key, String raw) => _normalize(key, raw);

  static String? _normalize(String key, String raw) {
    final value = raw.trim();
    final maxLength = DakRecord.personFieldKeys.contains(key) ||
        key == 'document_details' ? DakPersonIdentity.maxLength : 500;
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
    if (key == 'witness_phone') return DakPersonIdentity.witnessPhone(value);
    if (key == 'next_date') {
      final explicit = value.replaceFirst(
          RegExp(r'\s+(?:को\s+)?(?:नियत|निर्धारित|मुक़र्रर)\s+है[।.]?$|\s+को\s+है[।.]?$'),
          '').trim();
      final date = SmartParserCore.isoDate(explicit, shortYear: true);
      return date != null && DakRecord.validDate(date) ? date : null;
    }
    if (key == 'crime_no' || key == 'case_no') {
      return SmartParserCore.caseNumber(value);
    }
    final digits = PrintedOcrParser.digits(value);
    if (key == 'sections' &&
        (!RegExp(r'\d').hasMatch(digits) ||
          RegExp(r'(?:^|[\s,;])(?:आवेदक|प्रार्थी|अभियुक्त|निवासी|पता|साक्षी|विपक्षी|न्यायालय|तारीख\s*पेशी)(?:[\s:：,]|$)').hasMatch(value) ||
          RegExp(r'^\d{1,4}[-/.]\d{1,2}[-/.]\d{1,4}$').hasMatch(digits))) {
      return null;
    }
    if (key == 'court_name' &&
        RegExp(r'^[\d\s/.-]+$').hasMatch(digits)) return null;
    return value;
  }

  // The procedural provision naming a 173(4) petition is not the
  // substantive offence section.
  static bool _procedural1734(DakCategory? category, String key, String value) =>
      category == DakCategory.application1734 && key == 'sections' &&
      RegExp(r'^173\s*\(\s*4\s*\)(?:\s*(?:BNSS|बीएनएसएस|भारतीय नागरिक सुरक्षा संहिता))?(?:\s*(?:प्रार्थना\s*पत्र|आवेदन))?\s*[।.]?$',
        caseSensitive: false).hasMatch(PrintedOcrParser.digits(value.trim()));

  static bool _bailHeadingSection(DakCategory? category, String key, String evidence, String text) {
    if (category != DakCategory.anticipatoryBail || key != 'sections') return false;
    return text.split('\n').take(5).any((line) =>
      line.contains(evidence.trim()) &&
      RegExp(r'अग्रिम\s*जमानत|anticipatory\s+bail', caseSensitive: false).hasMatch(line) &&
      RegExp(r'(?:धारा|section)\s*(?:482|438)(?:\s|$|[.,])', caseSensitive: false)
          .hasMatch(PrintedOcrParser.digits(line)));
  }

  static DakOcrResult parse(
    String text, {
    DakCategory? category,
    int page = 1,
    String? sourceDocument,
    bool fallbackToOther = false,
    DakLearning learning = DakLearning.empty,
    bool typed = false,
    bool allowPasteRules = false,
  }) {
    if (text.length > PrintedOcrParser.maxTextChars ||
        page < 0 ||
        page > 100000) {
      throw const FormatException('डाक OCR पाठ या पृष्ठ सीमा अमान्य है।');
    }
    final categories = rankedCategories(text, learning: learning);
    final chosen =
        category ??
        (categories.length == 1
            ? categories.single
            : fallbackToOther && categories.isEmpty
            ? DakCategory.other
            : null);
    final learningSubject = chosen == null ? '' : DakLearning.sourceSubject(chosen, text);
    final learned = chosen == null ? const <String,String>{} : allowPasteRules
        ? learning.forTypedCategory(chosen, subject: learningSubject)
        : learning.forCategory(chosen, subject: learningSubject);
    final table = _explicitTable(text, learned);
    final multipleHeadings = _hasMultipleHeadings(text, learning);
    var requiresDocumentSplit = multipleHeadings || table.ambiguous;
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
        : chosen?.ocrFieldKeys.toSet() ?? <String>{};
    final detailFacts = <String, Map<String, String>>{};
    // Read explicit labels both in a column and in prose such as
    // "अपराध संख्या 25/2025, धारा 323,504 IPC, आवेदक राम". A comma is
    // only a separator when followed by another registered label, so comma-
    // separated sections, names and addresses stay intact. Evidence remains
    // a verbatim slice of the source rather than a rewritten synthetic line.
    final sourceLabels = labelledValues(table.scalarText, learned: learned, typed: typed);
    final explicitKeys = {
      for (final fact in sourceLabels)
        if (isBuiltInLabel(fact.label)) fact.key,
    };
    // A learned label can fill a missing value, not compete with an exact
    // built-in field in the same typed document.
    final labelled = typed && learned.isNotEmpty
        ? sourceLabels.where((fact) => !learned.containsKey(fact.label) ||
            isBuiltInLabel(fact.label) || !explicitKeys.contains(fact.key)).toList()
        : sourceLabels;
    // The heading is direct evidence for the existing subject field. When
    // multiple distinct headings occur, leave all fields for manual review.
    if (allowed.contains('subject')) {
      final headings = <String, String>{};
      for (final line in text.split(RegExp(r'[\r\n]+')).take(14)) {
        final type = DakRecord.letterSubjectType(line);
        if (type == null) continue;
        if (chosen == DakCategory.vehicleRelease && DakRecord.vehicleTypes.contains(type) ||
            chosen == DakCategory.other && (DakRecord.knownOtherTypes.contains(type) || DakRecord.vehicleTypes.contains(type))) {
          headings[DakRecord.letterSubjectValue(line)!] = line.trim();
        }
      }
      for (final item in [...labelled, ...table.facts]) {
        if (item.key != 'subject') continue;
        final type = DakRecord.letterSubjectType(item.value);
        if (type != null &&
            (chosen == DakCategory.vehicleRelease && DakRecord.vehicleTypes.contains(type) ||
             chosen == DakCategory.other && (DakRecord.knownOtherTypes.contains(type) || DakRecord.vehicleTypes.contains(type)))) {
          headings[DakRecord.letterSubjectValue(item.value)!] = item.evidence;
        }
      }
      if (headings.isNotEmpty &&
          headings.keys.every((key) => DakRecord.letterSubjectType(key) == DakRecord.bwType)) {
        final amounts = DakRecord.bwLabelledAmounts(text);
        final bareEvidence = headings[DakRecord.bwType];
        if (amounts.isNotEmpty || headings.keys.any((key) => key != DakRecord.bwType)) {
          headings.remove(DakRecord.bwType);
          for (final entry in amounts.entries) {
            headings[entry.key] = [if (bareEvidence != null) bareEvidence, entry.value].join('\n');
          }
        }
      }
      if (headings.length == 1) {
        values['subject'] = headings;
        allowed.addAll(chosen!.fieldsForSubject(headings.keys.single));
      } else if (headings.length > 1) {
        warnings.add('पत्र के अलग-अलग प्रकार मिले; मूल पत्र अलग करके जाँचें।');
        requiresDocumentSplit = true;
        allowed.clear();
      }
    }
    final identityFacts = chosen == null ? labelled : _scopedIdentityFacts(
      _roleFacts(labelled, table.scalarText, chosen), chosen,
      values['subject']?.keys.singleOrNull ?? '', table.scalarText, warnings,
      typed: typed,
    );
    for (final item in [...identityFacts, ...table.facts]) {
      final key = item.key;
      if (!allowed.contains(key) || _procedural1734(chosen, key, item.value) ||
          _bailHeadingSection(chosen, key, item.evidence, text)) continue;
      if (key == 'subject' && chosen == DakCategory.vehicleRelease &&
          !DakRecord.isVehicleMusannaSubject(item.value)) continue;
      if (key == 'document_details') {
        final fact = _normalize(key, item.value);
        if (fact != null) {
          detailFacts.putIfAbsent(item.label, () => {})[fact] = item.evidence;
        }
        continue;
      }
      final parsedValue = key == 'subject' &&
          (chosen == DakCategory.vehicleRelease || chosen == DakCategory.other)
          ? DakRecord.letterSubjectValue(item.value) ?? _normalize(key, item.value)
          : _normalize(key, item.value);
      // A bare BW label is not contrary evidence to an explicitly sourced amount.
      if (key == 'subject' && parsedValue == DakRecord.bwType &&
          (values['subject']?.keys.singleOrNull?.startsWith('BW-') ?? false)) continue;
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value == null ||
          (key == 'next_date' &&
              !hasHearingDateRole(table.facts.contains(item) ? '${item.label}: ${item.value}' : item.evidence, expectedDate: value) &&
              !(learned[item.label] == 'next_date' && UniversalParserLabels.safeHearingLabel(item.label))))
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
          _bailHeadingSection(chosen, key, candidate.rawLine, text) ||
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false) ||
          labelledValues(candidate.rawLine, learned: learned, typed: typed).length > 1)
        continue;
      final parsedValue = _normalize(key, candidate.value);
      final value = parsedValue != null && key == 'court_name' && chosen != null
        ? learning.courtValue(chosen, parsedValue) : parsedValue;
      if (value != null &&
          (key != 'next_date' ||
              hasHearingDateRole(candidate.rawLine, expectedDate: value)))
        values.putIfAbsent(key, () => {})[value] = candidate.rawLine.trim();
    }
    if (detailFacts.isNotEmpty && allowed.contains('document_details')) {
      final facts = <String>[], quotes = <String>[];
      for (final entry in detailFacts.entries) {
        if (entry.value.length != 1) {
          warnings.add('${entry.key} के अलग-अलग मान मिले; मूल से जाँचें।');
          continue;
        }
        facts.add('${entry.key}: ${entry.value.keys.single}');
        quotes.add(entry.value.values.single);
      }
      final value = facts.join('\n');
      if (value.isNotEmpty && value.length <= 2000) {
        values['document_details'] = {value: quotes.join('\n')};
      } else if (value.length > 2000) {
        warnings.add('पत्र का विवरण लंबा है। मूल पाठ सुरक्षित है; स्वयं चुनें।');
      }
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
    if (chosen == DakCategory.other && conflictedFields.contains('subject')) {
      for (final key in fields.keys.toList()) {
        if (!chosen!.fieldKeys.contains(key)) {
          fields.remove(key);
          evidence.remove(key);
        }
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
  /// A continuation hint is advisory only, never automatic merge.
  static bool continuationHint(DakOcrResult first, DakOcrResult second) =>
      first.page + 1 == second.page &&
      first.sourceDocument != null &&
      first.sourceDocument == second.sourceDocument &&
      first.category != null && first.category != DakCategory.other &&
      !first.requiresDocumentSplit && !second.requiresDocumentSplit &&
      second.categories.isEmpty &&
      RegExp(r'^\s*(?:क्रमशः|जारी|continued)(?:\s|[:：.]|$)',
          caseSensitive: false).hasMatch(second.rawText) &&
      !second.fields.entries.any((entry) =>
        first.fields.containsKey(entry.key) && first.fields[entry.key] != entry.value);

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
              fallbackToOther && categoriesIn(draft.rawText, learning: learning).isEmpty,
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
    final rank = <DakCategory,int>{};
    for (final text in texts) {
      for (final entry in categoryScores(text, learning: learning).entries) {
        if (entry.value > (rank[entry.key] ?? 0)) rank[entry.key] = entry.value;
      }
    }
    final categories = rank.keys.toList()..sort((a,b) {
      final order = rank[b]!.compareTo(rank[a]!);
      return order != 0 ? order : a.index.compareTo(b.index);
    });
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
      final subject = values['subject']?.keys.singleOrNull ?? '';
      final roles = chosen.personIdentityLabels(subject);
      for (final entry in values.entries) {
        String? selected;
        if (!conflictedFields.contains(entry.key)) {
          selected = entry.value.keys.singleOrNull;
          if (selected == null && roles.containsKey(entry.key)) {
            // A complete reading may win over its own bare name on this
            // same page. Keep that verbatim reading and never build a
            // composite from incompatible or independently partial values.
            selected = entry.value.keys.where((complete) =>
              entry.value.keys.every((other) => other == complete ||
                DakPersonIdentity.isBareNameOf(other, complete)),
            ).singleOrNull;
          }
        }
        if (selected != null) {
          fields[entry.key] = selected;
          evidence[entry.key] = entry.value[selected]!;
        } else {
          conflictedFields.add(entry.key);
          warnings.add(
            '${DakRecord.fieldLabels[entry.key]} के OCR पाठ अलग हैं; फ़ील्ड खाली रखी गई।',
          );
        }
      }
      // Compare identity before accepting dependent legacy fields, even
      // when the address or phone happened to be identical in two readings.
      for (final field in fields.keys.toList()) {
        final owner = field == 'witness_phone' ? 'recipient_name' :
            chosen.personLegacyOwner(field, subject);
        final stableOwner = fields[owner];
        final orphan = owner != null &&
            (conflictedFields.contains(owner) ||
              (stableOwner == null && (parsed.length > 1 || field == 'witness_phone')) ||
              (stableOwner != null &&
                ((field == 'witness_phone' && stableOwner.contains('\n')) ||
                  !parsed.any((reading) {
                    final observed = reading.fields[owner];
                    return reading.fields[field] == fields[field] &&
                      (observed == stableOwner ||
                        (observed != null &&
                          DakPersonIdentity.isBareNameOf(observed, stableOwner)));
                  }))));
        final unscopedConflict = owner == null &&
            const {'father_name', 'address', 'opponent_address'}.contains(field) &&
            roles.keys.any(conflictedFields.contains);
        if (!orphan && !unscopedConflict) continue;
        fields.remove(field);
        evidence.remove(field);
        conflictedFields.add(field);
        warnings.add('${DakRecord.fieldLabels[field]} की पहचान स्पष्ट नहीं है; मूल से जाँचें।');
      }
    }
    if (chosen == DakCategory.other || chosen == DakCategory.vehicleRelease) {
      final types = {
        for (final result in parsed)
          if (DakRecord.letterSubjectType(result.fields['subject'] ?? '') != null)
            DakRecord.letterSubjectType(result.fields['subject'] ?? '')!,
      };
      if (types.length > 1 || conflictedFields.contains('subject')) {
        for (final key in fields.keys.toList()) {
          fields.remove(key);
          evidence.remove(key);
          conflictedFields.add(key);
        }
        warnings.add('OCR पाठ में पत्र प्रकार अलग हैं; एक मूल पत्र चुनकर स्वयं जाँचें।');
      } else if (chosen == DakCategory.other) {
        final active = chosen!.fieldsForSubject(fields['subject'] ?? '');
        fields.removeWhere((key, _) => !active.contains(key));
        evidence.removeWhere((key, _) => !active.contains(key));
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
