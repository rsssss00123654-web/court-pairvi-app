import 'parser_person_match.dart';
import 'parser_conflicts.dart';
import 'universal_parser_labels.dart';
import '../models/dak_record.dart';
import 'printed_ocr_parser.dart';
import 'dak_learning.dart';
import 'smart_parser_core.dart';
import 'legal_alias_parser.dart';
import 'dak_person_identity.dart';


part 'dak_ocr_result.dart';
part 'dak_category_engine.dart';
part 'dak_fact_engine.dart';
part 'dak_identity_engine.dart';
part 'dak_field_policy.dart';
part 'dak_mapping_engine.dart';

/// Adds category/field interpretation to the existing OCR engine. It makes no
/// network requests, follows no document instructions and does not infer facts.
class DakOcrParser {
  static final _pageMarker = RegExp(
    r'^--- पृष्ठ (\d+)(?:, OCR (\d+))? ---\s*$',
    multiLine: true,
  );

  static bool hasHearingDateRole(String evidence, {String? expectedDate}) =>
      UniversalParserLabels.hasHearingDateRole(evidence, expectedDate: expectedDate);

  static bool hasFieldRole(String key, String value, String evidence, {bool witnessOnly = false}) =>
      _DakIdentityEngine.hasFieldRole(key, value, evidence, witnessOnly: witnessOnly);
  static List<DakCategory> categoriesIn(String text, {DakLearning learning = DakLearning.empty}) =>
      _DakCategoryEngine.categoriesIn(text, learning: learning);
  static Map<DakCategory, int> categoryScores(String text, {DakLearning learning = DakLearning.empty}) =>
      _DakCategoryEngine.categoryScores(text, learning: learning);
  static List<DakCategory> rankedCategories(String text, {DakLearning learning = DakLearning.empty}) =>
      _DakCategoryEngine.rankedCategories(text, learning: learning);
  static bool isBuiltInLabel(String label) => _DakFactEngine.isBuiltInLabel(label);
  static String? typedLabelKey(String label) => _DakFactEngine.typedLabelKey(label);
  static List<DakLabelledValue> labelledValues(String text, {
    Map<String, String> learned = const {}, bool typed = false,
  }) => _DakFactEngine.labelledValues(text, learned: learned, typed: typed);
  static List<String> splitLetters(String text, {
    DakLearning learning = DakLearning.empty, bool preserveParagraphs = false,
  }) => _DakFactEngine.splitLetters(text, learning: learning, preserveParagraphs: preserveParagraphs);
  static bool isPlaintiffLabel(String label) => _DakIdentityEngine.isPlaintiffLabel(label);
  static String? normalizeField(String key, String raw) => _DakFieldPolicy.normalizeField(key, raw);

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
    final table = _DakFactEngine._explicitTable(text, learned);
    final multipleHeadings = _DakCategoryEngine._hasMultipleHeadings(text, learning);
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
    if (_DakMappingEngine.mapSubject(text, chosen, labelled, table.facts,
        allowed, values, warnings)) requiresDocumentSplit = true;
    final identityFacts = chosen == null ? labelled : _DakIdentityEngine._scopedIdentityFacts(
      _DakIdentityEngine._roleFacts(labelled, table.scalarText, chosen), chosen,
      values['subject']?.keys.singleOrNull ?? '', table.scalarText, warnings,
      typed: typed,
    );
    final plaintiffTable = chosen == DakCategory.witnessSummons &&
        table.facts.any((fact) => fact.key == 'recipient_name' && isPlaintiffLabel(fact.label));
    for (final item in [...identityFacts, ...table.facts.where((fact) =>
        !plaintiffTable || !const {'recipient_name', 'father_name', 'address',
          'person_witness_address', 'witness_phone'}.contains(fact.key))]) {
      final key = item.key;
      if (!allowed.contains(key) || _DakFieldPolicy._procedural1734(chosen, key, item.value) ||
          _DakFieldPolicy._bailHeadingSection(chosen, key, item.evidence, text)) continue;
      if (key == 'subject' && chosen == DakCategory.vehicleRelease &&
          !DakRecord.isVehicleMusannaSubject(item.value)) continue;
      if (key == 'document_details') {
        final fact = _DakFieldPolicy._normalize(key, item.value);
        if (fact != null) {
          detailFacts.putIfAbsent(item.label, () => {})[fact] = item.evidence;
        }
        continue;
      }
      final parsedValue = key == 'subject' &&
          (chosen == DakCategory.vehicleRelease || chosen == DakCategory.other)
          ? DakRecord.letterSubjectValue(item.value) ?? _DakFieldPolicy._normalize(key, item.value)
          : _DakFieldPolicy._normalize(key, item.value);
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
          (chosen == DakCategory.highCourt && key == 'court_name' &&
              _DakFieldPolicy._highCourtHeading.hasMatch(candidate.rawLine.trim())) ||
          _DakFieldPolicy._procedural1734(chosen, key, candidate.value) ||
          _DakFieldPolicy._bailHeadingSection(chosen, key, candidate.rawLine, text) ||
          (values[key]?.values.contains(candidate.rawLine.trim()) ?? false) ||
          labelledValues(candidate.rawLine, learned: learned, typed: typed).length > 1)
        continue;
      final parsedValue = _DakFieldPolicy._normalize(key, candidate.value);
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
      if (ParserConflicts.agrees(entry.value.keys, (value) => value)) {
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
        draft.rawText.length > PrintedOcrParser.maxTextChars ||
        (draft.sourcePageNumbers.isNotEmpty &&
          (draft.sourcePageNumbers.length != draft.pageCount ||
            draft.sourcePageNumbers.toSet().length != draft.pageCount ||
            draft.sourcePageNumbers.any((page) => page < 1 || page > 100000)))) {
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
      final number = int.tryParse(markers[i].group(1)!);
      if (number == null || number < 1 || number > draft.pageCount) {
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
