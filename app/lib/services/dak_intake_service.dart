import '../models/dak_record.dart';
import '../utils/dak_ocr_parser.dart';
import '../utils/dak_paste_text.dart';
import '../utils/dak_person_identity.dart';
import '../utils/dak_learning.dart';
import '../utils/printed_ocr_parser.dart';
import 'pairvi_ai.dart';

/// Page identity refers to the original file, never merely its display name.
/// Two uploads may have the same name; their indices remain distinct.
class DakIntakeSourcePage {
  const DakIntakeSourcePage({
    required this.attachmentIndex,
    required this.documentName,
    required this.page,
    required this.uploadedPage,
  });

  final int attachmentIndex;
  final String documentName;
  final int page;
  final int uploadedPage;

  Map<String, Object> toJson() => {
    'attachmentIndex': attachmentIndex,
    'documentName': documentName,
    'page': page,
    'uploadedPage': uploadedPage,
  };

  factory DakIntakeSourcePage.fromJson(Map<String, dynamic> json) {
    final index = json['attachmentIndex'];
    final name = json['documentName'];
    final page = json['page'];
    final uploaded = json['uploadedPage'];
    if (index is! int ||
        index < 0 ||
        index > 10000 ||
        name is! String ||
        name.length > 1000 ||
        page is! int ||
        page < 1 ||
        page > 100000 ||
        uploaded is! int ||
        uploaded < 1 ||
        uploaded > 100000) {
      throw const FormatException('डाक का मूल पृष्ठ विवरण अमान्य है।');
    }
    return DakIntakeSourcePage(
      attachmentIndex: index,
      documentName: name,
      page: page,
      uploadedPage: uploaded,
    );
  }
}

/// A proposal is separate from a saved Dak. Source text, facts that do not fit
/// its category, and original page identities survive review and restart.
class DakIntakeCandidate {
  DakIntakeCandidate({
    required this.category,
    required Map<String, String> fields,
    required this.originalText,
    List<DakIntakeSourcePage> sourcePages = const [],
    Map<String, String> evidence = const {},
    Map<String, String> unmappedFields = const {},
    List<String> warnings = const [],
    Iterable<String> conflictedFields = const [],
    this.requiresDocumentSplit = false,
    this.requiresSource = false,
    this.isTypedPaste = false,
  }) : fields = Map.unmodifiable(fields),
       sourcePages = List.unmodifiable(sourcePages),
       evidence = Map.unmodifiable(evidence),
       unmappedFields = Map.unmodifiable(unmappedFields),
       warnings = List.unmodifiable(warnings),
       conflictedFields = Set.unmodifiable(conflictedFields);

  final DakCategory category;
  final Map<String, String> fields;
  final String originalText;
  final List<DakIntakeSourcePage> sourcePages;
  final Map<String, String> evidence;
  final Map<String, String> unmappedFields;
  final List<String> warnings;
  final Set<String> conflictedFields;
  final bool requiresDocumentSplit;

  /// A document-origin proposal cannot be saved after losing its source file.
  /// Typed-only proposals remain independent even in a mixed intake batch.
  final bool requiresSource;
  // Provenance only; older draft metadata and AI/OCR default to false.
  final bool isTypedPaste;

  DakIntakeCandidate copyWith({
    DakCategory? category,
    Map<String, String>? fields,
    String? originalText,
    List<DakIntakeSourcePage>? sourcePages,
    Map<String, String>? evidence,
    Map<String, String>? unmappedFields,
    List<String>? warnings,
    Iterable<String>? conflictedFields,
    bool? requiresDocumentSplit,
    bool? requiresSource,
  }) => DakIntakeCandidate(
    category: category ?? this.category,
    fields: fields ?? this.fields,
    originalText: originalText ?? this.originalText,
    sourcePages: sourcePages ?? this.sourcePages,
    evidence: evidence ?? this.evidence,
    unmappedFields: unmappedFields ?? this.unmappedFields,
    warnings: warnings ?? this.warnings,
    conflictedFields: conflictedFields ?? this.conflictedFields,
    requiresDocumentSplit: requiresDocumentSplit ?? this.requiresDocumentSplit,
    requiresSource: requiresSource ?? this.requiresSource,
    isTypedPaste: isTypedPaste,
  );

  Map<String, Object> toJson() => {
    'category': category.name,
    'fields': fields,
    'originalText': originalText,
    'sourcePages': sourcePages.map((source) => source.toJson()).toList(),
    'evidence': evidence,
    'unmappedFields': unmappedFields,
    'warnings': warnings,
    'conflictedFields': conflictedFields.toList(),
    'requiresDocumentSplit': requiresDocumentSplit,
    'requiresSource': requiresSource,
    if (isTypedPaste) 'isTypedPaste': true,
  };

  factory DakIntakeCandidate.fromJson(Map<String, dynamic> json) {
    Map<String, String> stringMap(String key) {
      final raw = json[key] ?? <String, String>{};
      if (raw is! Map ||
          raw.length > 80 ||
          raw.entries.any(
            (entry) =>
                entry.key is! String ||
                (entry.key as String).length > 80 ||
                entry.value is! String ||
                (entry.value as String).length > PrintedOcrParser.maxTextChars,
          )) {
        throw const FormatException('डाक ड्राफ्ट के कॉलम अमान्य हैं।');
      }
      return Map<String, String>.from(raw);
    }

    final category =
        DakCategory.values
            .where((category) => category.name == json['category'])
            .firstOrNull ??
        DakCategory.other;
    final text = json['originalText'];
    final pages = json['sourcePages'] ?? [];
    final warnings = json['warnings'] ?? [];
    final requiresSource = json['requiresSource'] ?? false;
    final isTypedPaste = json['isTypedPaste'] ?? false;
    final conflictedFields = json['conflictedFields'] ?? [];
    final requiresDocumentSplit = json['requiresDocumentSplit'] ?? false;
    if (text is! String ||
        text.length > PrintedOcrParser.maxTextChars ||
        pages is! List ||
        pages.length > 1000 ||
        pages.any((page) => page is! Map) ||
        warnings is! List ||
        requiresSource is! bool || requiresDocumentSplit is! bool ||
        isTypedPaste is! bool || (isTypedPaste && (requiresSource || pages.isNotEmpty)) ||
        conflictedFields is! List || conflictedFields.length > 80 ||
        conflictedFields.any((key) => key is! String || !DakRecord.fieldLabels.containsKey(key)) ||
        warnings.length > 100 ||
        warnings.any(
          (warning) => warning is! String || warning.length > 5000,
        )) {
      throw const FormatException('डाक ड्राफ्ट का विवरण अमान्य है।');
    }
    return DakIntakeCandidate(
      category: category,
      fields: stringMap('fields'),
      originalText: text,
      sourcePages: [
        for (final page in pages)
          DakIntakeSourcePage.fromJson(Map<String, dynamic>.from(page as Map)),
      ],
      evidence: stringMap('evidence'),
      unmappedFields: stringMap('unmappedFields'),
      warnings: List<String>.from(warnings),
      conflictedFields: List<String>.from(conflictedFields),
      requiresDocumentSplit: requiresDocumentSplit,
      requiresSource: requiresSource,
      isTypedPaste: isTypedPaste,
    );
  }
}

/// Shared intake for typed text and the existing configured AI pipeline.
/// This service does not make cloud calls, write records, infer missing facts,
/// or discard a document merely because no category is recognized.
class DakIntakeService {
  static const maxCandidates = 100;

  /// One local PDF page becomes one reviewable proposal. Scanned/empty pages
  /// retain the source identity without inventing fields; users may merge pages.
  static DakIntakeCandidate fromLocalPhoto(String name) => DakIntakeCandidate(
    category: DakCategory.other,
    fields: const {},
    originalText: '',
    warnings: const ['मूल फोटो सुरक्षित है। स्पष्ट स्थानीय OCR नहीं मिला। फॉर्म खोलकर ऑफलाइन OCR फिर चलाएँ, स्वयं भरें या अनुमति से Cloud OCR/AI चुनें।'],
    sourcePages: [DakIntakeSourcePage(attachmentIndex: 0, documentName: name,
      page: 1, uploadedPage: 1)],
    requiresSource: true,
  );

  static List<DakIntakeCandidate> fromLocalPdf(
    OcrDraft draft, {
    required String name,
    required List<int> originalPages,
    DakLearning learning = DakLearning.empty,
    bool photo = false,
  }) {
    final localPages = draft.sourcePageNumbers.isEmpty
      ? List<int>.generate(draft.pageCount, (i) => i + 1)
      : draft.sourcePageNumbers;
    if (localPages.any((p) => p < 1 || p > originalPages.length)) {
      throw const FormatException('PDF के मूल पृष्ठ मेल नहीं खाते।');
    }
    final parsed = DakOcrParser.parseDraft(draft,
      fallbackToOther: true, learning: learning);
    final byPage = {for (final page in parsed) page.page: page};
    return [
      for (final local in localPages)
        _localPdfPage(byPage[local], name, originalPages[local - 1], local, photo: photo,
          engineNotes: draft.engineNotes,
          continuation: local > 1 && originalPages[local - 1] == originalPages[local - 2] + 1 &&
            byPage[local - 1] != null && byPage[local] != null &&
            DakOcrParser.continuationHint(byPage[local - 1]!, byPage[local]!)),
    ];
  }

  static DakIntakeCandidate fromLocalPhotoScan(OcrDraft draft, String name, {
    DakLearning learning = DakLearning.empty,
  }) => fromLocalPdf(draft, name: name, originalPages: const [1],
      learning: learning, photo: true).single;

  static DakIntakeCandidate _localPdfPage(DakOcrResult? page,
      String name, int original, int local, {required bool photo, List<String> engineNotes = const [], bool continuation = false}) {
    final text = page?.rawText ?? '';
    final recovered = <String, String>{};
    if (page != null && !page.requiresDocumentSplit && page.categories.isEmpty) {
      final candidates = <String, Set<String>>{};
      for (final reading in page.readings.isEmpty ? [text] : page.readings) {
        for (final item in DakOcrParser.labelledValues(reading)) {
          if (!const {'crime_no','case_no','appeal_no','court_name','sections','next_date',
              'applicant_name','recipient_name','accused_name','surety_name','opponent_name','father_name'}.contains(item.key) ||
              page.fields.containsKey(item.key) || page.conflictedFields.contains(item.key)) continue;
          final value = DakOcrParser.normalizeField(item.key, item.value);
          if (value != null && (item.key != 'next_date' ||
              DakOcrParser.hasHearingDateRole(item.evidence, expectedDate: value)) &&
              DakOcrParser.hasFieldRole(item.key, value, item.evidence)) {
            candidates.putIfAbsent(item.key, () => {}).add(value);
          }
        }
      }
      for (final entry in candidates.entries) {
        if (entry.value.length == 1) recovered[entry.key] = entry.value.single;
      }
    }
    return DakIntakeCandidate(
      category: page?.category ?? DakCategory.other,
      fields: page?.fields ?? const {},
      originalText: text,
      evidence: page?.evidence ?? const {},
      unmappedFields: recovered,
      conflictedFields: page?.conflictedFields ?? const [],
      requiresDocumentSplit: (page?.requiresDocumentSplit ?? false) || (page?.categories.length ?? 0) > 1,
      warnings: [
        if (continuation) 'यह पिछले पृष्ठ की संभावित निरंतरता है। मूल जाँचकर ही दोनों जोड़ें।',
        if (recovered.isNotEmpty) 'कुछ स्पष्ट अलग तथ्य समीक्षा हेतु रखे गए हैं। श्रेणी और मूल पृष्ठ जाँचें।',
        ...?page?.warnings,
        ...engineNotes.take(40),
        if (text.trim().isEmpty)
          'स्पष्ट स्थानीय पाठ नहीं मिला। मूल देखकर स्वयं भरें या OCR/AI फिर चुनें।',
        if (!photo) 'मूल पृष्ठ $original अलग ड्राफ्ट है। एक ही पत्र के पृष्ठ समीक्षा के बाद जोड़ें।',
      ],
      sourcePages: [DakIntakeSourcePage(attachmentIndex: 0,
        documentName: name, page: original, uploadedPage: local)],
      requiresSource: true,
    );
  }

  static List<DakIntakeCandidate> fromText(String text, {DakLearning learning = DakLearning.empty}) {
    if (text.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException('डाक का पाठ बहुत लंबा है। कम डाक साथ में डालें।');
    }
    final letters = DakPasteText.letters(text, learning);
    if (letters.length > maxCandidates) {
      throw const FormatException('एक बार में अधिकतम 100 डाक का पाठ डालें।');
    }
    return List.unmodifiable([
      for (final letter in letters) _fromTextLetter(letter.text, learning, paste: letter),
    ]);
  }

  static DakIntakeCandidate _fromTextLetter(String text, DakLearning learning, {DakPasteLetter? paste}) {
    final original = paste?.originalText ?? text;
    final parsed = DakOcrParser.parse(text, page: 0, fallbackToOther: true, learning: learning, typed: true, allowPasteRules: paste != null);
    final category = parsed.category ?? DakCategory.other;
    if (parsed.requiresDocumentSplit) {
      return DakIntakeCandidate(
        category: category,
        fields: const {},
        originalText: original,
        isTypedPaste: paste != null,
        warnings: [...?paste?.warnings, ...parsed.warnings],
        conflictedFields: parsed.conflictedFields,
        requiresDocumentSplit: true,
      );
    }
    final fields = Map<String, String>.of(parsed.fields);
    final evidence = Map<String, String>.of(parsed.evidence);
    final unmapped = <String, String>{};
    final unmappedConflicts = <String>{};
    // Keep category-inapplicable facts as source context, without inserting
    // them into a different legal role or a forbidden database column.
    for (final item in DakOcrParser.labelledValues(text, typed: true)) {
      if (category == DakCategory.application1734 &&
          DakRecord.retired1734Fields.contains(item.key)) continue;
      if (paste != null && (!DakRecord.fieldLabels.containsKey(item.key) ||
          item.key == 'witness_phone' ||
          category == DakCategory.witnessSummons &&
            (const {'father_name', 'address'}.contains(item.key) ||
             item.key == 'recipient_name' && DakOcrParser.isPlaintiffLabel(item.label)))) continue;
      if (fields.containsKey(item.key) ||
          parsed.conflictedFields.contains(item.key) ||
          unmappedConflicts.contains(item.key))
        continue;
      final previous = unmapped[item.key];
      if (previous == null || previous == item.value) {
        unmapped[item.key] = item.value;
      } else {
        unmapped.remove(item.key);
        unmappedConflicts.add(item.key);
      }
    }
    if (category == DakCategory.other && !fields.containsKey('subject') &&
        !parsed.conflictedFields.contains('subject')) {
      final heading = _heading(text);
      if (heading.isNotEmpty && DakOcrParser.labelledValues(heading, typed: true).isEmpty) {
        fields['subject'] = heading;
        evidence['subject'] = heading;
      }
    }
    if (paste != null) {
      for (final key in evidence.keys.toList()) {
        final source = paste.originalQuote(evidence[key]!);
        if (source == null) {
          fields.remove(key);
          evidence.remove(key);
        } else {
          evidence[key] = source;
        }
      }
    }
    return DakIntakeCandidate(
      category: category,
      fields: fields,
      originalText: original,
      isTypedPaste: paste != null,
      evidence: evidence,
      unmappedFields: unmapped,
      warnings: [...?paste?.warnings, ...parsed.warnings],
      conflictedFields: parsed.conflictedFields,
      requiresDocumentSplit: parsed.requiresDocumentSplit || parsed.categories.length > 1,
    );
  }

  static String _heading(String text) {
    final heading = text.trim().split(RegExp(r'[\r\n,;।]')).first.trim();
    return heading.length <= 500 ? heading : heading.substring(0, 500);
  }

  static List<DakIntakeCandidate> fromPlan(
    PairviAiPlan plan, {
    String originalText = '',
    List<PairviAiAttachment> attachments = const [],
    DakLearning learning = DakLearning.empty,
  }) {
    if (plan.action != PairviAiAction.caseDraft ||
        plan.cases.length > maxCandidates ||
        originalText.length > PrintedOcrParser.maxTextChars ||
        attachments.length > PairviAiClient.maxAttachments ||
        attachments.fold<int>(0, (total, item) => total + item.pages) >
            PairviAiClient.maxDocumentPages) {
      throw const FormatException('डाक के लिए मान्य प्रस्ताव चुनें।');
    }
    final sourcePages = <int, DakIntakeSourcePage>{};
    var global = 0;
    for (var index = 0; index < attachments.length; index++) {
      final source = attachments[index];
      if (source.pages < 1 ||
          source.pages > PairviAiClient.maxDocumentPages ||
          source.name.length > 1000 ||
          (source.sourcePages.isNotEmpty &&
              (source.sourcePages.length != source.pages ||
                  source.sourcePages.toSet().length != source.pages ||
                  source.sourcePages.any(
                    (page) => page < 1 || page > 100000,
                  )))) {
        throw const FormatException('दस्तावेज़ के मूल पृष्ठ उपलब्ध नहीं हैं।');
      }
      for (var local = 1; local <= source.pages; local++) {
        final page = source.originalPage(local);
        sourcePages[++global] = DakIntakeSourcePage(
          attachmentIndex: index,
          documentName: source.name,
          page: page,
          uploadedPage: global,
        );
      }
    }
    final candidates = <DakIntakeCandidate>[];
    final typedLetters = DakOcrParser.splitLetters(originalText, learning: learning);
    for (final record in plan.cases) {
      final categoryValue = record.value('dak_category');
      final category =
          DakCategory.values
              .where(
                (category) =>
                    category.name == categoryValue ||
                    category.label == categoryValue,
              )
              .firstOrNull ??
          DakCategory.other;
      final warnings = <String>[...plan.recognitionWarnings.take(40)];
      if (category == DakCategory.other) {
        warnings.add('श्रेणी अन्य डाक है; मूल जानकारी देखकर बदल सकते हैं।');
      }
      final fieldValues = <String, Set<String>>{};
      final evidence = <String, String>{};
      final quotes = <String>[];
      final pages = <int>{};
      for (final value in record.fields) {
        if (value.page > 0) pages.add(value.page);
        if (value.evidence.trim().isNotEmpty &&
            !quotes.contains(value.evidence.trim())) {
          quotes.add(value.evidence.trim());
        }
        if (value.key == 'dak_category' ||
            category == DakCategory.application1734 &&
                DakRecord.retired1734Fields.contains(value.key) ||
            !DakRecord.fieldLabels.containsKey(value.key))
          continue;
        var normalized = PairviAiRegistry.normalize(
          value.key,
          value.value,
          form: PairviAiForm.dak,
        );
        if (normalized == null) continue;
        if (value.key == 'subject' && category == DakCategory.other &&
            DakRecord.warrantGroup(normalized) != null) {
          final sourceType = DakRecord.letterSubjectType(value.evidence);
          if (sourceType != DakRecord.letterSubjectType(normalized)) continue;
          normalized = DakRecord.letterSubjectValue(value.evidence)!;
        }
        if (category == DakCategory.witnessSummons &&
            value.key == 'recipient_name' &&
            !DakOcrParser.hasFieldRole(value.key, normalized, value.evidence, witnessOnly: true)) {
          continue;
        }
        if (value.key == 'witness_phone') {
          final witness = record.fields.where((fact) => fact.key == 'recipient_name' &&
              DakOcrParser.hasFieldRole(fact.key, fact.value, fact.evidence, witnessOnly: true)).toList();
          if (category != DakCategory.witnessSummons || witness.length != 1 ||
              witness.single.value.contains('\n') || witness.single.page != value.page ||
              !DakOcrParser.hasFieldRole(value.key, normalized, value.evidence)) continue;
        }
        fieldValues.putIfAbsent(value.key, () => {}).add(normalized);
        evidence[value.key] = value.evidence;
      }
      final fields = <String, String>{}, unmapped = <String, String>{};
      for (final entry in fieldValues.entries) {
        if (entry.value.length != 1) {
          evidence.remove(entry.key);
          warnings.add(
            '${DakRecord.fieldLabels[entry.key]} के अलग मान हैं; स्वयं जाँचें।',
          );
          continue;
        }
        (category.storageFieldKeys.contains(entry.key)
                ? fields
                : unmapped)[entry.key] =
            entry.value.single;
      }
      final references = <DakIntakeSourcePage>[];
      for (final page in pages.toList()..sort()) {
        final reference = sourcePages[page];
        if (reference != null) {
          references.add(reference);
        } else {
          warnings.add(
            'प्रस्ताव के पृष्ठ $page का मूल दस्तावेज़ नहीं मिला; दस्तावेज़ फिर जोड़ें।',
          );
        }
      }
      // A whole typed batch must never become every record's सूचना. Retain
      // the single matching original letter, using verbatim evidence only.
      var raw = quotes.join('\n');
      var uniquelyMatchedTypedLetter = false;
      if (pages.isEmpty && typedLetters.isNotEmpty) {
        final matching = typedLetters
            .where(
              (letter) =>
                  quotes.isNotEmpty &&
                  quotes.every(
                    (quote) =>
                        PairviAiCase.compact(letter)
                            .contains(PairviAiCase.compact(quote)),
                  ),
            )
            .toList();
        if (matching.length == 1) {
          raw = matching.single;
          uniquelyMatchedTypedLetter = true;
        } else if (typedLetters.length == 1 && attachments.isEmpty) {
          raw = typedLetters.single;
        } else {
          warnings.add(
            'लिखे हुए पाठ में इस डाक का हिस्सा स्पष्ट नहीं है; मूल पाठ से जाँचें।',
          );
        }
      }
      if (category == DakCategory.vehicleRelease && !fields.containsKey('subject')) {
        final type = DakRecord.letterSubjectType(raw);
        if (DakRecord.vehicleTypes.contains(type)) {
          fields['subject'] = type!;
          evidence['subject'] = _heading(raw);
        }
      }
      if (category == DakCategory.other && !fields.containsKey('subject')) {
        final heading = _heading(raw);
        if (heading.isNotEmpty) {
          fields['subject'] = DakRecord.letterSubjectValue(heading) ?? heading;
          evidence['subject'] = heading;
        }
      }
      // Reuse local evidence and subtype-specific allowlist. Do not replace
      // a conflicting AI or locally extracted value with a guessed value.
      final active = category.fieldsForSubject(fields['subject'] ?? '').where((key) =>
        category == DakCategory.other || category.ocrFieldKeys.contains(key)).toList();
      for (final key in fields.keys.toList()) {
        if (!active.contains(key)) unmapped[key] = fields.remove(key)!;
      }
      DakOcrResult? verifiedTyped;
      final independentTypedSource = pages.isEmpty && attachments.isEmpty &&
          (uniquelyMatchedTypedLetter || typedLetters.length == 1);
      if (raw.trim().isNotEmpty && independentTypedSource) {
        final local = DakOcrParser.parse(raw, category: category, fallbackToOther: true, typed: true, learning: learning);
        if (local.requiresDocumentSplit) {
          // Do not retain AI-combined facts from an independently ambiguous letter.
          fields.clear();
          evidence.clear();
          unmapped.clear();
          warnings.add('मूल पाठ में कई पत्र या अस्पष्ट तालिका हैं; अलग करके जाँचें।');
        } else {
          verifiedTyped = local;
          final localSubject = local.fields['subject'];
          if (category == DakCategory.other && localSubject != null &&
              DakRecord.warrantGroup(localSubject) != null) {
            // The original typed heading is stronger than an AI paraphrase.
            fields['subject'] = localSubject;
            evidence['subject'] = local.evidence['subject'] ?? '';
          }
          for (final key in fields.keys.toList()) {
              if (key == 'subject') continue;
              final localValue = local.fields[key];
              if (localValue != null &&
                  !local.conflictedFields.contains(key) &&
                  category.personIdentityLabels(fields['subject'] ?? '').containsKey(key) &&
                  DakPersonIdentity.isBareNameOf(fields[key]!, localValue)) {
                fields[key] = localValue;
                evidence[key] = local.evidence[key] ?? evidence[key] ?? '';
                continue;
              }
              if (local.conflictedFields.contains(key) ||
                  localValue != null &&
                      PairviAiCase.compact(localValue) != PairviAiCase.compact(fields[key]!)) {
                fields.remove(key);
                evidence.remove(key);
                warnings.add('${DakRecord.fieldLabels[key]} में स्थानीय पाठ और AI का अंतर है; मूल से स्वयं भरें।');
              }
          }
          for (final entry in local.fields.entries) {
            if (!active.contains(entry.key) || fields.containsKey(entry.key) ||
                fieldValues.containsKey(entry.key) || local.conflictedFields.contains(entry.key)) continue;
            fields[entry.key] = entry.value;
            evidence[entry.key] = local.evidence[entry.key] ?? '';
          }
        }
      }
      // A generic relative/address quoted separately by AI is not proof of
      // ownership. Allow it to enter a combined field only when the original
      // typed letter or the owner's own role-anchored quote associates it.
      final subject = fields['subject'] ?? '';
      for (final key in category.personComponentKeys(subject)) {
        final part = fields[key];
        final owner = category.personLegacyOwner(key, subject)!;
        final ownerValue = fields[owner];
        if (part == null || ownerValue == null) continue;
        bool matches(DakOcrResult? source) {
          if (source == null || source.requiresDocumentSplit ||
              source.conflictedFields.contains(key) || source.conflictedFields.contains(owner)) return false;
          final scopedOwner = source.fields[owner];
          final scopedPart = source.fields[key];
          return scopedOwner != null && scopedPart != null &&
              (PairviAiCase.compact(ownerValue) == PairviAiCase.compact(scopedOwner) ||
                  DakPersonIdentity.isBareNameOf(ownerValue, scopedOwner)) &&
              PairviAiCase.compact(part) == PairviAiCase.compact(scopedPart);
        }
        if (!matches(verifiedTyped)) {
          final quote = evidence[owner] ?? '';
          final quoted = quote.isEmpty ? null : DakOcrParser.parse(
            quote, category: category, fallbackToOther: true, learning: learning);
          if (!matches(quoted)) {
            unmapped[key] = fields.remove(key)!;
            warnings.add('${DakRecord.fieldLabels[key]} किस व्यक्ति का है, स्रोत से स्वयं जाँचें।');
            continue;
          }
          if (quoted != null && DakPersonIdentity.isBareNameOf(ownerValue, quoted.fields[owner]!)) {
            fields[owner] = quoted.fields[owner]!;
          }
        }
      }
      if (fields.containsKey('witness_phone') &&
          ((fields['recipient_name'] ?? '').isEmpty ||
              fields['recipient_name']!.contains('\n'))) {
        fields.remove('witness_phone');
        evidence.remove('witness_phone');
      }
      candidates.add(
        DakIntakeCandidate(
          category: category,
          fields: fields,
          originalText: raw,
          sourcePages: references,
          evidence: evidence,
          unmappedFields: unmapped,
          warnings: warnings,
          requiresSource:
              pages.isNotEmpty ||
              (attachments.isNotEmpty && !uniquelyMatchedTypedLetter),
        ),
      );
    }
    // An unrecognized AI document is still retained as Other. The operator can
    // retry it later, or enter its fields manually, with the same source file.
    if (candidates.isEmpty &&
        attachments.isEmpty &&
        originalText.trim().isNotEmpty) {
      if (typedLetters.length > maxCandidates) {
        throw const FormatException('एक बार में अधिकतम 100 डाक का पाठ डालें।');
      }
      candidates.addAll([
        for (final original in typedLetters) _fromTextLetter(original, learning),
      ]);
    }
    final coveredPages = {
      for (final candidate in candidates)
        for (final page in candidate.sourcePages) page.uploadedPage,
    };
    for (final source in sourcePages.values) {
      if (coveredPages.contains(source.uploadedPage)) continue;
      candidates.add(
        DakIntakeCandidate(
          category: DakCategory.other,
          fields: const {},
          originalText: '',
          sourcePages: [source],
          requiresSource: true,
          warnings: [
            ...plan.recognitionWarnings.take(40),
            'इस पृष्ठ की जानकारी नहीं पहचानी गई। फिर पढ़ें या स्वयं भरें।',
          ],
        ),
      );
    }
    if (candidates.length > maxCandidates) {
      throw const FormatException('डाक प्रस्ताव अधिक हैं। कम दस्तावेज़ चुनें।');
    }
    return List.unmodifiable(candidates);
  }

  /// Reconcile proposals from the SAME selected source file after OCR and
  /// optional AI review. Match by original page identity, never by name,
  /// crime number or guessed similarity. AI-only pages cannot replace or
  /// erase a local page; multiple AI proposals for one page require review.
  static List<DakIntakeCandidate> reconcileLocalAndAi(
      List<DakIntakeCandidate> local, List<DakIntakeCandidate> ai) {
    String? key(DakIntakeCandidate candidate) {
      if (candidate.sourcePages.length != 1) return null;
      final source = candidate.sourcePages.single;
      return source.attachmentIndex.toString() + '/' + source.page.toString();
    }
    final grouped = <String,List<DakIntakeCandidate>>{};
    for (final candidate in ai) {
      final id = key(candidate);
      if (id != null) grouped.putIfAbsent(id, () => []).add(candidate);
    }
    final result = <DakIntakeCandidate>[];
    for (final original in local) {
      final id = key(original);
      final possible = id == null ? null : grouped[id];
      if (possible == null || possible.isEmpty) {
        result.add(original); continue;
      }
      if (possible.length != 1 || original.requiresDocumentSplit ||
          possible.single.requiresDocumentSplit) {
        result.add(original.copyWith(fields: const {}, evidence: const {}, unmappedFields: const {},
          requiresDocumentSplit: true,
          warnings: [...original.warnings,
            'पृष्ठ पर कई डाक या अस्पष्ट सीमाएँ हैं। मूल से अलग करके ही भरें।'].take(100).toList()));
        continue;
      }
      final remote = possible.single;
      final localType = DakRecord.letterSubjectType(original.fields['subject'] ?? '');
      final remoteType = DakRecord.letterSubjectType(remote.fields['subject'] ?? '');
      final unknownLocal = original.category == DakCategory.other && localType == null &&
          DakOcrParser.categoriesIn(original.originalText).isEmpty;
      if ((!unknownLocal && original.category != remote.category) ||
          localType != null && remoteType != null && localType != remoteType) {
        result.add(original.copyWith(fields: const {}, evidence: const {}, unmappedFields: const {},
          warnings: [...original.warnings,
            'स्थानीय OCR और AI की डाक श्रेणी अलग है। मूल देखकर श्रेणी चुनें।'].take(100).toList()));
        continue;
      }
      final category = unknownLocal ? remote.category : original.category;
      final conflicts = {...original.conflictedFields, ...remote.conflictedFields};
      final localSubject = original.fields['subject'];
      final remoteSubject = remote.fields['subject'];
      if (localType == DakRecord.bwType && remoteType == DakRecord.bwType &&
          localSubject != null && remoteSubject != null &&
          localSubject.startsWith('BW-') && remoteSubject.startsWith('BW-') &&
          localSubject != remoteSubject) {
        result.add(original.copyWith(fields: const {}, evidence: const {},
          unmappedFields: const {}, conflictedFields: {...conflicts, 'subject'},
          warnings: [...original.warnings, 'BW की राशि OCR और AI में अलग है; मूल पत्र से जाँचें।'].take(100).toList()));
        continue;
      }
      final subject = localSubject ?? remoteSubject ?? '';
      final allowed = category.fieldsForSubject(subject).toSet()
        ..removeWhere((key) => category != DakCategory.other && !category.ocrFieldKeys.contains(key));
      final fields = <String,String>{}, evidence = <String,String>{};
      final roles = category.personIdentityLabels(subject);
      final aiIdentityReview = <String,String>{};
      for (final field in allowed) {
        final a = original.fields[field], b = remote.fields[field];
        if (a != null && b != null && PairviAiCase.compact(a) != PairviAiCase.compact(b)) {
          final isIdentity = roles.containsKey(field);
          if (isIdentity && DakPersonIdentity.isBareNameOf(b, a)) {
            // Keep fully grounded local details.
          } else if (isIdentity && DakPersonIdentity.isBareNameOf(a, b) &&
              (remote.evidence[field]?.trim().isNotEmpty ?? false)) {
            aiIdentityReview[field] = b;
          } else {
            conflicts.add(field);
          }
        }
        if (conflicts.contains(field)) continue;
        final value = a ?? b;
        final quote = a == null ? remote.evidence[field] : original.evidence[field];
        if (value == null || quote == null || quote.trim().isEmpty) continue;
        fields[field] = value;
        evidence[field] = quote;
      }
      for (final field in fields.keys.toList()) {
        final owner = field == 'witness_phone' ? 'recipient_name' :
            category.personLegacyOwner(field, subject);
        final identity = fields[owner];
        final fromLocal = original.fields.containsKey(field);
        final sourceOwner = (fromLocal ? original : remote).fields[owner];
        final orphan = owner != null &&
            (conflicts.contains(owner) ||
              (field == 'witness_phone' && (identity == null || identity.contains('\n'))) ||
              (!fromLocal && (aiIdentityReview.containsKey(owner) || identity == null)) ||
              (identity != null && (sourceOwner == null ||
                (sourceOwner != identity && !DakPersonIdentity.isBareNameOf(sourceOwner, identity)))));
        final unscopedConflict = owner == null &&
            const {'father_name', 'address', 'opponent_address'}.contains(field) &&
            roles.keys.any(conflicts.contains);
        if (!orphan && !unscopedConflict) continue;
        fields.remove(field);
        evidence.remove(field);
        if (conflicts.contains(owner) || unscopedConflict) conflicts.add(field);
      }
      final unmapped = Map<String,String>.of(original.unmappedFields)
        ..removeWhere((field, value) => conflicts.contains(field) || fields.containsKey(field));
      result.add(original.copyWith(category: category, fields: fields, evidence: evidence,
        originalText: original.originalText.trim().isEmpty ? remote.originalText : original.originalText,
        unmappedFields: unmapped, conflictedFields: conflicts,
        warnings: <String>{
          for (final entry in aiIdentityReview.entries)
            if (!conflicts.contains(entry.key) && fields.containsKey(entry.key))
              'AI सुझाव, स्वतः नहीं भरा (${roles[entry.key]}): ${entry.value}। मूल से जाँचें।',
          if (conflicts.isNotEmpty)
            'स्थानीय OCR और AI में विरोधी मान खाली रखे गए: ' +
              conflicts.map((key) => DakRecord.fieldLabels[key] ?? key).join(', '),
          ...original.warnings, ...remote.warnings,
        }.take(100).toList()));
    }
    return List.unmodifiable(result);
  }

  /// Called only after the operator selects pages belonging to one letter.
  /// Same case number alone never triggers grouping. A conflict cannot be
  /// resolved by silently keeping the first or last value.
  static DakIntakeCandidate merge(List<DakIntakeCandidate> candidates) {
    if (candidates.any((candidate) => candidate.requiresDocumentSplit)) {
      throw const FormatException('अस्पष्ट पृष्ठ पहले अलग करके जाँचें।');
    }
    if (candidates.length < 2 || candidates.length > maxCandidates) {
      throw const FormatException('एक ही डाक के कम से कम दो हिस्से चुनें।');
    }
    final categories = candidates
        .map((item) => item.category)
        .where((category) => category != DakCategory.other)
        .toSet();
    if (categories.length > 1) {
      throw const FormatException(
        'चुने हिस्सों की श्रेणी अलग है। पहले श्रेणी जाँचें।',
      );
    }
    final category = categories.firstOrNull ?? DakCategory.other;
    final types = {
      for (final item in candidates)
        if (DakRecord.letterSubjectType(item.fields['subject'] ?? '') != null)
          DakRecord.letterSubjectType(item.fields['subject'] ?? '')!,
    };
    if (types.length > 1 ||
        types.isNotEmpty && category != DakCategory.other &&
            (category != DakCategory.vehicleRelease ||
              !DakRecord.vehicleTypes.contains(types.single))) {
      throw const FormatException('चुने हिस्सों के पत्र प्रकार अलग हैं। अलग डाक रखें।');
    }
    final mergedConflicts = <String>{for (final candidate in candidates) ...candidate.conflictedFields};
    final combined = <String, String>{};
    final evidence = <String, String>{};
    final sources = <String, DakIntakeSourcePage>{};
    final warnings = <String>{};
    final text = <String>[];
    for (final item in candidates) {
      for (final entry in {...item.unmappedFields, ...item.fields}.entries) {
        if (mergedConflicts.contains(entry.key)) continue;
        if (category == DakCategory.application1734 &&
            DakRecord.retired1734Fields.contains(entry.key)) continue;
        final current = combined[entry.key];
        if (current != null &&
            PairviAiCase.compact(current) !=
                PairviAiCase.compact(entry.value)) {
          throw FormatException(
            '${DakRecord.fieldLabels[entry.key] ?? entry.key} अलग है। हिस्से जोड़ने से पहले मान जाँचें।',
          );
        }
        combined[entry.key] = entry.value;
      }
      evidence.addAll(item.evidence);
      for (final source in item.sourcePages) {
        sources['${source.attachmentIndex}/${source.page}'] = source;
      }
      warnings.addAll(item.warnings);
      if (item.originalText.isNotEmpty && !text.contains(item.originalText)) {
        text.add(item.originalText);
      }
    }
    final raw = text.join('\n\n');
    if (raw.length > PrintedOcrParser.maxTextChars) {
      throw const FormatException('संयुक्त डाक का पाठ बहुत लंबा है।');
    }
    evidence.removeWhere((key, _) => mergedConflicts.contains(key));
    final fields = <String, String>{}, unmapped = <String, String>{};
    for (final entry in combined.entries) {
      if (category == DakCategory.application1734 &&
          DakRecord.retired1734Fields.contains(entry.key)) continue;
      (category.fieldsForSubject(combined['subject'] ?? '').contains(entry.key) ? fields : unmapped)[entry.key] =
          entry.value;
    }
    return DakIntakeCandidate(
      category: category,
      fields: fields,
      originalText: raw,
      sourcePages: sources.values.toList(),
      evidence: evidence,
      unmappedFields: unmapped,
      warnings: <String>{...warnings,
        if (mergedConflicts.isNotEmpty) 'विरोधी OCR मान रिक्त रखे गए; मूल से स्वयं भरें।',
      }.take(100).toList(),
      conflictedFields: mergedConflicts,
      requiresSource: candidates.any((candidate) => candidate.requiresSource),
    );
  }

  /// Combines the operator's current records after their source pages have
  /// been grouped. A missing date/case link on one continuation page is not a
  /// conflicting value. Edited information and notes survive the grouping.
  static DakRecord mergeRecords(
    List<DakRecord> records, {
    required DakIntakeCandidate candidate,
  }) {
    if (records.length < 2 || records.length > maxCandidates) {
      throw const FormatException('एक ही डाक के कम से कम दो हिस्से चुनें।');
    }
    for (final record in records) {
      record.validate();
    }
    final common = records
        .map(
          (record) => (
            record.receivedDate,
            record.status,
            record.reminderAtUtc?.toUtc().toIso8601String(),
          ),
        )
        .toSet();
    if (common.length > 1) {
      throw const FormatException(
        'चुने ड्राफ्ट की प्राप्ति तिथि, स्थिति या रिमाइंडर अलग हैं। पहले उनका मिलान करें।',
      );
    }
    final dueDates = {
      for (final record in records)
        if (record.effectiveDueDate.isNotEmpty) record.effectiveDueDate,
      if ((candidate.fields['next_date'] ?? '').isNotEmpty)
        candidate.fields['next_date']!,
    };
    if (dueDates.length > 1) {
      throw const FormatException(
        'चुने ड्राफ्ट की पेशी / समय सीमा अलग है। पहले सही तिथि चुनें।',
      );
    }
    final caseIds = records
        .map((record) => record.caseId)
        .whereType<int>()
        .toSet();
    if (caseIds.length > 1) {
      throw const FormatException(
        'चुने ड्राफ्ट अलग मुकदमों से जुड़े हैं। पहले सही केस लिंक चुनें।',
      );
    }
    final mergedFields = Map<String, String>.of(candidate.fields);
    final active = candidate.category.fieldsForSubject(candidate.fields['subject'] ?? '');
    for (final record in records.where((item) => item.category == candidate.category)) {
      for (final entry in record.fields.entries) {
        final legacy = candidate.category == DakCategory.application1734 &&
            DakRecord.retired1734Fields.contains(entry.key);
        final hidden = candidate.category == DakCategory.other &&
            candidate.category.storageFieldKeys.contains(entry.key) && !active.contains(entry.key);
        if (!legacy && !hidden) continue;
        if (mergedFields.containsKey(entry.key) && mergedFields[entry.key] != entry.value) {
          throw FormatException('पुराने सुरक्षित ${DakRecord.fieldLabels[entry.key]} के मान अलग हैं। अलग ड्राफ्ट रखें।');
        }
        mergedFields[entry.key] = entry.value;
      }
    }
    final merged = records.first.copyWith(
      category: candidate.category,
      fields: mergedFields,
      dueDate: dueDates.firstOrNull ?? '',
      caseId: caseIds.firstOrNull,
      sourceText: candidate.originalText,
      informationText: records
          .map((record) => record.informationText)
          .where((text) => text.isNotEmpty)
          .toSet()
          .join('\n\n'),
      notes: records
          .map((record) => record.notes)
          .where((text) => text.isNotEmpty)
          .toSet()
          .join('\n\n'),
    );
    // Validate lengths and date consistency before a repository deletes any
    // component draft. A rejected merge leaves every source record untouched.
    merged.validate();
    return merged;
  }
}
