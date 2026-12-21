import '../utils/smart_parser_core.dart';

/// Local, fail-closed parser for a single user-opened eCourts result.
/// No network, OCR, AI, or database writes are performed here.
class CnrCaseImport {
  CnrCaseImport._(this.fields, this.accused, this.stage, this.source,
      {Set<String> blocked = const {}, this.disposedOrUnclear = false})
      : _blocked = Set.unmodifiable(blocked);

  final Set<String> _blocked;
  final bool disposedOrUnclear;


  /// Fixed local diagnostic label, never page content.
  final String source;
  static const optionalFields = [
    'registration_date', 'next_date', 'crime_no', 'year', 'thana',
    'court', 'sections', 'parties',
  ];
  List<String> get missingFields =>
      optionalFields.where((key) => !fields.containsKey(key)).toList(growable: false);

  static String nameKey(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final Map<String, String> fields;
  final List<String> accused;
  final String stage;

  static String? normalizeCnr(String value) {
    return SmartParserCore.cnr(value);
  }

  static bool officialUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && uri.scheme == 'https' &&
        uri.host == 'services.ecourts.gov.in' &&
        uri.userInfo.isEmpty && uri.port == 443;
  }

  /// An existing or manually edited date is never selected by default.
  static bool selectDateByDefault({
    required DateTime? current,
    required bool existingOrRestored,
    required bool manuallyEdited,
  }) => current == null && !existingOrRestored && !manuallyEdited;

  static DateTime? parseDate(String input) => SmartParserCore.date(input);

  static String _ymd(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String _clean(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _key(String value) => _clean(value).toLowerCase();

  static bool _usable(String value, {int max = 300}) =>
      value.isNotEmpty && value.length <= max &&
      !const {'null', 'nil', 'n/a', 'na', 'not available', '-', '--'}.contains(_key(value));

  // Only these six sections contain importable data. Other headings are
  // boundaries, not result identities; courts can render several history or
  // order tables, sometimes with identical headings.
  static const _importHeadings = {
    'case details', 'case status', 'petitioner and advocate',
    'respondent and advocate', 'acts', 'fir details',
  };

  static const _otherHeadings = {
    'case history', 'orders', 'order(s)', 'judgment', 'judgments',
    'judgement', 'judgements', 'transfer details', 'case transfer details',
    'interim orders', 'final orders', 'case transfer', 'process details',
    'ia details', 'history of case hearing', 'case history details',
    'order details', 'orders/judgments', 'orders / judgments',
    'orders/judgements', 'orders / judgements', 'interlocutory applications',
    'processes', 'process', 'process status', 'process history', 'processes details',
    'summons', 'notices', 'applications', 'interim applications', 'case proceedings',
    'proceedings', 'case orders', 'case transfer history', 'documents',
    ..._relatedHeadings,
  };

  static const _relatedHeadings = {
    'connected cases', 'connected case details', 'linked cases',
    'related cases', 'related case details', 'tagged cases',
  };

  static bool _isParty(String? heading) => heading == 'petitioner and advocate' ||
      heading == 'respondent and advocate';

  static List<String> get domHeadings =>
      <String>{..._importHeadings, ..._otherHeadings}.toList(growable: false);

  static String _labelKey(String value) =>
      _key(value).replaceFirst(RegExp(r'\s*:$'), '').trim();

  static bool _sameTokens(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }

  static const _fieldLabels = {
    'case type', 'filing number', 'filing date', 'registration number',
    'registration date', 'cnr number', 'first hearing date',
    'next hearing date', 'case stage', 'court number and judge',
    'police station', 'fir number', 'year', 'decision date',
    'nature of disposal', 'case status', 'disposal date',
  };

  /// Recognize a complete known label, including a colon or up to four
  /// wrapped fragments. Never accept a fuzzy/prefix match to a field name.
  static ({String name, int end, String? value})? _labelAt(
      List<String> section, int start) {
    var combined = '';
    for (var i = start; i < section.length && i < start + 4; i++) {
      combined = _clean('$combined ${section[i]}');
      final colon = combined.indexOf(':');
      final label = _key(colon < 0 ? combined : combined.substring(0, colon));
      if (_fieldLabels.contains(label)) {
        final inline = colon < 0 ? '' : combined.substring(colon + 1).trim();
        final end = colon < 0 && i + 1 < section.length &&
            section[i + 1] == ':' ? i + 1 : i;
        return (name: label, end: end, value: inline.isEmpty ? null : inline);
      }
      if (colon >= 0) break;
    }
    return null;
  }

  /// Read only the requested label from its own section. A missing cell
  /// followed by another recognized label is not that label's value.
  static Map<String, String> _fieldValues(List<String>? section, String label) {
    final values = <String, String>{};
    if (section == null) return values;
    for (var i = 0; i < section.length; i++) {
      final match = _labelAt(section, i);
      if (match == null) continue;
      i = match.end;
      if (match.name != label) continue;
      final value = match.value ??
          (i + 1 < section.length && _labelAt(section, i + 1) == null
              ? section[i + 1] : '');
      if (_usable(value)) {
        values.putIfAbsent(_canonicalField(label, value), () => value);
      }
    }
    return values;
  }

  static String _field(List<String>? section, String label) {
    final values = _fieldValues(section, label);
    return values.length == 1 ? values.values.single : '';
  }

  static String _canonicalField(String label, String value) {
    if (label.endsWith('date')) {
      final date = parseDate(value);
      if (date != null) return _ymd(date);
    }
    if (label == 'cnr number') {
      return _cnrValue(value) ?? _key(value);
    }
    if (label == 'registration number' || label == 'filing number' ||
        label == 'fir number' || label == 'year') {
      final number = SmartParserCore.canonicalNumber(value);
      if (number != null) return number;
    }
    if (label == 'court number and judge') {
      return _key(value).replaceAll(RegExp(r'\s*-\s*'), '-');
    }
    return _key(value);
  }

  static String? _cnrValue(String value) {
    final decorated = SmartParserCore.digits(value).replaceFirst(
      RegExp(r'\s*\(note\b[^)]*\)\s*$', caseSensitive: false), '',
    );
    return normalizeCnr(decorated);
  }

  static List<String> _names(List<String>? section) {
    final unique = <String, String>{};
    for (final token in section ?? const <String>[]) {
      final name = RegExp(r'^[0-9०-९]+\s*[.)]\s*(.+)$').firstMatch(token)?.group(1)?.trim();
      if (name == null || !_usable(name, max: 200) ||
          _key(name).startsWith('advocate')) continue;
      final clean = name.split(RegExp(r'\s+Advocate\s*[-:]', caseSensitive: false)).first.trim();
      if (_usable(clean, max: 200)) unique.putIfAbsent(nameKey(clean), () => clean);
    }
    return unique.length <= 100 ? unique.values.toList() : <String>[];
  }

  static String _actName(String value) {
    switch (_key(value)) {
      case 'indian penal code':
      case 'ipc':
        return 'IPC';
      case 'bharatiya nyaya sanhita':
      case 'bharatiya nyaya sanhita, 2023':
      case 'bns':
        return 'BNS';
      default:
        return _clean(value);
    }
  }

  // Deduplicate simple section numbers within the same statute only.
  // Preserve nonstandard expressions intact rather than inventing a mapping.
  static List<String> _actPairs(List<String>? section) {
    final tokens = section ?? const <String>[];
    final start = tokens.indexWhere((s) => _key(s) == 'under act(s)');
    if (start < 0 || start + 1 >= tokens.length ||
        _key(tokens[start + 1]) != 'under section(s)') return [];
    final groups = <String, Map<String, String>>{};
    final labels = <String, String>{};
    if ((tokens.length - start - 2).isOdd) return [];
    for (var i = start + 2; i + 1 < tokens.length; i += 2) {
      final act = tokens[i], numbers = tokens[i + 1];
      if (_key(act) == 'under act(s)' && _key(numbers) == 'under section(s)') continue;
      if (!_usable(act, max: 150) || !_usable(numbers, max: 150) ||
          !RegExp(r'[a-zA-Z]').hasMatch(act) || !RegExp(r'^\s*\d').hasMatch(numbers)) return [];
      final label = _actName(act), key = _key(label);
      labels.putIfAbsent(key, () => label);
      final values = groups.putIfAbsent(key, () => <String, String>{});
      final parts = numbers.split(RegExp(r'[,;]')).map(_clean).toList();
      final simple = parts.every((s) =>
          RegExp(r'^\d+[A-Za-z]*(?:\s*\([0-9A-Za-z]+\))*$').hasMatch(s));
      for (final value in simple ? parts : [_clean(numbers)]) {
        final normalized = simple ? value.replaceAll(RegExp(r'\s+'), '') : value;
        values.putIfAbsent(_key(normalized), () => normalized);
      }
    }
    if (groups.length > 20) return [];
    return [
      for (final entry in groups.entries)
        if (entry.value.isNotEmpty)
          '${labels[entry.key]} ${entry.value.values.join(',')}',
    ];
  }

  static Never _conflict(String heading) => throw FormatException(
      'एक से अधिक परिणाम या अलग जानकारी वाला अनुभाग: $heading।');

  static bool _sameSet(List<String> a, List<String> b) {
    final first = a.map(_key).toSet(), second = b.map(_key).toSet();
    return first.length == second.length && first.containsAll(second);
  }

  // Repeated sections may differ in formatting, unused labels and
  // available fields. Never silently overwrite contradictory source values.
  static void _addSection(Map<String, List<String>> sections,
      String heading, List<String> content) {
    if (!_importHeadings.contains(heading) || content.isEmpty) return;
    final previous = sections[heading];
    if (previous == null) {
      sections[heading] = List.of(content);
      return;
    }
    if (_sameTokens(previous, content)) return;
    if (heading == 'petitioner and advocate' || heading == 'respondent and advocate') {
      if (_sameSet(_names(previous), _names(content)) && _names(previous).isNotEmpty) return;
      _conflict(heading);
    }
    if (heading == 'acts') {
      if (_sameSet(_actPairs(previous), _actPairs(content)) && _actPairs(previous).isNotEmpty) return;
      _conflict(heading);
    }
    final labels = switch (heading) {
      'case details' => const ['case type', 'filing number', 'filing date',
        'registration number', 'registration date', 'cnr number'],
      'case status' => const ['first hearing date', 'next hearing date',
        'case stage', 'court number and judge', 'decision date', 'disposal date',
        'nature of disposal', 'case status'],
      'fir details' => const ['police station', 'fir number', 'year'],
      _ => const <String>[],
    };
    if (heading == 'case details') {
      for (final label in ['cnr number', 'registration number']) {
        final a = _field(previous, label), b = _field(content, label);
        if (a.isEmpty || b.isEmpty ||
            _canonicalField(label, a) != _canonicalField(label, b)) _conflict(heading);
      }
    }
    var shared = false, aCount = 0, bCount = 0;
    for (final label in labels) {
      final a = _fieldValues(previous, label).keys.toSet();
      final b = _fieldValues(content, label).keys.toSet();
      if (a.isNotEmpty) aCount++;
      if (b.isNotEmpty) bCount++;
      if (a.isNotEmpty && b.isNotEmpty) {
        if (a.length != b.length || !a.containsAll(b)) _conflict(heading);
        shared = true;
      }
    }
    // Fragments with no usable values are harmless. Keep the original
    // tokens for ambiguous optional values, rather than choosing a winner.
    if (bCount == 0) return;
    if (aCount > 0 && !shared) _conflict(heading);
    sections[heading] = [...previous, ...content];
  }

  static String _validate(String requestedCnr, String text) {
    final expected = normalizeCnr(requestedCnr);
    if (expected == null || text.length > 250000) {
      throw const FormatException('अमान्य CNR या बहुत बड़ा परिणाम।');
    }
    // Other case numbers under a separately labelled related/connected-cases
    // table do not belong to the primary result. Keep all other visible
    // identities fail-closed, including unreconciled repeated primary results.
    var inRelated = false;
    final primary = <String>[];
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final cells = line.split('\t').map(_clean).where((value) => value.isNotEmpty).toList();
      final heading = cells.length == 1 ? _labelKey(cells.single) : '';
      if (_relatedHeadings.contains(heading)) {
        inRelated = true;
      } else if (_importHeadings.contains(heading) || _otherHeadings.contains(heading)) {
        inRelated = false;
      }
      if (!inRelated) primary.add(line);
    }
    final scopedText = primary.join('\n');
    final cnrLabels = RegExp(r'\bCNR\s+Number\s*:?\s*([A-Za-z0-9]{16})\b',
        caseSensitive: false);
    for (final match in cnrLabels.allMatches(SmartParserCore.digits(scopedText))) {
      if (normalizeCnr(match[1]!) != expected) {
        throw const FormatException('खोले गए केस का CNR दर्ज CNR से मेल नहीं खाता।');
      }
    }
    final registrations = RegExp(r'\bRegistration\s+Number\s*:?\s*([0-9०-९]{1,12}\s*/\s*[0-9०-९]{4})(?![0-9०-९])',
        caseSensitive: false);
    if (registrations.allMatches(scopedText)
        .map((m) => _canonicalField('registration number', m[1]!)).toSet().length > 1) {
      _conflict('case details');
    }
    return expected;
  }

  /// Preserve every empty labelled field within its own row. Without this
  /// marker, flattening a four-cell row can promote the next row's text.
  static void _protectBlankCells(List<String> cells) {
    for (var i = 0; i < cells.length; i++) {
      final label = _labelAt(cells, i);
      if (label == null) continue;
      i = label.end;
      if (label.value != null) continue;
      final next = i + 1;
      if (next == cells.length) {
        cells.add('-');
      } else if (cells[next].isEmpty) {
        cells[next] = '-';
      }
    }
  }

  /// Null means unsupported DOM structure, not an identity failure.
  /// FormatException must never be bypassed by text fallback.
  static CnrCaseImport? parseDom(List<dynamic> blocks, String requestedCnr,
      {required String visibleText}) {
    final expected = _validate(requestedCnr, visibleText);
    if (blocks.length > 300) throw const FormatException('परिणाम बहुत बड़ा है।');
    final sections = <String, List<String>>{};
    var size = 0;
    for (final block in blocks) {
      if (block is! Map || block['heading'] is! String || block['rows'] is! List) return null;
      final heading = _labelKey(block['heading'] as String);
      if (!_importHeadings.contains(heading)) continue;
      final tokens = <String>[];
      final parties = _isParty(heading) ? _CnrPartyRows(heading) : null;
      for (final row in block['rows'] as List) {
        if (row is! List || row.length > 100) return null;
        final cells = <String>[];
        for (final cell in row) {
          if (cell is! String) return null;
          size += cell.length;
          if (size > 250000) throw const FormatException('परिणाम बहुत बड़ा है।');
          cells.add(parties == null ? _clean(cell) : cell.trim());
        }
        if (parties != null) {
          tokens.addAll(parties.read(cells));
        } else {
          if (heading == 'case details' || heading == 'case status' || heading == 'fir details') {
            _protectBlankCells(cells);
          }
          tokens.addAll(cells.where((s) => s.isNotEmpty));
        }
      }
      _addSection(sections, heading, tokens);
    }
    final details = sections['case details'];
    if (details == null) return null;
    bool hasLabel(String label) {
      for (var i = 0; i < details.length; i++) {
        if (_labelAt(details, i)?.name == label) return true;
      }
      return false;
    }
    if (hasLabel('cnr number')) {
      final value = _field(details, 'cnr number');
      if (value.isEmpty || _canonicalField('cnr number', value) != expected) {
        throw const FormatException('खोले गए केस का CNR स्पष्ट नहीं है या मेल नहीं खाता।');
      }
    }
    if (hasLabel('registration number') && _field(details, 'registration number').isEmpty) {
      throw const FormatException('पंजीकरण संख्या स्पष्ट नहीं है।');
    }
    if (!hasLabel('cnr number') || !hasLabel('registration number')) return null;
    return _build(sections, expected, 'DOM');
  }

  /// Text fallback preserves row boundaries: Case Status plus a value
  /// on the same row is a field, not an independent result heading.
  static CnrCaseImport parse(String text, String requestedCnr) {
    final expected = _validate(requestedCnr, text);
    final lines = text.split(RegExp(r'[\r\n]+'))
        .where((s) => s.trim().isNotEmpty).toList();
    final sections = <String, List<String>>{};
    String? activeHeading;
    _CnrPartyRows? parties;
    var current = <String>[];
    void finishSection() {
      final heading = activeHeading;
      if (heading != null) _addSection(sections, heading, current);
    }
    for (var i = 0; i < lines.length; i++) {
      final cells = lines[i].split('\t').map(_clean).toList();
      final nonempty = cells.where((s) => s.isNotEmpty).toList();
      if (nonempty.isEmpty) continue;
      final key = _labelKey(nonempty.first);
      final heading = nonempty.length == 1 &&
          (_importHeadings.contains(key) || _otherHeadings.contains(key));
      final statusField = key == 'case status' && activeHeading != null &&
          i + 1 < lines.length &&
          RegExp(r'^(pending|disposed|decided|closed|active|not disposed)$',
              caseSensitive: false).hasMatch(_clean(lines[i + 1]));
      if (heading && !statusField) {
        finishSection();
        activeHeading = _importHeadings.contains(key) ? key : null;
        parties = _isParty(activeHeading) ? _CnrPartyRows(activeHeading!) : null;
        current = <String>[];
      } else if (parties != null) {
        current.addAll(parties.read(cells));
      } else if (activeHeading != null) {
        if (cells.length > 1 && (activeHeading == 'case details' ||
            activeHeading == 'case status' || activeHeading == 'fir details')) {
          _protectBlankCells(cells);
        }
        current.addAll(cells.where((s) => s.isNotEmpty));
      }
    }
    finishSection();
    return _build(sections, expected, 'TEXT');
  }

  /// Enrich a structured result only from the same verified CNR and case
  /// number. An invalid structured identity never falls back. Review-only
  /// party text is not promoted to an accused list on one weaker reading.
  static CnrCaseImport parseResult(List<dynamic> blocks, String text, String requestedCnr) {
    final structured = parseDom(blocks, requestedCnr, visibleText: text);
    if (structured == null) return parse(text, requestedCnr);
    CnrCaseImport fallback;
    try {
      fallback = parse(text, requestedCnr);
    } on FormatException {
      return structured;
    }
    final sameCase = SmartParserCore.canonicalNumber(structured.fields['case_no']!) ==
        SmartParserCore.canonicalNumber(fallback.fields['case_no']!);
    if (structured.fields['cnr'] != fallback.fields['cnr'] || !sameCase) {
      _conflict('case details');
    }
    final fields = Map<String, String>.of(structured.fields);
    final noHearing = structured.disposedOrUnclear || fallback.disposedOrUnclear;
    if (noHearing) fields.remove('next_date');
    var supplemented = false;
    final firConflict = const ['crime_no', 'year', 'thana'].any((key) {
      final a = fields[key], b = fallback.fields[key];
      if (a == null || b == null) return false;
      return key == 'thana'
          ? _key(a) != _key(b)
          : SmartParserCore.canonicalNumber(a) != SmartParserCore.canonicalNumber(b);
    });
    for (final entry in fallback.fields.entries) {
      final key = entry.key;
      if (!optionalFields.contains(key) || key == 'parties' ||
          fields.containsKey(key) || structured._blocked.contains(key) ||
          (key == 'next_date' && noHearing) ||
          (firConflict && const ['crime_no', 'year', 'thana'].contains(key))) continue;
      fields[key] = entry.value;
      supplemented = true;
    }
    return CnrCaseImport._(Map.unmodifiable(fields), structured.accused,
        structured.stage, supplemented ? 'DOM+TEXT' : 'DOM',
        blocked: structured._blocked, disposedOrUnclear: noHearing);
  }

  static CnrCaseImport _build(Map<String, List<String>> sections,
      String expected, String source) {
    final details = sections['case details'];
    final status = sections['case status'];
    if (details == null) {
      throw const FormatException('पहले eCourts पर अंग्रेज़ी में पूरा केस परिणाम खोलें।');
    }

    final found = _cnrValue(_field(details, 'cnr number'));
    if (found != expected) {
      throw const FormatException('खोले गए केस का CNR दर्ज CNR से मेल नहीं खाता।');
    }
    final registration = SmartParserCore.caseNumber(_field(details, 'registration number'));
    if (registration == null || !RegExp(r'^\d{1,12}/\d{4}$').hasMatch(registration)) {
      throw const FormatException('पंजीकरण संख्या स्पष्ट नहीं है।');
    }

    final fields = <String, String>{'cnr': expected, 'case_no': registration};
    void put(String key, String value, {int max = 300}) {
      if (_usable(value, max: max)) fields[key] = value;
    }

    // Registration is a source fact, not proof of the date of cognizance.
    // Keep it separate from filing, hearing and history dates. The form
    // offers an explicitly labelled, user-confirmed mapping.
    final registrationDate = parseDate(_field(details, 'registration date'));
    if (registrationDate != null) {
      put('registration_date', _ymd(registrationDate));
    }

    final fir = sections['fir details'];
    final crime = SmartParserCore.caseNumber(_field(fir, 'fir number'));
    final year = SmartParserCore.digits(_field(fir, 'year')).trim();
    final yearNumber = int.tryParse(year);
    if (crime != null && RegExp(r'^\d{1,12}$').hasMatch(crime)) put('crime_no', crime);
    if (RegExp(r'^\d{4}$').hasMatch(year) && yearNumber != null &&
        yearNumber >= 1900 && yearNumber <= 2100) put('year', year);
    put('thana', _field(fir, 'police station'), max: 120);

    final court = _field(status, 'court number and judge');
    final cjm = RegExp(r'^(\d+)\s*-\s*chief judicial magistrate$', caseSensitive: false).firstMatch(court);
    put('court', cjm == null ? court : 'CJM-${cjm[1]}', max: 120);

    final stage = _field(status, 'case stage');
    final disposition = _fieldValues(status, 'case status').keys;
    bool closed(String value) {
      final label = _key(value);
      return RegExp(r'^(?:disposed(?:\s+of)?|decided|closed)(?:$|[\s:–—-])')
          .hasMatch(label);
    }
    final noHearing = closed(stage) || disposition.any(closed) ||
        _fieldValues(status, 'decision date').values.any((value) => parseDate(value) != null) ||
        _fieldValues(status, 'disposal date').values.any((value) => parseDate(value) != null);
    final date = parseDate(_field(status, 'next hearing date'));
    if (date != null && !noHearing) {
      put('next_date', _ymd(date));
    }

    final pairs = _actPairs(sections['acts']);
    if (pairs.isNotEmpty) put('sections', pairs.join('; '), max: 1000);

    final petitioners = _names(sections['petitioner and advocate']);
    final respondents = _names(sections['respondent and advocate']);
    if (petitioners.isNotEmpty && respondents.isNotEmpty) {
      put('parties', '${petitioners.join(', ')} बनाम ${respondents.join(', ')}', max: 1500);
    }
    final caseType = _key(_field(details, 'case type'));
    final criminal = RegExp(r'\bcriminal\b').hasMatch(caseType);
    final blocked = <String>{
      for (final entry in [
        (details, 'registration date', 'registration_date'),
        (status, 'next hearing date', 'next_date'),
        (status, 'court number and judge', 'court'),
        (fir, 'police station', 'thana'),
        (fir, 'fir number', 'crime_no'),
        (fir, 'year', 'year'),
      ])
        if (!fields.containsKey(entry.$3) &&
            _fieldValues(entry.$1, entry.$2).isNotEmpty) entry.$3,
      if (sections.containsKey('acts') && !fields.containsKey('sections')) 'sections',
    };
    return CnrCaseImport._(Map.unmodifiable(fields),
        List.unmodifiable(criminal ? respondents : <String>[]), stage, source,
        blocked: blocked, disposedOrUnclear: noHearing);
  }
}


/// Only a known party column, or a uniquely numbered unlabelled cell, may be
/// offered as a party. Numbered people in an Advocate column are not parties.
class _CnrPartyRows {
  _CnrPartyRows(this.heading);
  final String heading;
  int? _partyColumn;
  final _counselColumns = <int>{};
  bool _counselOnly = false;
  static final _numbered = RegExp(r'^[0-9०-९]+\s*[.)]\s*.+');
  static final _counsel = RegExp(r'^(?:advocates?|counsel|lawyers?)(?:$|[ :–—-])');

  String _label(String value) => value.trim().toLowerCase().replaceFirst(RegExp(r'\s*:$'), '');

  List<String> read(List<String> row) {
    final role = heading == 'petitioner and advocate' ? 'petitioner' : 'respondent';
    final partyHeader = RegExp('^(?:name of (?:the )?)?${role}s?(?: name)?\$');
    final partyCols = [for (var i = 0; i < row.length; i++)
      if (partyHeader.hasMatch(_label(row[i]))) i];
    final counselCols = [for (var i = 0; i < row.length; i++)
      if (_counsel.hasMatch(_label(row[i]))) i];
    if (partyCols.length == 1) {
      _partyColumn = partyCols.single;
      _counselColumns
        ..clear()
        ..addAll(counselCols);
      _counselOnly = false;
    } else if (row.length == 1 && counselCols.isNotEmpty) {
      _counselOnly = true;
      return const [];
    }
    if (_counselOnly) return const [];
    List<String> numbered(String cell) {
      final result = <String>[];
      for (final raw in cell.split(RegExp(r'[\r\n]+'))) {
        final line = raw.trim();
        if (_counsel.hasMatch(_label(line))) break;
        if (_numbered.hasMatch(line)) result.add(line);
      }
      return result;
    }
    final column = _partyColumn;
    if (column != null) {
      return column < row.length ? numbered(row[column]) : const [];
    }
    final options = [
      for (var i = 0; i < row.length; i++)
        if (!_counselColumns.contains(i)) numbered(row[i]),
    ].where((values) => values.isNotEmpty).toList();
    return options.length == 1 ? options.single : const [];
  }
}
