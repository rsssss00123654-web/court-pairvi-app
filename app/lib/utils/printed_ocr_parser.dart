import 'dart:typed_data';

import 'legal_alias_parser.dart';
import 'smart_parser_core.dart';
import 'universal_parser_labels.dart';

part 'ncrb_ocr_parser.dart';
part 'printed_ocr_page_engine.dart';

typedef OcrPageProgress = void Function(int completed, int total);

/// Operator context helps cropped tables without assigning document provenance.
enum OcrDocumentHint { automatic, witnessList, accusedList }

class OcrScanCancelled implements Exception {
  const OcrScanCancelled();
}

/// Local printed-text extraction. No inferred facts or database writes.
class OcrCandidate {
  final String key, value, rawLine;
  final int line;
  final String? phone, role, pno;
  final bool alternative;
  final String sourceType;
  final bool superseded;
  final int page;
  final int? continuedPage, continuedLine;
  final LegalPersonIdentity? identity;
  const OcrCandidate(
    this.key,
    this.value,
    this.rawLine,
    this.line, {
    this.phone,
    this.role,
    this.pno,
    this.alternative = false,
    this.sourceType = '',
    this.superseded = false,
    this.page = 1,
    this.identity,
    this.continuedPage,
    this.continuedLine,
  });
  bool get isPerson => key == 'witness' || key == 'accused';
  String get confidence => 'UNKNOWN';
}

typedef OcrRegion = ({double left, double top, double right, double bottom});

class OcrPagePreview {
  const OcrPagePreview(this.bytes, [this.lines = const {}]);
  final Uint8List bytes;
  final Map<String, OcrRegion> lines;

  static String lineKey(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// Bounded selected image held only during review, never a database column.
class OcrPageImage {
  const OcrPageImage(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;
}

class OcrDraft {
  final List<OcrCandidate> candidates;
  final String rawText;
  final int pageCount;
  final List<String> sourceDocuments;
  final int unresolvedPersonRows;
  final Set<String> repeatedPhotoDocuments;
  final Map<int, OcrPagePreview> previews;
  /// Original 1-based PDF pages for an explicitly selected subset. Candidate
  /// and preview page indexes remain local to this draft for compatibility.
  final List<int> sourcePageNumbers;
  final String recognitionMode;
  final List<String> engineNotes;
  final Map<int, OcrPageImage> aiImages;
  const OcrDraft(
    this.candidates,
    this.rawText, {
    this.pageCount = 1,
    this.sourceDocuments = const [],
    this.unresolvedPersonRows = 0,
    this.repeatedPhotoDocuments = const {},
    this.previews = const {},
    this.sourcePageNumbers = const [],
    this.recognitionMode = 'offline',
    this.engineNotes = const [],
    this.aiImages = const {},
  });

  /// Translate a draft-local page index to its physical source page.
  /// The OCR limit bounds the number of selected pages, not their numbers.
  int originalPageNumber(int page) {
    if (page < 1 || page > pageCount) {
      throw RangeError.range(page, 1, pageCount, 'page');
    }
    return sourcePageNumbers.isEmpty ? page : sourcePageNumbers[page - 1];
  }

  OcrDraft withSourceDocuments(
    List<String> documents, {
    bool fromPhotos = false,
    Map<int, OcrPagePreview> previews = const {},
  }) {
    final seen = <String>{};
    final repeated = <String>{
      if (fromPhotos)
        for (final document in documents)
          if (!seen.add(document)) document,
    };
    return OcrDraft(
      candidates,
      rawText,
      pageCount: pageCount,
      sourceDocuments: List.unmodifiable(documents),
      unresolvedPersonRows: unresolvedPersonRows,
      repeatedPhotoDocuments: Set.unmodifiable(repeated),
      previews: Map.unmodifiable(previews),
      sourcePageNumbers: sourcePageNumbers,
      recognitionMode: recognitionMode, engineNotes: engineNotes, aiImages: aiImages,
    );
  }

  OcrDraft withSourcePageNumbers(List<int> pages) {
    if (pages.length != pageCount || pages.toSet().length != pages.length ||
        pages.any((page) => page < 1)) {
      throw const FormatException('OCR source page mapping is invalid');
    }
    return OcrDraft(candidates, rawText, pageCount: pageCount,
      sourceDocuments: sourceDocuments, unresolvedPersonRows: unresolvedPersonRows,
      repeatedPhotoDocuments: repeatedPhotoDocuments, previews: previews,
      sourcePageNumbers: List.unmodifiable(pages),
      recognitionMode: recognitionMode, engineNotes: engineNotes, aiImages: aiImages);
  }

  OcrDraft withRecognition(String mode, List<String> notes, Map<int, OcrPageImage> images) =>
      OcrDraft(candidates, rawText, pageCount: pageCount, sourceDocuments: sourceDocuments,
        unresolvedPersonRows: unresolvedPersonRows, repeatedPhotoDocuments: repeatedPhotoDocuments,
        previews: previews, sourcePageNumbers: sourcePageNumbers,
        recognitionMode: mode, engineNotes: List.unmodifiable(notes), aiImages: Map.unmodifiable(images));

  /// Select reviewed source pages without mixing candidates from other cases.
  /// Cross-page facts are dropped unless both source pages remain selected.
  OcrDraft selectPages(Set<int> pages) {
    final picked = pages.toList()..sort();
    if (picked.isEmpty || picked.any((p) => p < 1 || p > pageCount) ||
        sourceDocuments.length != pageCount ||
        (sourcePageNumbers.isNotEmpty && sourcePageNumbers.length != pageCount)) {
      throw const FormatException('Invalid OCR page selection');
    }
    final mapping = {for (var i=0; i<picked.length; i++) picked[i]: i+1};
    final marker = RegExp(r'^--- पृष्ठ (\d+)(, OCR \d+)? ---[ \t]*$',multiLine:true);
    final matches = marker.allMatches(rawText).toList();
    final text = <String>[];
    if (matches.isEmpty && pageCount == 1) {
      text.add(rawText);
    } else {
      for (var i=0; i<matches.length; i++) {
        final old = int.tryParse(matches[i][1]!);
        final page = mapping[old];
        if (page == null) continue;
        final body = rawText.substring(matches[i].end,
            i+1 < matches.length ? matches[i+1].start : rawText.length).trim();
        text.add('--- पृष्ठ $page${matches[i][2] ?? ''} ---\n$body');
      }
    }
    return OcrDraft([
      for (final row in candidates)
        if (mapping.containsKey(row.page) &&
            (row.continuedPage == null || mapping.containsKey(row.continuedPage)))
          OcrCandidate(row.key,row.value,row.rawLine,row.line,
            phone:row.phone,role:row.role,pno:row.pno,alternative:row.alternative,
            sourceType:row.sourceType,superseded:row.superseded,identity:row.identity,
            page:mapping[row.page]!,continuedPage:mapping[row.continuedPage],
            continuedLine:row.continuedLine),
    ],text.join('\n'),pageCount:picked.length,
      sourceDocuments:[for(final p in picked) sourceDocuments[p-1]],
      sourcePageNumbers:[for(final p in picked) originalPageNumber(p)],
      repeatedPhotoDocuments:repeatedPhotoDocuments,
      previews:{for(final p in picked) if(previews.containsKey(p)) mapping[p]!:previews[p]!},
      // A mixed-document scan always returns to local human review first.
      recognitionMode:'offline',engineNotes:engineNotes,
      aiImages:{for(final p in picked) if(aiImages.containsKey(p)) mapping[p]!:aiImages[p]!},
      unresolvedPersonRows:unresolvedPersonRows,
    );
  }

  bool get hasRecognizedText => rawText
      .replaceAll(
        RegExp(r'^--- पृष्ठ \d+(?:, OCR \d+)? ---$', multiLine: true),
        '',
      )
      .trim()
      .isNotEmpty;

  /// Select one evidenced value per still-empty scalar field. A contradictory
  /// reading remains unselected; superseded FIR values remain visible for review.
  Set<int> suggestedScalarSelections({
    required bool Function(OcrCandidate) canFill,
    required bool Function(OcrCandidate) isEmpty,
  }) {
    final byField = <String, List<int>>{};
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      if (!c.isPerson && !c.superseded && c.value.trim().isNotEmpty) {
        byField.putIfAbsent(c.key, () => <int>[]).add(i);
      }
    }
    final selected = <int>{};
    for (final indices in byField.values) {
      final values = indices.map((i) => candidates[i].value.trim()).toSet();
      if (values.length != 1) continue;
      final eligible = indices.where((i) => canFill(candidates[i]) &&
          isEmpty(candidates[i])).toList();
      if (eligible.isEmpty) continue;
      selected.add(eligible.firstWhere((i) => !candidates[i].alternative,
          orElse: () => eligible.first));
    }
    return selected;
  }

  bool hasConflict(String key) =>
      candidates.where((c) => c.key == key).map((c) => c.value).toSet().length >
      1;
}

class PrintedOcrParser {
  static const labels = <String, String>{
    'case_no': 'मुकदमा संख्या',
    'crime_no': 'अपराध संख्या',
    'year': 'अपराध वर्ष',
    'cnr': 'CNR',
    'thana': 'थाना',
    'sections': 'धारा',
    'parties': 'पक्षकार',
    'court': 'न्यायालय',
    'next_date': 'अग्रिम तिथि',
    'officer': 'अभियोजन अधिकारी',
    'chargesheet_date': 'आरोपपत्र दिनांक',
    'cognizance_date': 'संज्ञान दिनांक',
    'charge_date': 'आरोप गठन दिनांक',
    'stage': 'केस स्टेज',
    'file_category': 'फाइल श्रेणी',
    'witness': 'साक्षी का नाम',
    'accused': 'अभियुक्त का नाम',
    'chief_exam': 'मुख्य परीक्षा',
    'cross_exam': 'जिरह',
    're_exam': 'पुनः परीक्षा',
    'remaining_witnesses': 'शेष साक्षी',
    'next_action': 'अगली कार्यवाही',
    'remarks': 'टिप्पणी',
    'disposal_note': 'निस्तारण विवरण',
    'summon_status': 'मुकदमे के समन की स्थिति',
    'custody_status': 'अभियुक्त की स्थिति',
    'disposal_status': 'मुकदमे के निस्तारण की स्थिति',
    'pending_since_date': 'मुकदमा कब से लंबित है',
    'district': 'जनपद (मैन्युअल जाँच)',
    'complainant': 'वादी (मैन्युअल जाँच)',
    'investigator': 'विवेचक (मैन्युअल जाँच)',
    'hearing_date': 'सुनवाई दिनांक (मैन्युअल जाँच)',
    'order_text': 'आदेश (मैन्युअल जाँच)',
    'summons': 'समन (मैन्युअल जाँच)',
    'warrant': 'वारंट (मैन्युअल जाँच)',
    'act': 'अधिनियम (मैन्युअल जाँच)',
    'order_no': 'आदेश संख्या (मैन्युअल जाँच)',
    'order_date': 'आदेश की तारीख (मैन्युअल जाँच)',
    'summons_no': 'समन संख्या (मैन्युअल जाँच)',
    'summons_date': 'समन जारी होने की तारीख (मैन्युअल जाँच)',
    'warrant_no': 'वारंट संख्या (मैन्युअल जाँच)',
    'warrant_date': 'वारंट जारी होने की तारीख (मैन्युअल जाँच)',
    'service_date': 'तामील की तारीख (मैन्युअल जाँच)',
  };

  // These are exact display aliases for existing stored options, not inferred
  // states. Apply them only after a complete, anchored field label is matched;
  // preserve the original evidence and document/page context below.
  static const _displayOptionAliases = <String, Map<String, String>>{
    'stage': {
      'हाजिरी': 'हाज़िरी',
      'आरोप निर्धारण': 'आरोप',
      'साक्ष्य / गवाही': 'साक्ष्य',
    },
    'file_category': {
      'सामान्य': 'General',
      'ऑपरेशन कन्विक्शन': 'Operation Conviction',
      'ऑपरेशन कन्विक्शन में प्रतीक्षारत': 'Waiting OC',
      'कार्ययोजना': 'Action Plan',
      'मॉनिटरिंग सेल': 'Monitoring Cell',
    },
    'summon_status': {
      'समन जारी नहीं हुआ': 'Not Issued',
      'समन जारी हुआ': 'Issued',
      'पीठासीन अधिकारी अवकाश पर': 'P.O. on Leave',
      'VC जारी': 'VC Issued',
      'कार्यवाही पूरी': 'Completed',
    },
    'disposal_status': {
      'सज़ा': 'सज़ा (Conviction)',
      'दोषमुक्ति': 'दोषमुक्ति (Acquittal)',
    },
  };
  static String digits(String text) => SmartParserCore.digits(text);

  static String? date(String input) => SmartParserCore.isoDate(input);

  static bool _nameOnly(String value) =>
      value.length <= 120 &&
      RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$')
          .hasMatch(LegalAliasParser.nameForValidation(value)) &&
      !RegExp(
        r'(?:पुत्र|पुत्री|पत्नी|निवासी|पता|मोबाइल|थाना|जनपद|विवेचक|धारा|दिनांक|\b(?:address|phone|father|son|wife|district)\b)',
        caseSensitive: false,
      ).hasMatch(value);

  static final _indentedPersonDetail = RegExp(
    r'^ +(?:पुत्री|पुत्र|पत्नी|निवासी|नि[०0.]|[swd]/o|r/o)(?=\s|[:：])',
    caseSensitive: false,
  );

  static final _numberedRow = RegExp(r'^([0-9०-९]{1,4})(?:[.)।]\s+|-\s*)(.+)$');
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static String? tableColumn(String text) => _NcrbParser.header(text);

  static OcrDraft parsePages(
    List<String> pages, {
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    List<int>? sourcePageNumbers,
  }) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    if (sourcePageNumbers != null &&
        (sourcePageNumbers.length != pages.length ||
            sourcePageNumbers.toSet().length != pages.length ||
            sourcePageNumbers.any((page) => page < 1))) {
      throw ArgumentError('OCR source page mapping is invalid');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    final ncrbPages = <_NcrbPage>[];
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final adjacent = i > 0 && (sourcePageNumbers == null ||
          sourcePageNumbers[i] == sourcePageNumbers[i - 1] + 1);
      if (!adjacent) previous = null;
      ncrbPages.add(
        _NcrbParser.parse(
          input,
          i + 1,
          hint: hint,
          previous: adjacent ? ncrbPages.last : null,
        ),
      );
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null &&
          all.isNotEmpty &&
          all.last.isPerson &&
          all.last.page == i &&
          all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length &&
              !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(
              last.rawLine.split('\n').first,
            );
            if (continued != null &&
                detail != null &&
                firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(
                firstRow.group(0)!,
                firstRow.group(2)!,
              );
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key,
                  last.value,
                  last.rawLine,
                  last.line,
                  page: last.page,
                  identity: identity,
                  role: last.role,
                  phone: last.phone,
                  pno: last.pno,
                  continuedPage: i + 1,
                  continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _PrintedPageEngine._parse(
        lines.join('\n'),
        previous: previous,
        skipPersonLines: ncrbPages.last.personTableLines,
      );
      final page = i + 1;
      previous = parsed.continuation;
      unresolved +=
          parsed.draft.unresolvedPersonRows + ncrbPages.last.unresolvedRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(
          OcrCandidate(
            c.key,
            c.value,
            c.rawLine,
            c.line,
            phone: c.phone,
            role: c.role,
            pno: c.pno,
            page: page,
            identity: c.identity,
          ),
        );
      }
    }
    final typed = ncrbPages.expand((p) => p.rows).toList();
    final firIds = ncrbPages
        .where((p) => p.kind == 'fir' && p.identity != null)
        .map((p) => p.identity!)
        .toSet();
    final chargeIds = ncrbPages
        .where((p) => p.kind == 'charge_sheet' && p.identity != null)
        .map((p) => p.identity!)
        .toSet();
    final sameCase =
        firIds.length == 1 &&
        chargeIds.length == 1 &&
        firIds.single == chargeIds.single;
    final matchedPages = <int>{
      if (sameCase)
        for (var i = 0; i < ncrbPages.length; i++)
          if (ncrbPages[i].identity == firIds.single) i + 1,
    };
    bool preferredCandidate(OcrCandidate c) =>
        c.sourceType == 'charge_sheet' && matchedPages.contains(c.page);
    final preferredKeys = typed
        .where(preferredCandidate)
        .map((c) => c.key)
        .toSet();
    final seen = <String>{};
    String scalarKey(OcrCandidate c) => [c.page, c.key, c.value].join('|');
    for (final c in typed) {
      if (!c.isPerson) seen.add(scalarKey(c));
    }
    final combined = [
      ...all.where((c) => !seen.contains(scalarKey(c))),
      ...typed,
    ];
    // Keep original FIR candidates for review; only deprioritize them when
    // explicit identifiers agree. Never silently combine unrelated cases.
    if (sameCase) {
      final preferred = combined.where(preferredCandidate).toList();
      final rest = combined.where((c) => !preferredCandidate(c)).map((c) {
        if (c.sourceType != 'fir' ||
            !matchedPages.contains(c.page) ||
            !preferredKeys.contains(c.key))
          return c;
        return OcrCandidate(
          c.key,
          c.value,
          c.rawLine,
          c.line,
          page: c.page,
          identity: c.identity,
          phone: c.phone,
          role: c.role,
          pno: c.pno,
          sourceType: c.sourceType,
          alternative: true,
          superseded: true,
        );
      });
      final ordered = [...preferred, ...rest];
      combined
        ..clear()
        ..addAll(ordered);
    }
    return OcrDraft(
      List.unmodifiable(combined),
      raw.join('\n\n'),
      pageCount: pages.length,
      sourcePageNumbers: List.unmodifiable(sourcePageNumbers ?? const <int>[]),
      unresolvedPersonRows: unresolved,
    );
  }

  // Parse each engine independently, preserving same-engine person rows.
  static OcrDraft parseAlternatives(
    List<List<String>> pages, {
    OcrDocumentHint hint = OcrDocumentHint.automatic,
    List<int>? sourcePageNumbers,
  }) {
    if (pages.any((page) => page.isEmpty) ||
        pages
                .expand((page) => page)
                .fold<int>(0, (sum, text) => sum + text.length) >
            maxTextChars) {
      throw ArgumentError('OCR alternatives out of bounds');
    }
    final primaryTexts = pages.map((p) => p.first).toList();
    final primary = parsePages(primaryTexts, hint: hint, sourcePageNumbers: sourcePageNumbers);
    final candidates = primary.candidates.toList();
    final raw = <String>[];
    String key(OcrCandidate c) => [
      c.page,
      c.key,
      OcrPagePreview.lineKey(c.value),
      c.phone,
      c.pno,
      c.role,
      c.identity?.reviewText,
      c.sourceType,
    ].join('|');
    final seen = candidates.map(key).toSet();
    var unresolved = primary.unresolvedPersonRows;
    for (var page = 0; page < pages.length; page++) {
      var offset = 0;
      for (var engine = 0; engine < pages[page].length; engine++) {
        final text = pages[page][engine];
        raw.add(
          '--- पृष्ठ ' +
              (page + 1).toString() +
              ', OCR ' +
              engine.toString() +
              ' ---\n' +
              text,
        );
        if (engine != 0) {
          // Keep the other primary pages in context so an alternative FIR
          // transcription cannot lose charge-sheet precedence or continuation.
          final inputs = primaryTexts.toList()..[page] = text;
          final draft = parsePages(inputs, hint: hint, sourcePageNumbers: sourcePageNumbers);
          if (draft.unresolvedPersonRows > unresolved) {
            unresolved = draft.unresolvedPersonRows;
          }
          for (final c in draft.candidates.where((c) => c.page == page + 1)) {
            final item = OcrCandidate(
              c.key,
              c.value,
              c.rawLine,
              offset + c.line,
              page: page + 1,
              phone: c.phone,
              role: c.role,
              pno: c.pno,
              identity: c.identity,
              alternative: true,
              sourceType: c.sourceType,
              superseded: c.superseded,
              continuedPage: c.continuedPage,
              continuedLine: c.continuedLine,
            );
            if (seen.add(key(item))) candidates.add(item);
          }
        }
        offset += text.split('\n').length;
      }
    }
    return OcrDraft(
      List.unmodifiable(_prioritizeAlternativeSources(candidates, pages, hint)),
      raw.join('\n\n'),
      pageCount: pages.length,
      sourcePageNumbers: primary.sourcePageNumbers,
      unresolvedPersonRows: unresolved,
    );
  }

  static List<OcrCandidate> _prioritizeAlternativeSources(
    List<OcrCandidate> candidates,
    List<List<String>> pages,
    OcrDocumentHint hint,
  ) {
    final identities = <int, String>{};
    final kinds = <int, String>{};
    for (var page = 0; page < pages.length; page++) {
      final ids = <String>{};
      final types = <String>{};
      final complete = <String>{};
      var closure = false;
      for (final text in pages[page]) {
        final evidence = _NcrbParser.parse(text, page + 1, hint: hint);
        if (evidence.identity != null) ids.add(evidence.identity!);
        if (evidence.kind.isNotEmpty) types.add(evidence.kind);
        if (evidence.identity != null && evidence.kind.isNotEmpty) {
          complete.add('${evidence.kind}|${evidence.identity}');
        }
        closure |= _NcrbParser._closure.hasMatch(text);
      }
      // A conflicting OCR identifier is unresolved evidence, not permission
      // to borrow the matching identifier from another engine.
      if (!closure &&
          ids.length == 1 &&
          types.length == 1 &&
          complete.contains('${types.single}|${ids.single}')) {
        identities[page + 1] = ids.single;
        kinds[page + 1] = types.single;
      }
    }
    final firIds = identities.entries
        .where((e) => kinds[e.key] == 'fir')
        .map((e) => e.value)
        .toSet();
    final chargeIds = identities.entries
        .where((e) => kinds[e.key] == 'charge_sheet')
        .map((e) => e.value)
        .toSet();
    final matched =
        firIds.length == 1 &&
        chargeIds.length == 1 &&
        firIds.single == chargeIds.single;
    bool preferred(OcrCandidate c) =>
        matched &&
        c.sourceType == 'charge_sheet' &&
        kinds[c.page] == 'charge_sheet' &&
        identities[c.page] == chargeIds.single;
    final keys = candidates.where(preferred).map((c) => c.key).toSet();
    final result = candidates.map((c) {
      final superseded =
          matched &&
          c.sourceType == 'fir' &&
          kinds[c.page] == 'fir' &&
          identities[c.page] == firIds.single &&
          keys.contains(c.key);
      return OcrCandidate(
        c.key,
        c.value,
        c.rawLine,
        c.line,
        page: c.page,
        identity: c.identity,
        phone: c.phone,
        role: c.role,
        pno: c.pno,
        sourceType: c.sourceType,
        alternative: c.alternative || superseded,
        superseded: superseded,
        continuedPage: c.continuedPage,
        continuedLine: c.continuedLine,
      );
    }).toList();
    return [...result.where(preferred), ...result.where((c) => !preferred(c))];
  }

  static OcrDraft parse(
    String text, {
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) {
    if (text.length > maxTextChars)
      throw ArgumentError('OCR text size out of bounds');
    final ncrb = _NcrbParser.parse(text, 1, hint: hint);
    final base = _PrintedPageEngine._parse(text, skipPersonLines: ncrb.personTableLines).draft;
    if (ncrb.rows.isEmpty && ncrb.unresolvedRows == 0) return base;
    String evidenceKey(OcrCandidate c) =>
        '${c.line}|${c.key}|${OcrPagePreview.lineKey(c.rawLine)}';
    final typed = ncrb.rows.map(evidenceKey).toSet();
    return OcrDraft(
      [
        ...base.candidates.where((c) => !typed.contains(evidenceKey(c))),
        ...ncrb.rows,
      ],
      text,
      unresolvedPersonRows: base.unresolvedPersonRows + ncrb.unresolvedRows,
    );
  }


}
