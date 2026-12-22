import 'smart_parser_core.dart';
import 'universal_parser_labels.dart';

/// A local, loss-preserving reader for text copied from chats or spreadsheets.
/// It identifies structure only; callers decide which fields may be filled.
sealed class PastePart {
  const PastePart(this.source);

  /// Original text, before removing markup or separating cells.
  final String source;
}

final class PasteLine extends PastePart {
  const PasteLine(super.source, this.text);

  final String text;
}

final class PasteTable extends PastePart {
  PasteTable(
    super.source,
    List<String> headers,
    Iterable<List<String>> rows,
    Iterable<String> rowSources,
  ) : headers = List.unmodifiable(headers),
      rows = List.unmodifiable(rows.map(List<String>.unmodifiable)),
      rowSources = List.unmodifiable(rowSources);

  final List<String> headers;
  final List<List<String>> rows;
  final List<String> rowSources;
}

abstract final class FlexiblePasteText {
  static final _visibilityMarks = RegExp(
    r'[\u061C\u200B\u200E\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
  );
  static final _listMarker = RegExp(r'^\s*(?:[-*+]|[•◦▪‣])\s+');
  static final _headingMarker = RegExp(r'^\s*#{1,6}\s+');
  static final _quoteMarker = RegExp(r'^\s*>\s+');
  static final _emphasis = RegExp(r'(\*\*|__)(\S.*?)\1');
  static final _lineBreakTag = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final _fence = RegExp(r'^\s*(?:`{3,}|~{3,})(?:[a-zA-Z0-9_-]+)?\s*$');
  static final _tableAlignment = RegExp(r'^:?-{3,}:?$');
  static final _uncertainty = RegExp(
    r'अथवा|अस्पष्ट|अपठनीय|संदिग्ध|सम्भवतः|संभवतः|शायद|'
    r'\b(?:possibly|illegible|unclear|unreadable|ambiguous|maybe)\b|[?？]',
    caseSensitive: false,
  );
  static final _labelSeparators = RegExp(r'''[\s!|:：.।॥०॰()\[\]{}*_–—/#-]''');

  /// Canonical dictionary key for a label only. Never apply to field values.
  static String labelKey(String label) =>
      _visible(label).toLowerCase().replaceAll(_labelSeparators, '');

  /// Explicit indications of doubt, rather than a guess about correctness.
  static bool isUncertain(String value) => _uncertainty.hasMatch(value);

  static String _visible(String input) => input
      .replaceAll(_visibilityMarks, '')
      .replaceAll('\u00a0', ' ')
      .replaceAll('\u202f', ' ');

  static String _withoutEmphasis(String text) =>
      text.replaceAllMapped(_emphasis, (match) => match[2]!);

  static String _cellText(String text) =>
      _withoutEmphasis(text.replaceAll(_lineBreakTag, ' ')).trim();

  /// [knownLabels] may contain explicitly learned, scoped aliases.
  /// [reviewUnknownTabHeaders] exposes an unfamiliar tab grid for a user
  /// teaching screen. Do not enable it when autofilling a record.
  static List<PastePart> scan(
    String raw, {
    Iterable<String> knownLabels = const [],
    bool reviewUnknownTabHeaders = false,
  }) {
    final lines = raw.split(RegExp(r'\r\n|\n|\r'));
    final headers = {..._knownHeadings, ...knownLabels.map(labelKey)}
      ..remove('');
    final result = <PastePart>[];
    var index = 0;
    while (index < lines.length) {
      final source = lines[index];
      final cleaned = _visible(source).replaceFirst(_quoteMarker, '');
      if (_fence.hasMatch(cleaned)) {
        index++;
        continue;
      }
      final table = _readTable(lines, index, headers, reviewUnknownTabHeaders);
      if (table != null) {
        result.add(table.$1);
        index = table.$2;
        continue;
      }
      final line = _withoutEmphasis(
        cleaned.replaceFirst(_listMarker, '').replaceFirst(_headingMarker, ''),
      ).trim();
      // Some PDF/WhatsApp clipboard formats put a scalar heading and its
      // value on successive lines. Require an exact, typed scalar; never
      // join a person's name, a generic heading, or a free-text description.
      if (index + 1 < lines.length) {
        final label = line.replaceFirst(RegExp(r'[:：=]\s*$'), '').trim();
        final key = _verticalScalar(label);
        final following = _visible(lines[index + 1]).trim();
        if (key != null && _validVertical(key, following)) {
          result.add(PasteLine('$source\n${lines[index + 1]}', '$label: $following'));
          index += 2;
          continue;
        }
      }
      // Retain blank lines: they are useful role/block boundaries.
      result.add(PasteLine(source, line));
      index++;
    }
    return List.unmodifiable(result);
  }

  static String? _verticalScalar(String label) {
    final key = SmartParserCore.tableField(label) ??
        UniversalParserLabels.commonFields[SmartParserCore.label(label)];
    return const {'crime_no', 'case_no', 'appeal_no', 'next_date', 'sections'}
        .contains(key) ? key : null;
  }

  static bool _validVertical(String key, String raw) {
    if (raw.isEmpty || raw.length > 120 || isUncertain(raw)) return false;
    if (key == 'next_date') return SmartParserCore.date(raw, shortYear: true) != null;
    if (key == 'sections') {
      return RegExp(r'^[0-9०-९０-９][0-9०-९０-९A-Za-z(), ./&-]*(?:आईपीसी|बीएनएस|सीआरपीसी|बीएनएसएस)?$', caseSensitive: false)
          .hasMatch(raw);
    }
    return SmartParserCore.caseNumber(raw) != null;
  }

  static (PasteTable, int)? _readTable(
    List<String> lines,
    int start,
    Set<String> knownHeaders,
    bool reviewUnknownTabHeaders,
  ) {
    final first = _visible(lines[start]).replaceFirst(_quoteMarker, '');
    final trimmed = first.trim();
    final delimiter = first.contains('\t')
        ? '\t'
        : trimmed.contains('|')
        ? '|'
        : trimmed.contains(';')
        ? ';'
        : trimmed.contains(',')
        ? ','
        : null;
    if (delimiter == null) return null;
    final header = _cells(first, delimiter);
    if (header == null || header.length < 2) return null;
    if (header.where((cell) => cell.isNotEmpty).length < 2) return null;

    var index = start + 1;
    var markedMarkdown = false;
    if (delimiter == '|' && index < lines.length) {
      final alignment = _cells(
        _visible(lines[index]).replaceFirst(_quoteMarker, ''),
        delimiter,
      );
      if (alignment != null &&
          alignment.length == header.length &&
          alignment.every(_tableAlignment.hasMatch)) {
        markedMarkdown = true;
        index++;
      }
    }
    // A prose line with commas or a pipe is not enough to infer a table.
    if (!markedMarkdown &&
        !(reviewUnknownTabHeaders && delimiter == '\t') &&
        !_looksLikeHeader(header, knownHeaders)) {
      return null;
    }

    final rows = <List<String>>[];
    while (index < lines.length) {
      final row = _cells(
        _visible(lines[index]).replaceFirst(_quoteMarker, ''),
        delimiter,
      );
      if (row == null || row.length != header.length) break;
      if (row.every((cell) => cell.isEmpty)) break;
      if (row.every(_tableAlignment.hasMatch) ||
          _looksLikeHeader(row, knownHeaders)) {
        break;
      }
      rows.add(row);
      index++;
    }
    if (rows.isEmpty) return null;
    return (
      PasteTable(
        lines.sublist(start, index).join('\n'),
        header,
        rows,
        lines.sublist(index - rows.length, index),
      ),
      index,
    );
  }

  // Header detection is only for clipboard grids without an alignment line.
  // Require multiple recognized headings to avoid splitting ordinary prose.
  static bool _looksLikeHeader(List<String> row, Set<String> headers) =>
      row.where((cell) => headers.contains(labelKey(cell))).length >= 2;

  static final _knownHeadings = <String>{
    ...UniversalParserLabels.commonFields.keys.map(labelKey),
    ...UniversalParserLabels.caseFields.keys.map(labelKey),
    ...UniversalParserLabels.dakFields.keys.map(labelKey),
    for (final label in [
      'क्र सं',
      'क्र०सं०',
      'क्रम',
      'क्रमांक',
      'क्रम संख्या',
      's no',
      'sr no',
      'serial',
      'number',
      'नाम',
      'नाम व पद',
      'नाम एवं पद',
      'पूरा नाम',
      'name',
      'full name',
      'पिता',
      'पति',
      'पिता का नाम',
      'पति का नाम',
      'पिता/पति का नाम',
      'father name',
      'father',
      'husband',
      'relative name',
      'relationship',
      'पता',
      'पूरा पता',
      'निवासी',
      'address',
      'उम्र',
      'आयु',
      'उम्र वर्ष',
      'age',
      'पद',
      'designation',
      'rank',
      'भूमिका',
      'प्रकार',
      'भूमिका / प्रकार',
      'role',
      'type',
      'मोबाइल',
      'मोबाइल नंबर',
      'मोबाइल संख्या',
      'mobile',
      'mobile no',
      'फोन',
      'phone',
      'phone number',
      'pno',
      'pno नंबर',
      'pno संख्या',
      'पीएनओ',
      'पीएनओ नंबर',
      'बैज नंबर',
      'badge no',
      'साक्षी',
      'गवाह',
      'अभियुक्त',
      'आवेदक',
      'जमानतदार',
      'वादी',
      'विपक्षी',
      'विपक्षीगण',
      'विवरण',
      'प्रविष्टि',
      'कॉलम',
      'फील्ड',
      'मान',
      'value',
      'प्राप्त जानकारी',
      'जानकारी',
      'field',
      'label',
      'detail',
      'details',
      'न्यायालय',
      'कोर्ट',
      'court',
      'मुकदमा संख्या',
      'case no',
      'case number',
      'अपराध संख्या',
      'मु०अ०सं०',
      'fir no',
      'fir number',
      'धारा',
      'sections',
      'थाना',
      'जनपद',
      'जिला',
      'police station',
      'district',
      'तारीख पेशी',
      'पेशी दिनांक',
      'hearing date',
      'श्रेणी',
      'डाक श्रेणी',
      'category',
      'उम्र (वर्ष)',
      'नाम / पद',
      'साक्षी का नाम',
      'गवाह का नाम',
      'अभियुक्त का नाम',
      'आवेदक का नाम',
      'जमानतदार का नाम',
    ])
      labelKey(label),
  };

  static List<String>? _cells(String line, String delimiter) {
    if (!line.contains(delimiter)) return null;
    if (delimiter == '|') {
      var text = line.trim();
      if (text.startsWith('|')) text = text.substring(1);
      if (text.endsWith('|') && !text.endsWith(r'\|')) {
        text = text.substring(0, text.length - 1);
      }
      return text
          .split(RegExp(r'(?<!\\)\|'))
          .map((value) => _cellText(value.replaceAll(r'\|', '|')))
          .toList();
    }
    // Excel often preserves interior empty TSV columns and CSV quotes. Never
    // shift columns on inconsistent rows or repair an unmatched quote.
    final cells = <String>[];
    final field = StringBuffer();
    var quoted = false;
    var closedQuote = false;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (quoted) {
        if (c == '"' && i + 1 < line.length && line[i + 1] == '"') {
          field.write('"');
          i++;
        } else if (c == '"') {
          quoted = false;
          closedQuote = true;
        } else {
          field.write(c);
        }
      } else if (c == delimiter) {
        cells.add(_cellText(field.toString()));
        field.clear();
        closedQuote = false;
      } else if (closedQuote) {
        if (c != ' ') return null;
      } else if (c == '"' && field.toString().trim().isEmpty) {
        field.clear();
        quoted = true;
      } else {
        field.write(c);
      }
    }
    if (quoted) return null;
    cells.add(_cellText(field.toString()));
    return cells;
  }
}
