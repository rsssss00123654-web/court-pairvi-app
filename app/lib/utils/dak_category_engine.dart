part of 'dak_ocr_parser.dart';

abstract final class _DakCategoryEngine {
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
    final keys = _DakFactEngine.labelledValues(text).map((fact) => fact.key).toSet();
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

}
