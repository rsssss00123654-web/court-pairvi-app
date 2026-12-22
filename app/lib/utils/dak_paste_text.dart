import 'parser_person_match.dart';
import '../models/dak_record.dart';
import 'dak_learning.dart';
import 'dak_ocr_parser.dart';
import 'dak_person_identity.dart';
import 'flexible_paste_text.dart';

typedef _Line = ({String text, String source});
typedef _Column = ({String key, String label});

/// An offline typed-paste proposal with the untouched row/line context kept
/// separately from the parsing syntax. Formatting never becomes evidence.
class DakPasteLetter {
  const DakPasteLetter(this.text, this.originalText, this.lines, this.warnings);
  final String text, originalText;
  final List<_Line> lines;
  final List<String> warnings;

  String? originalQuote(String quote) {
    final single = _originalSingleQuote(quote);
    if (single != null) return single;

    // Compound document details retain one parser quote per explicit fact.
    // Those quotes can come from comma-separated text on the same source line.
    final pieces = quote.split('\n');
    if (pieces.length < 2) return null;
    final sources = <String>[];
    for (final piece in pieces) {
      final source = _originalSingleQuote(piece.trim());
      if (source == null) return null;
      sources.add(source);
    }
    return _sourceSpan(sources);
  }

  String? _originalSingleQuote(String quote) {
    if (quote.trim().isEmpty) return null;
    if (originalText.contains(quote)) return quote;
    final start = text.indexOf(quote.trim());
    if (start < 0) return null;
    final end = start + quote.trim().length;
    var offset = 0;
    final sources = <String>[];
    for (final line in lines) {
      final lineEnd = offset + line.text.length;
      if (lineEnd > start &&
          offset < end &&
          line.source.trim().isNotEmpty &&
          !sources.contains(line.source)) {
        sources.add(line.source);
      }
      offset = lineEnd + 1;
    }
    return _sourceSpan(sources);
  }

  String? _sourceSpan(List<String> sources) {
    int? start;
    var cursor = 0;
    var end = 0;
    for (final source in sources) {
      final at = originalText.indexOf(source, cursor);
      if (at < 0) return null;
      start ??= at;
      // Multiple normalized fields may share one physical table/prose row.
      cursor = at;
      final after = at + source.length;
      if (after > end) end = after;
    }
    return start == null ? null : originalText.substring(start, end);
  }
}

class DakPasteText {
  static const _skipWarning =
      'कुछ मान अस्पष्ट थे या उनके कॉलम का अर्थ साफ़ नहीं था। मूल पाठ में जाँचें; उन्हें स्वतः नहीं भरा गया।';
  static const _roles = {
    'applicant_name',
    'recipient_name',
    'accused_name',
    'surety_name',
    'opponent_name',
  };
  static const _dependent = {
    'father_name',
    'person_relative',
    'witness_phone',
    'address',
    'opponent_address',
    'person_accused_address',
    'person_surety_address',
    'person_witness_address',
    'person_pno', 'person_permanent_address',
  };
  static const _categories = {
    'श्रेणी',
    'डाक श्रेणी',
    'डाक की श्रेणी',
    'प्राप्त टेक्स्ट पत्र का प्रकार',
    'पत्र का प्रकार',
    'डाक का प्रकार',
    'category',
    'dak_category',
    'dak category',
    'letter type',
    'document type',
  };
  static const _labels = {
    'फ़ील्ड',
    'फील्ड',
    'कॉलम',
    'शीर्षक',
    'विवरण का नाम',
    'जानकारी',
    'मद',
    'field',
    'label',
    'column',
    'item',
    'key',
  };
  static const _values = {
    'प्राप्त जानकारी',
    'विवरण',
    'जानकारी',
    'प्राप्त मान',
    'मान',
    'value',
    'details',
    'information',
  };
  static const _recordNumberLabels = {'डाक संख्या', 'डाक क्रमांक', 'dak number', 'dak no', 'डाक नं', 'डाक नंबर', 'dak no.'};
  static const _contextLabels = {
    'उच्च न्यायालय', 'पत्र दिनांक', 'पत्र संख्या', 'प्रार्थना पत्र दिनांक',
    'वापसी तिथि', 'वापसी का समय', 'पेशी का समय', 'पेशी का उद्देश्य',
    'प्राथमिकता', 'पैरोकार का मोबाइल नंबर', 'पैरोकार का मोबाइल नम्बर',
    'विपक्षी का विवरण', 'पद', 'पदनाम', 'पत्र क्रमांक',
  };
  static const _genericNames = {'नाम', 'पूरा नाम', 'name', 'full name'};
  static const _witnessHeadings = {
    'साक्षी',
    'गवाह',
    'साक्षीगण',
    'गवाहों का विवरण',
    'साक्षी का विवरण',
    'साक्षियों का विवरण',
    'गवाहों की सूची',
    'साक्षियों की सूची',
    'witnesses',
    'witness details',
    'witness list',
  };
  static const _witnessComponents = {
    'father_name',
    'person_relative',
    'address',
    'person_witness_address',
    'witness_phone',
  };
  static const _ignore = {
    'क्रमांक',
    'क्रम संख्या',
    'क्र सं',
    'क्रं सं',
    's no',
    'sr no',
    'sl no',
    'serial',
    'serial no',
  };
  static const _extra = <String, _Column>{
    'एफ आई आर नंबर': (key: 'crime_no', label: 'अपराध संख्या'),
    'एफआईआर नंबर': (key: 'crime_no', label: 'अपराध संख्या'),
    'एफ आई आर संख्या': (key: 'crime_no', label: 'अपराध संख्या'),
    'एफआईआर': (key: 'crime_no', label: 'अपराध संख्या'),
    'मुकदमा नं': (key: 'case_no', label: 'मुकदमा संख्या'),
    'केस संख्या': (key: 'case_no', label: 'मुकदमा संख्या'),
    'कोर्ट का नाम': (key: 'court_name', label: 'न्यायालय'),
    'अगली सुनवाई की तारीख': (key: 'next_date', label: 'तारीख पेशी'),
    'अगली सुनवाई की तिथि': (key: 'next_date', label: 'तारीख पेशी'),
    'पेशी की तिथि': (key: 'next_date', label: 'तारीख पेशी'),
    'पूरा पता': (key: 'address', label: 'पता'),
    'साक्षी का पूरा पता': (
      key: 'person_witness_address',
      label: 'साक्षी का पता',
    ),
    'साक्षी का मोबाइल नं': (
      key: 'witness_phone',
      label: 'साक्षी का मोबाइल नंबर',
    ),
    'गवाह का मोबाइल नं': (key: 'witness_phone', label: 'साक्षी का मोबाइल नंबर'),
    'witness phone': (key: 'witness_phone', label: 'साक्षी का मोबाइल नंबर'),
    'father': (key: 'father_name', label: 'पिता'),
    'full address': (key: 'address', label: 'पता'),
    'witness address': (key: 'person_witness_address', label: 'साक्षी का पता'),
    'respondent name': (key: 'opponent_name', label: 'विपक्षी'),
    'साक्षियों के नाम': (key: 'recipient_name', label: 'साक्षीगण'),
    'गवाहों के नाम': (key: 'recipient_name', label: 'साक्षीगण'),
    'साक्षियों की सूची': (key: 'recipient_name', label: 'साक्षीगण'),
    'गवाहों की सूची': (key: 'recipient_name', label: 'साक्षीगण'),
  };

  static String _key(String s) => FlexiblePasteText.labelKey(s);

  static bool _doubtful(String text) =>
      FlexiblePasteText.isUncertain(text) ||
      RegExp(
        r'(?:^|\s)(?:या|or|शक\s*है)(?:\s|$)',
        caseSensitive: false,
      ).hasMatch(text) ||
      const {
        '-',
        '—',
        '--',
        '---',
        'अज्ञात',
        'नहीं मिला',
        'n/a',
        'null',
        'unknown',
      }.contains(text.trim().toLowerCase());
  static bool _has(Set<String> words, String text) =>
      words.any((word) => _key(word) == _key(text));
  static _Column? _column(String label) {
    final key = _key(label);
    if (_has(_categories, key)) return (key: 'category', label: 'श्रेणी');
    final extra = _extra.entries
        .where((entry) => _key(entry.key) == key)
        .firstOrNull
        ?.value;
    if (extra != null) return extra;
    final builtin = DakOcrParser.typedLabelKey(label);
    return builtin == null ? null : (key: builtin, label: label.trim());
  }

  static String _heading(String value) {
    final type = DakRecord.letterSubjectType(value);
    if (type != null) return value;
    for (final category in DakCategory.values) {
      if (_key(value) == _key(category.name) ||
          _key(value) == _key(category.label)) {
        return category.label;
      }
    }
    return value; // exact operator heading; the typed parser decides category
  }

  /// Only isolated explicit clipboard cells can teach a rule. The returned
  /// values are ephemeral evidence, not persisted learning data.
  static List<({String label, String value})> explicitPairs(String raw) {
    final pairs = <({String label, String value})>[];
    void add(String label, String value) {
      label = label.trim();
      value = value.trim();
      if (label.isEmpty ||
          value.isEmpty ||
          _doubtful(value) ||
          value.contains(RegExp(r'[\r\n]')))
        return;
      pairs.add((label: label, value: value));
    }

    for (final part in FlexiblePasteText.scan(
      raw,
      reviewUnknownTabHeaders: true,
    )) {
      if (part is PasteLine) {
        final line = part.text;
        final tab = line.split('\t');
        final pipe = line.startsWith('|') && line.endsWith('|')
            ? line.substring(1, line.length - 1).split('|')
            : const <String>[];
        if (tab.length == 2) {
          add(tab.first, tab.last);
        } else if (pipe.length == 2) {
          add(pipe.first, pipe.last);
        } else {
          final pair = RegExp(r'^([^:：=\n]{2,48})[:：=]\s*(.+)$')
              .firstMatch(line);
          if (pair != null) add(pair[1]!, pair[2]!);
        }
        continue;
      }
      final table = part as PasteTable;
      final header = table.headers;
      if (header.length == 2 &&
          (_has(_labels, header.first) || _has(_values, header.first)) &&
          _has(_values, header.last)) {
        for (final row in table.rows) {
          if (row.length == 2) add(row.first, row.last);
        }
      } else if (table.rows.length == 1 &&
          table.rows.single.length == header.length) {
        final row = table.rows.single;
        for (var i = 0; i < header.length; i++) {
          add(header[i], row[i]);
        }
      }
    }
    return List.unmodifiable(pairs);
  }

  static bool isKnownColumn(String label) => _column(label) != null ||
      _has(_recordNumberLabels, label) || _has(_contextLabels, label) ||
      _has(const {'कोर्ट संख्या', 'न्यायालय संख्या', 'court number'}, label);

  static List<DakPasteLetter> letters(String raw, DakLearning learning) {
    final result = <DakPasteLetter>[];
    final lines = <_Line>[];
    final unresolved = <String>[];
    final timeline = <String>[];
    var blockDependents = false;
    var pendingWarning = false;
    var explicitRecord = false;
    final seenRecords = <int>{};
    int? previousNumber;
    final recordWarnings = <String>[];
    DakCategory? cachedScope;
    var headingCount = 0;

    void keep(String source) {
      if (source.isEmpty || timeline.lastOrNull != source) timeline.add(source);
    }

    void add(String text, String source) {
      keep(source);
      if (text.isEmpty && lines.lastOrNull?.text.isEmpty == true) return;
      lines.add((text: text, source: source));
      if (text.trim().isNotEmpty && headingCount < 14) {
        headingCount++;
        cachedScope = null;
      }
    }

    void skip(String source) {
      keep(source);
      pendingWarning = true;
      if (source.trim().isNotEmpty && !unresolved.contains(source))
        unresolved.add(source);
    }

    void finish() {
      final read = lines.map((l) => l.text).join('\n');
      // An explicit record number is a stronger boundary than inferred
      // headings. Conflicting titles inside one block remain reviewable.
      final pieces = explicitRecord && read.trim().isNotEmpty
          ? [read.trim()]
          : DakOcrParser.splitLetters(
              read, learning: learning, preserveParagraphs: true,
            );
      var cursor = 0;
      for (final piece in pieces) {
        final start = read.indexOf(piece, cursor);
        final end = start < 0 ? -1 : start + piece.length;
        final parseLines = <_Line>[];
        var offset = 0;
        for (final line in lines) {
          final last = offset + line.text.length;
          if (start >= 0 && last >= start && offset <= end) {
            final a = start > offset ? start - offset : 0;
            final b = end < last ? end - offset : line.text.length;
            final subset = line.text.substring(a, b);
            // A sentence boundary can split one physical source line. Never
            // attach the other letter's text to the chosen draft.
            final source = a == 0 && b == line.text.length
                ? line.source
                : line.source.contains(subset)
                ? subset
                : '';
            parseLines.add((text: subset, source: source));
          }
          offset = last + 1;
        }
        if (start >= 0) cursor = end;
        // Unknown extra data is kept only when the buffer is certainly one
        // record. It never becomes an extracted field or crosses into another row.
        final kept = pieces.length == 1
            ? timeline
            : [for (final line in parseLines) line.source];
        final original = <String>[];
        for (final line in kept) {
          if (line.isNotEmpty && original.lastOrNull == line) continue;
          original.add(line);
        }
        result.add(
          DakPasteLetter(piece, original.join('\n').trim(), parseLines, [
            if (pendingWarning) _skipWarning,
            if (pieces.length == 1 && unresolved.isNotEmpty)
              'स्वतः नहीं भरे गए ${unresolved.length} अंश: ${unresolved.take(8).map((line) => line.length > 150 ? line.substring(0,150) : line).join(' | ')}',
            ...recordWarnings,
          ]),
        );
      }
      if (pieces.isEmpty && (unresolved.isNotEmpty ||
          explicitRecord && timeline.any((entry) => entry.trim().isNotEmpty))) {
        result.add(
          DakPasteLetter('', timeline.join('\n').trim(), const [], [_skipWarning, ...recordWarnings]),
        );
      }
      lines.clear();
      unresolved.clear();
      timeline.clear();
      pendingWarning = false;
      blockDependents = false;
      explicitRecord = false;
      recordWarnings.clear();
      cachedScope = null;
      headingCount = 0;
    }

    void field(_Column column, String value, String source) {
      if (column.key == 'category') {
        if (value.trim().isEmpty || _doubtful(value)) {
          skip(source);
        } else {
          add(_heading(value), source);
        }
        return;
      }
      if (_roles.contains(column.key)) blockDependents = false;
      if (value.trim().isEmpty ||
          _doubtful(value) ||
          value.contains(RegExp(r'[\r\n]'))) {
        if (_roles.contains(column.key)) blockDependents = true;
        // A genuinely empty plural list header is handled by the prose path.
        if (value.trim().isNotEmpty) skip(source);
        return;
      }
      if (blockDependents && _dependent.contains(column.key)) {
        skip(source);
        return;
      }
      add('${column.label}: ${value.trim()}', source);
    }

    DakCategory? scope() {
      if (cachedScope != null && headingCount >= 14) return cachedScope;
      final categories = DakOcrParser.categoriesIn(
        lines.where((line) => line.text.trim().isNotEmpty).take(14).map((line) => line.text).join('\n'),
        learning: learning,
      );
      return cachedScope = categories.isEmpty ? DakCategory.other : categories.singleOrNull;
    }

    _Column? columnFor(String label, DakCategory? category) {
      if (category == DakCategory.highCourt &&
          _has(const {'वाद संख्या', 'वाद क्रमांक', 'वाद नंबर','प्रकरण संख्या','case number','case no','criminal misc no','criminal misc. no.'}, label)) {
        return (key: 'appeal_no', label: 'अपील संख्या');
      }
      final builtin = _column(label);
      if (builtin != null || category == null) return builtin;
      final key = learning.forTypedCategory(category, subject: DakLearning.sourceSubject(
        category, lines.where((line) => line.text.trim().isNotEmpty).take(14).map((line) => line.text).join('\n')),
      )[DakLearning.labelKey(label)];
      return key == null ? null : (key: key, label: label.trim());
    }

    void line(PasteLine part) {
      var value = part.text;
      if (value.trim().isEmpty) {
        add('', part.source);
        return;
      }
      final numbered = value.replaceFirst(RegExp(r'^\s*[0-9०-९]+[.)]\s*'), '');
      final separator = RegExp(r'^([^:：=]{1,70})\s*[:：=]\s*(.*)$')
          .firstMatch(numbered);
      // The pasted register uses "डाक संख्या: N" even for two letters
      // of the same category. Never let names/dates cross this boundary.
      if (separator != null) {
        final label = separator[1]!;
        final data = separator[2]!.trim();
        if (_has(_recordNumberLabels, label) &&
            RegExp(r'^[0-9०-९]{1,6}$').hasMatch(data)) {
          finish();
          explicitRecord = true;
          final number = ParserPersonMatch.ordinal(data);
          if (number != null) {
            if (!seenRecords.add(number)) recordWarnings.add('डाक क्रमांक $number दो बार मिला।');
            if (previousNumber != null && number > previousNumber! + 1) {
              recordWarnings.add('डाक क्रमांक ${previousNumber! + 1} से ${number - 1} तक छूटा है।');
            }
            previousNumber = number;
          }
          keep(part.source);
          return;
        }
        if (_has(_contextLabels, label) ||
            _has(const {'विवरण'}, label) && const {
              DakCategory.highCourt, DakCategory.application1734,
              DakCategory.witnessSummons,
            }.contains(scope())) {
          // These are retained in the original source, not promoted into
          // another role or the single hearing-date column.
          keep(part.source);
          return;
        }
        if (_has(const {'कोर्ट संख्या', 'न्यायालय संख्या', 'court number'}, label)) {
          final last = lines.lastOrNull;
          final court = last == null ? null : RegExp(
            r'^(?:न्यायालय का नाम|न्यायालय|कोर्ट|कोर्ट का नाम|court name|court)\s*[:：]\s*(.+)$',
            caseSensitive: false,
          ).firstMatch(last.text);
          // An adjacent explicitly stated court number belongs to that
          // court only. Retain both original lines as field evidence.
          if (court != null && RegExp(r'^[0-9०-९]{1,4}$').hasMatch(data)) {
            final name = court[1]!.trim();
            if (!RegExp(r'[0-9०-९]').hasMatch(name)) {
              keep(part.source);
              lines[lines.length - 1] = (
                text: 'न्यायालय का नाम: $name-$data',
                source: '${last!.source}\n${part.source}',
              );
            } else {
              keep(part.source);
              if (!RegExp(r'(?:^|[- \t])' + RegExp.escape(data) + r'$').hasMatch(name)) {
                pendingWarning = true;
              }
            }
          } else {
            keep(part.source);
            pendingWarning = true;
          }
          return;
        }
      }
      final column = separator == null
          ? null
          : columnFor(separator[1]!, scope());
      if (separator == null &&
          RegExp(
            r'^(?:माननीय\s*)?(?:न्यायालय|कोर्ट)\s+(?:में|से|द्वारा|के\s+समक्ष)(?:\s|$)|'
            r'^(?:अभियुक्त|आवेदक|साक्षी|जमानतदार)\s+(?:द्वारा|को|ने|से)(?:\s|$)',
          ).hasMatch(numbered)) {
        // Narrative prepositions are not values for the role/court label.
        keep(part.source);
        return;
      }
      final markdownLetterHeading =
          RegExp(r'^\s*#{1,6}\s+').hasMatch(part.source) &&
          RegExp(r'(?:पत्र|ज्ञापन|नोटिस|सम्मन|समन|सूचना|आख्या|आदेश)$')
              .hasMatch(value) &&
          column == null;
      if (!explicitRecord && markdownLetterHeading &&
          lines.any(
            (line) =>
                DakOcrParser.labelledValues(line.text, typed: true).isNotEmpty,
          )) {
        finish();
      }
      final originalFacts = DakOcrParser.labelledValues(numbered, typed: true);
      if (separator != null && column != null && originalFacts.length <= 1) {
        final data = separator[2]!;
        if (data.isEmpty && column.label == 'साक्षीगण') {
          add('साक्षीगण:', part.source);
        } else if (data.isEmpty) {
          // Existing typed parser can recover labelled date/number/court on
          // its next line. Keep this explicit label but no invented value.
          add('${column.label}:', part.source);
        } else {
          field(column, data, part.source);
        }
        return;
      }
      if (value != numbered &&
          originalFacts.isNotEmpty &&
          numbered.startsWith(originalFacts.first.evidence) &&
          DakOcrParser.categoriesIn(numbered, learning: learning).isEmpty)
        value = numbered;
      if (originalFacts.any(
        (fact) =>
            _doubtful(fact.value) ||
            blockDependents && _dependent.contains(fact.key),
      )) {
        // A compact paragraph can include several unrelated facts. Retain
        // each explicit good one and only hide the uncertain role/values.
        final prefix = value.indexOf(originalFacts.first.evidence);
        if (prefix > 0) {
          // Preserve an explicit same-line letter heading without mistaking
          // an unlabelled fragment for an identity.
          final head = value.substring(0, prefix).trim();
          if (DakOcrParser.categoriesIn(head, learning: learning).isNotEmpty) {
            add(head, part.source);
          }
        }
        for (final fact in originalFacts) {
          field((key: fact.key, label: fact.label), fact.value, part.source);
        }
        return;
      }
      if (originalFacts.any((f) => _roles.contains(f.key)))
        blockDependents = false;
      add(value, part.source);
    }

    for (final part in FlexiblePasteText.scan(
      raw,
      knownLabels: [
        for (final rules in learning.rules.values) ...rules.keys,
        for (final rules in learning.typedRules.values) ...rules.keys,
      ],
    )) {
      if (part is PasteLine) {
        line(part);
        continue;
      }
      final table = part as PasteTable;
      final columns = table.headers
          .map((label) => columnFor(label, scope()))
          .toList();
      final latest = lines.lastWhere(
        (line) => line.text.trim().isNotEmpty,
        orElse: () => (text: '', source: ''),
      );
      final surroundingTitle = lines.lastWhere(
        (line) =>
            DakOcrParser.categoriesIn(line.text, learning: learning).length ==
                1 &&
            DakOcrParser.labelledValues(line.text, typed: true).isEmpty,
        orElse: () => (text: '', source: ''),
      );
      final surroundingCategories = DakOcrParser.categoriesIn(
        surroundingTitle.text,
        learning: learning,
      );
      final witnessTitle =
          surroundingCategories.singleOrNull == DakCategory.witnessSummons;
      final witnessSection = _has(_witnessHeadings, latest.text);
      final witnessOnlyLayout = columns.whereType<_Column>().every(
        (column) => _witnessComponents.contains(column.key),
      );
      final explicitlyWitness =
          witnessTitle &&
          (witnessSection ||
              latest == surroundingTitle ||
              columns.any(
                (c) => const {
                  'person_witness_address',
                  'witness_phone',
                }.contains(c?.key),
              ));
      if (explicitlyWitness && witnessOnlyLayout) {
        for (var i = 0; i < columns.length; i++) {
          if (_has(_genericNames, table.headers[i])) {
            columns[i] = (key: 'recipient_name', label: 'साक्षी');
          }
        }
      }
      final first = table.headers.firstOrNull ?? '';
      final second = table.headers.length > 1 ? table.headers[1] : '';
      final genericPairs =
          columns.length == 2 &&
          (_has(_labels, first) || _has(_values, first)) &&
          _has(_values, second);
      final headerIsPair =
          columns.length == 2 && columns.first != null && columns.last == null &&
          ![...learning.rules.values, ...learning.typedRules.values].any(
              (rules) => rules.containsKey(DakLearning.labelKey(second)));
      if (genericPairs || headerIsPair) {
        final tableLines = table.source.split('\n');
        for (final header in tableLines.take(
          tableLines.length - table.rows.length,
        )) {
          keep(header);
        }
        if (headerIsPair)
          field(columns.first!, second, table.source.split('\n').first);
        for (var i = 0; i < table.rows.length; i++) {
          final row = table.rows[i];
          final source = table.rowSources[i];
          if (row.length != 2) {
            skip(source);
            continue;
          }
          final column = columnFor(row[0], scope());
          if (column == null) {
            skip(source);
            continue;
          }
          field(column, row[1], source);
        }
        continue;
      }

      final matched = columns.whereType<_Column>().toList();
      if (matched.isEmpty || table.rows.isEmpty) {
        skip(table.source);
        continue;
      }
      final title = surroundingTitle;
      final titleIsStandalone = surroundingCategories.length == 1;
      if (table.headers.any((h) => _has(_genericNames, h)) &&
          matched.every((c) => _witnessComponents.contains(c.key))) {
        skip(table.source); // a generic personal grid has no supported role
        continue;
      }
      if (witnessTitle &&
          matched.any((c) => DakOcrParser.isPlaintiffLabel(c.label)) &&
          matched.every(
            (c) =>
                DakOcrParser.isPlaintiffLabel(c.label) ||
                _witnessComponents.contains(c.key),
          )) {
        skip(
          table.source,
        ); // an explicit plaintiff-only grid is not a witness list
        continue;
      }
      final groupedWitnessTable =
          table.rows.length > 1 &&
          witnessTitle &&
          matched.any((c) => c.key == 'recipient_name') &&
          matched.every(
            (c) =>
                c.key == 'recipient_name' || _witnessComponents.contains(c.key),
          ) &&
          matched.map((c) => c.key).toSet().length == matched.length;
      if (groupedWitnessTable) {
        final people = <_Line>[];
        final names = <String, List<(String, String)>>{};
        var ambiguous = false;
        for (var i = 0; i < table.rows.length; i++) {
          final row = table.rows[i];
          final source = table.rowSources[i];
          if (row.length != columns.length) {
            skip(source);
            continue;
          }
          final details = <String, String>{
            for (var j = 0; j < columns.length; j++)
              if (columns[j] != null &&
                  !_doubtful(row[j]) &&
                  !row[j].contains(RegExp(r'[\r\n]')))
                columns[j]!.key: row[j].trim(),
          };
          final name = details['recipient_name'] ?? '';
          final base = DakPersonIdentity.namesOnly(name);
          if (base.isEmpty) {
            skip(source);
            continue;
          }
          var relative = details['father_name'] ?? '';
          if (relative.isEmpty) {
            final index = columns.indexWhere(
              (c) => c?.key == 'person_relative',
            );
            final child = details['person_relative'] ?? '';
            if (index >= 0 && child.isNotEmpty) {
              relative = '${columns[index]!.label.split(' ').first} $child';
            }
          }
          final address =
              details['person_witness_address'] ?? details['address'] ?? '';
          final known = names.putIfAbsent(_key(base), () => []);
          final components = (_key(relative), _key(address));
          // Same-name witnesses are real: distinguish them only if the
          // source supplies a different comparable relative or address.
          if (known.any(
            (candidate) =>
                !(candidate.$1.isNotEmpty &&
                    components.$1.isNotEmpty &&
                    candidate.$1 != components.$1) &&
                !(candidate.$2.isNotEmpty &&
                    components.$2.isNotEmpty &&
                    candidate.$2 != components.$2),
          )) {
            ambiguous = true;
            break;
          }
          known.add(components);
          final text = DakPersonIdentity.combine(
            name,
            relative: relative,
            address: address,
          );
          people.add((text: '${people.length + 1}. $text', source: source));
          if ((details['witness_phone'] ?? '').isNotEmpty)
            pendingWarning = true;
        }
        if (ambiguous || people.length > DakPersonIdentity.maxPeople) {
          skip(table.source);
        } else if (people.isNotEmpty) {
          add('साक्षीगण:', table.source.split('\n').first);
          for (final person in people) {
            add(person.text, person.source);
          }
        }
        continue;
      }

      if (table.rows.length > 1) {
        // A record-shaped spreadsheet is not a person list. Recognize each
        // row independently; never copy a preceding row's facts.
        if (titleIsStandalone &&
            lines.where((l) => l.text.trim().isNotEmpty).length == 1) {
          lines.clear();
          timeline.clear();
          headingCount = 0;
          cachedScope = null;
        } else {
          finish();
        }
      }
      for (var i = 0; i < table.rows.length; i++) {
        final row = table.rows[i];
        final source = table.rowSources[i];
        final categoryColumn = columns.indexWhere(
          (column) => column?.key == 'category',
        );
        final rowCategory = categoryColumn >= 0 && categoryColumn < row.length
            ? DakOcrParser.categoriesIn(
                _heading(row[categoryColumn]),
                learning: learning,
              ).singleOrNull
            : null;
        final rowColumns = [
          for (var index = 0; index < columns.length; index++)
            _column(table.headers[index]) ??
                (rowCategory == null
                    ? columns[index]
                    : columnFor(table.headers[index], rowCategory)),
        ];
        final explicitColumnKeys = {
          for (final heading in table.headers)
            if (_column(heading) case final builtin?) builtin.key,
        };
        for (var j = 0; j < rowColumns.length; j++) {
          if (_column(table.headers[j]) == null &&
              explicitColumnKeys.contains(rowColumns[j]?.key))
            rowColumns[j] = null;
        }
        final rowMatched = rowColumns.whereType<_Column>().toList();
        final rowQuote = '${table.source.split('\n').first}\n$source';
        if (row.length != rowColumns.length ||
            rowMatched.map((c) => c.key).toSet().length != rowMatched.length) {
          skip(rowQuote);
        } else {
          final hasExplicitCategory = rowMatched.any(
            (c) => c.key == 'category',
          );
          if (table.rows.length > 1 &&
              !hasExplicitCategory &&
              titleIsStandalone) {
            add(title.text, title.source);
          }
          final roleIndexes = [
            for (var c = 0; c < rowColumns.length; c++)
              if (_roles.contains(rowColumns[c]?.key)) c,
          ];
          String? owner(_Column column) => switch (column.key) {
            'person_accused_address' => 'accused_name',
            'person_surety_address' => 'surety_name',
            'person_witness_address' || 'witness_phone' => 'recipient_name',
            'opponent_address' => 'opponent_name',
            'address'
                when _key(column.label).startsWith(_key('आवेदक')) ||
                    _key(column.label).startsWith(_key('प्रार्थी')) =>
              'applicant_name',
            _ =>
              roleIndexes.length == 1
                  ? rowColumns[roleIndexes.single]!.key
                  : null,
          };
          for (var j = 0; j < rowColumns.length; j++) {
            if (rowColumns[j]?.key == 'category')
              field(rowColumns[j]!, row[j], rowQuote);
          }
          final used = <int>{};
          for (final j in roleIndexes) {
            final role = rowColumns[j]!;
            field(role, row[j], rowQuote);
            for (var k = 0; k < rowColumns.length; k++) {
              final component = rowColumns[k];
              if (component != null &&
                  _dependent.contains(component.key) &&
                  owner(component) == role.key) {
                used.add(k);
                field(component, row[k], rowQuote);
              }
            }
          }
          for (var j = 0; j < rowColumns.length; j++) {
            final column = rowColumns[j];
            if (column == null) {
              if (!_has(_ignore, table.headers[j]) && row[j].trim().isNotEmpty)
                skip(rowQuote);
            } else if (_dependent.contains(column.key)) {
              if (!used.contains(j) && row[j].trim().isNotEmpty) skip(rowQuote);
            } else if (column.key != 'category' &&
                !_roles.contains(column.key)) {
              field(column, row[j], rowQuote);
            }
          }
        }
        if (table.rows.length > 1) finish();
      }
    }
    finish();
    return List.unmodifiable(result);
  }
}
