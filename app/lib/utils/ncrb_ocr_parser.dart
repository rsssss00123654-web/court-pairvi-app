part of 'printed_ocr_parser.dart';

/// Conservative NCRB IIF-I / IIF-V extraction. Document-level precedence
/// requires a matching explicit FIR number, year and police station.
class _NcrbPage {
  final String kind;
  final List<OcrCandidate> rows;
  final String? number, year, station;
  final bool accusedTable, witnessTable;
  final List<String>? columns;
  final int? serial;
  final int unresolvedRows;
  final Set<int> personTableLines;
  const _NcrbPage(
    this.kind,
    this.rows,
    this.number,
    this.year,
    this.station,
    this.accusedTable,
    this.witnessTable,
    this.columns,
    this.serial, {
    this.unresolvedRows = 0,
    this.personTableLines = const {},
  });
  String? get identity => number == null || year == null || station == null
      ? null
      : [
          number!.replaceFirst(RegExp(r'^0+(?=\d)'), ''),
          year,
          station!.replaceAll(RegExp(r'\s+'), '').toLowerCase(),
        ].join('|');
}

class _NcrbParser {
  static final _fir = RegExp(
    r'\bfirst\s+information\s+report\b|प्रथम\s+सूचना\s+रिपोर्ट|\bI\.?\s*I\.?\s*F\.?\s*[-–]?\s*I\b',
    caseSensitive: false,
  );
  static final _charge = RegExp(
    r'\bfinal\s+form\s*/?\s*report\b|\bI\.?\s*I\.?\s*F\.?\s*[-–]?\s*V\b|अंतिम\s+फार्म\s*/?\s*रिपोर्ट',
    caseSensitive: false,
  );
  static final _witness = RegExp(
    r'^(?:\d{1,2}[.)]\s*)?(?:particulars\s+of\s+witnesses\s+to\s+be\s+examined|details\s+of\s+witnesses|पूछताछ\s+किए\s+जाने\s+वाले\s+गवाहों|परीक्षित\s+किए\s+जाने\s+वाले\s+साक्षियों|साक्षियों\s+का\s+विवरण|साक्षीगण\s*[:：]?$|witness(?:es)?\s+list\s*[:：]?$)',
    caseSensitive: false,
  );
  static final _accused = RegExp(
    r'^(?:\d{1,2}[.)]\s*)?(?:details\s+of\s+known\s*/\s*suspected\s*/\s*unknown\s+accused|particulars\s+of\s+accused\s+persons|ज्ञात\s*/\s*संदिग्ध\s*/\s*अज्ञात\s+अभियुक्त|अभियुक्तगण\s*[:：]?$|accused\s+list\s*[:：]?$)',
    caseSensitive: false,
  );
  static final _excluded = RegExp(
    r'not\s+charge\s*sheeted|आरोप\s*पत्र\s+नहीं|अभियुक्तों\s+का\s+विवरण\s+जिनके',
    caseSensitive: false,
  );
  static final _stop = RegExp(
    r'reasons\s+for\s+delay|particulars\s+of\s+properties|brief\s+facts|result\s+of\s+laboratory|if\s+fir\s+is\s+false|crime\s+evidence|^\s*(?:14|15|16|17|18)[.)]\s+',
    caseSensitive: false,
  );
  static final _number = RegExp(
    r'(?:\bFIR\s*No\.?|\bFIR\s*Number|प्र\.?\s*सू\.?\s*रि\.?\s*सं\.?)\s*(?:\([^)]*\))?\s*[:：\-–]\s*(\d{1,8})(?:\s*/\s*(\d{4}))?',
    caseSensitive: false,
  );
  static final _year = RegExp(
    r'\bYear\s*(?:\([^)]*\))?\s*[:：\-–]\s*((?:19|20)\d{2})|वर्ष\s*[:：\-–]\s*((?:19|20)\d{2})',
    caseSensitive: false,
  );
  static final _station = RegExp(
    r'^(?:\s*\d+[.)]\s*)?(?:P\.?\s*S\.?|Police\s+Station|थाना)\s*(?:\([^)]*\))?\s*[:：\-–]\s*([^\n|]+)',
    caseSensitive: false,
  );
  static final _district = RegExp(
    r'^(?:\s*\d+[.)]\s*)?(?:District|जिला|जनपद)\s*(?:\([^)]*\))?\s*[:：\-–]\s*([^\n|]+)',
    caseSensitive: false,
  );
  static final _court = RegExp(
    r'^IN\s+THE\s+COURT\s+OF\s*[:：\-–]\s*(.+)$',
    caseSensitive: false,
  );
  static final _date = RegExp(
    r'^Date\s*(?:\([^)]*\))?\s*[:：\-–]\s*(\d{1,2}[/.-]\d{1,2}[/.-]\d{4})',
    caseSensitive: false,
  );
  static final _cnr = RegExp(
    r'^(?:CNR\s*[:：\-–]?\s*)?([A-Z]{4}\s*(?:\d\s*){12})$',
    caseSensitive: false,
  );
  static final _reg = RegExp(
    r'^Reg(?:istration)?\s*[:：\-–]\s*(\d+/\d{2,4})$',
    caseSensitive: false,
  );
  static final _serial = RegExp(r'^\d{1,3}[.)]?$');
  static final _section = RegExp(
    r'^\d{1,4}(?:\([A-Za-z0-9]+\))*[A-Za-z]?(?:\s*[,/]\s*\d{1,4}(?:\([A-Za-z0-9]+\))*[A-Za-z]?)*$',
  );
  static final _phone = RegExp(
    r'(?:^|[\s:/-])(?:\+?91[\s-]?)?([6-9]\d{9})(?=$|[\s,;/])',
  );
  // IIF-V is also used for closure reports. An explicitly declared closure
  // must never gain charge-sheet precedence merely from the form number.
  static final _closure = RegExp(
    r'\b(?:closure|cancellation)\s+report\b|(?:report\s+type|type\s+of\s+report)\s*[:：-]\s*(?:closure|cancellation|final\s+report)\b|रिपोर्ट\s+का\s+प्रकार\s*[:：-]\s*(?:अंतिम|खारिज)',
    caseSensitive: false,
  );
  static String norm(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
  static List<String> cells(String s) => s
      .split(s.contains('|') ? '|' : RegExp(r'\t| {2,}'))
      .map((x) => x.trim())
      .toList();
  static String? header(String s) {
    final v = norm(s).toLowerCase();
    if (RegExp(
      r'^(?:s\.?\s*no\.?|sl\.?\s*no\.?|serial|क्र\.?\s*सं\.?|क्रम\s*संख्या|क्रमांक)',
    ).hasMatch(v))
      return 'serial';
    if (RegExp(r'^(?:father|पिता)').hasMatch(v) &&
        !v.contains('husband') &&
        !v.contains('पति'))
      return 'father';
    if (RegExp(r'^(?:husband|पति)').hasMatch(v)) {
      return v.contains('father') || v.contains('पिता')
          ? 'relative'
          : 'husband';
    }
    if (RegExp(
      r"^(?:relative(?:['’‘`]?s)?\s+name|father|पिता|रिश्तेदार|संबंधी|सम्बन्धी)",
    ).hasMatch(v))
      return 'relative';
    if (RegExp(
      r'^(?:phone|mob(?:ile)?(?:\s*\.?\s*(?:no|number))?|मोबाइल|दूरभाष)',
    ).hasMatch(v))
      return 'phone';
    if (RegExp(r'^(?:name|नाम)').hasMatch(v)) return 'name';
    if (RegExp(r'^(?:alias|उपनाम)').hasMatch(v)) return 'alias';
    if (RegExp(r'^(?:present\s+address|address|वर्तमान\s+पता|पता)').hasMatch(v))
      return 'address';
    if (RegExp(
      r'^(?:date\s*/?\s*year|date\s+of\s+birth|year\s+of\s+birth|जन्म)',
    ).hasMatch(v))
      return 'birth';
    if (RegExp(r'^(?:occupation|व्यवसाय)').hasMatch(v)) return 'occupation';
    if (RegExp(
      r'^(?:type\s+of\s+evidence|type\s+of\s+witness|साक्ष्य\s+का\s+प्रकार|साक्षी\s+का\s+प्रकार)',
    ).hasMatch(v))
      return 'role';
    if (RegExp(r'^pno').hasMatch(v)) return 'pno';
    return null;
  }

  static List<String>? _schema(List<String> values) {
    final keys = values.map(header).toList();
    if (keys.length < 3 ||
        keys.any((key) => key == null) ||
        keys.toSet().length != keys.length ||
        !keys.contains('serial') ||
        !keys.contains('name') ||
        !keys.contains('address'))
      return null;
    return keys.cast<String>();
  }

  /// Joining header lines is only safe when the transcription retains the
  /// same explicit cell boundaries. Never guess columns from a word stream.
  static ({List<String> columns, int consumed})? _headerAt(
    List<String> lines,
    int index,
  ) {
    var values = cells(lines[index]);
    if (values.length < 3 || header(values.first) != 'serial') return null;
    for (var count = 1; count <= 3; count++) {
      final schema = _schema(values);
      if (schema != null) return (columns: schema, consumed: count);
      if (count == 3 || index + count >= lines.length) break;
      final next = cells(lines[index + count]);
      if (next.length != values.length ||
          _serial.hasMatch(PrintedOcrParser.digits(next.first)))
        break;
      values = [
        for (var c = 0; c < values.length; c++) norm('${values[c]} ${next[c]}'),
      ];
    }
    return null;
  }

  // Vision's raw text sometimes collapses the serial/name cells together
  // and wraps the English/Hindi headings onto separate lines. Only enable
  // the labelled-row fallback under an independently recognized person group.
  static int? _flatHeaderAt(List<String> lines, int index) {
    String clean(String text) => norm(text.replaceAll('|', ' '));
    final start = clean(lines[index]);
    if (!RegExp(r'^(?:s\.?\s*no\.?|sl\.?\s*no\.?|serial(?:\s+no\.?)?)\s*(?:\([^)]*\)\s*)?name\b',
        caseSensitive: false).hasMatch(start)) return null;
    var joined = start;
    for (var count = 1; count <= 4; count++) {
      final relative = RegExp(r"(?:relative['’]?s?\s+name|father(?:'s)?\s+name|husband(?:'s)?\s+name)", caseSensitive: false).firstMatch(joined);
      final address = RegExp(r'\b(?:present\s+)?address\b', caseSensitive: false).firstMatch(joined);
      if (relative != null && address != null && relative.start < address.start) {
        // A following translation-only heading line is not a person.
        if (index + count < lines.length &&
            RegExp(r'^\s*(?:\([^)]*\)\s*)+
    List<String> lines,
    int index,
  ) {
    var joined = '';
    for (var count = 1; count <= 3 && index + count <= lines.length; count++) {
      final line = PrintedOcrParser.digits(norm(lines[index + count - 1]));
      // A column/table row is never part of a wrapped section heading.
      if (line.contains('|') || line.contains('\t') || line.isEmpty) break;
      joined = norm('$joined $line');
      if (_witness.hasMatch(joined)) return (group: 'witness', consumed: count);
      if (_accused.hasMatch(joined)) return (group: 'accused', consumed: count);
    }
    return null;
  }

  static _NcrbPage parse(
    String text,
    int page, {
    _NcrbPage? previous,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) {
    final hasFormMarker = _charge.hasMatch(text) || _fir.hasMatch(text);
    final kind = _closure.hasMatch(text)
        ? ''
        : _charge.hasMatch(text)
        ? 'charge_sheet'
        : _fir.hasMatch(text)
        ? 'fir'
        : '';
    final rows = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? number, year, station;
    String? group = switch (hint) {
      OcrDocumentHint.witnessList => 'witness',
      OcrDocumentHint.accusedList => 'accused',
      OcrDocumentHint.automatic => null,
    };
    List<String>? columns;
    var accusedTable = false, witnessTable = false;
    var flatTable = false;
    int? lastSerial;
    final offences = <String>[];
    final offenceRaw = <String>[];
    var offenceStart = 0;
    var offenceTable = false;
    var chargeDateContext = false;
    var unresolved = 0;
    final personTableLines = <int>{};
    var headingLines = <int>{};
    void add(String key, String value, String raw, int line) {
      if (value.trim().isNotEmpty)
        rows.add(
          OcrCandidate(
            key,
            value.trim(),
            raw,
            line,
            page: page,
            sourceType: kind,
          ),
        );
    }

    // Only a form marker plus consecutive row numbering and the previous
    // explicit table schema permit a headerless continuation.
    if (kind.isNotEmpty &&
        !_number.hasMatch(text) &&
        previous?.kind == kind &&
        previous?.columns != null &&
        previous?.serial != null) {
      final prior = previous!;
      final matches = lines
          .map(cells)
          .where(
            (c) =>
                c.length == prior.columns!.length &&
                _serial.hasMatch(PrintedOcrParser.digits(c.first)),
          );
      final firstRow = matches.isEmpty ? null : matches.first;
      if (firstRow != null &&
          int.tryParse(
                PrintedOcrParser.digits(firstRow.first)
                    .replaceAll(RegExp(r'[.)]'), ''),
              ) ==
              prior.serial! + 1) {
        columns = prior.columns;
        lastSerial = prior.serial;
        group = prior.witnessTable
            ? 'witness'
            : prior.accusedTable
            ? 'accused'
            : null;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim(),
          line = PrintedOcrParser.digits(lines[i].trim());
      if (line.isEmpty) continue;
      final cnr = _cnr.firstMatch(line);
      if (cnr != null) {
        add(
          'cnr',
          cnr.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
          raw,
          i + 1,
        );
        continue;
      }
      final reg = _reg.firstMatch(line);
      if (reg != null) {
        add('case_no', reg.group(1)!, raw, i + 1);
        continue;
      }
      final heading = _headingAt(lines, i);
      if ((heading != null || cells(raw).length == 1) &&
          _excluded.hasMatch(line)) {
        flatTable = false;
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      if (heading != null) {
        flatTable = false;
        group = heading.group;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        columns = null;
        lastSerial = null;
        headingLines = {
          for (var offset = 0; offset < heading.consumed; offset++)
            i + offset + 1,
        };
        i += heading.consumed - 1;
        continue;
      }
      if (cells(raw).length == 1 && _stop.hasMatch(line) &&
          !(flatTable && group != null && _flatSerial.hasMatch(raw) && _flatLabel.hasMatch(raw))) {
        flatTable = false;
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      // A standalone witness sheet has no case-level form context. It may
      // still contain a fully labelled table or a user-selected table type.
      if (!hasFormMarker && group == null) continue;
      // Prefer the strict coordinate-derived schema whenever available. The
      // fallback is restricted to a collapsed header and explicitly labelled
      // numbered rows; it never guesses a column from spacing alone.
      if (group != null) {
        final strict = _headerAt(lines, i);
        if (strict != null) flatTable = false;
        final flatCount = strict == null ? _flatHeaderAt(lines, i) : null;
        if (flatCount != null) {
          flatTable = true;
          columns = null;
          lastSerial = null;
          accusedTable = group == 'accused';
          witnessTable = group == 'witness';
          personTableLines.addAll(headingLines);
          for (var offset = 0; offset < flatCount; offset++) {
            personTableLines.add(i + offset + 1);
          }
          i += flatCount - 1;
          continue;
        }
        if (flatTable) {
          personTableLines.add(i + 1);
          final next = i + 1 < lines.length ? lines[i + 1].trim() : '';
          final nextIsRow = _flatSerial.hasMatch(next) && _flatLabel.hasMatch(next);
          final uncertain = next.isNotEmpty && !nextIsRow &&
              _headingAt(lines, i + 1) == null && !_stop.hasMatch(next);
          final parsed = _flatPerson(raw, group, kind, page, i + 1, uncertain: uncertain);
          if (parsed != null && (lastSerial == null || parsed.serial > lastSerial)) {
            rows.add(parsed.candidate);
            lastSerial = parsed.serial;
            if (uncertain) unresolved++;
          } else if (_flatSerial.hasMatch(raw)) {
            unresolved++;
          }
          continue;
        }
      }
      final n = columns == null ? _number.firstMatch(line) : null;
      final y = columns == null ? _year.firstMatch(line) : null;
      if (n != null) {
        number = n.group(1);
        add('crime_no', number!, raw, i + 1);
        if (n.group(2) != null) {
          year = n.group(2);
          add('year', year!, raw, i + 1);
        }
      }
      if (y != null) {
        year = y.group(1) ?? y.group(2);
        add('year', year!, raw, i + 1);
      }
      final ps = columns == null ? _station.firstMatch(raw) : null;
      final district = columns == null ? _district.firstMatch(raw) : null;
      final court = columns == null ? _court.firstMatch(raw) : null;
      if (ps != null) {
        station = norm(ps.group(1)!.split(RegExp(r'\s{2,}')).first);
        add('thana', station, raw, i + 1);
      }
      if (district != null)
        add(
          'district',
          district.group(1)!.split(RegExp(r'\s{2,}')).first,
          raw,
          i + 1,
        );
      if (court != null)
        add(
          'court',
          court
              .group(1)!
              .replaceFirst(RegExp(r'\s*\(के न्यायालय में\)\s*$'), ''),
          raw,
          i + 1,
        );
      if (n != null ||
          y != null ||
          ps != null ||
          district != null ||
          court != null)
        continue;
      if (columns == null &&
          kind == 'charge_sheet' &&
          RegExp(
            r'final\s+report\s*/\s*charge\s*sheet\s*no|charge\s*sheet\s*no',
            caseSensitive: false,
          ).hasMatch(line)) {
        chargeDateContext = true;
        continue;
      }
      if (chargeDateContext) {
        final d = _date.firstMatch(line);
        if (d != null) {
          final parsed = PrintedOcrParser.date(
            d.group(1)!.replaceAll('.', '/'),
          );
          if (parsed != null) add('chargesheet_date', parsed, raw, i + 1);
          chargeDateContext = false;
          continue;
        }
        chargeDateContext = false;
      }
      if (RegExp(r'(?:acts|अधिनियम)', caseSensitive: false).hasMatch(line) &&
          RegExp(r'(?:sections|धारा)', caseSensitive: false).hasMatch(line)) {
        offenceTable = true;
        group = null;
        columns = null;
        continue;
      }
      if (offenceTable) {
        final c = cells(line);
        if (c.length == 3 &&
            _serial.hasMatch(c[0]) &&
            _section.hasMatch(c[2]) &&
            c[1].isNotEmpty) {
          if (offences.isEmpty) offenceStart = i + 1;
          final act = norm(c[1]);
          offences.add(c[2] + ' (' + act + ')');
          offenceRaw.add(raw);
          continue;
        }
        offenceTable = false;
      }
      if (group == null) continue;
      final foundHeader = _headerAt(lines, i);
      final c = cells(raw);
      if (foundHeader == null && c.length >= 3 && header(c.first) == 'serial') {
        // A changed or damaged header invalidates the old mapping. A damaged
        // data row below an unchanged header can be skipped independently.
        if (columns != null) personTableLines.add(i + 1);
        columns = null;
        lastSerial = null;
        continue;
      }
      if (foundHeader != null) {
        columns = foundHeader.columns;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        personTableLines.addAll(headingLines);
        for (var offset = 0; offset < foundHeader.consumed; offset++) {
          personTableLines.add(i + offset + 1);
        }
        i += foundHeader.consumed - 1;
        continue;
      }
      final schema = columns;
      if (schema == null) continue;
      personTableLines.add(i + 1);
      // NCRB prints a separate row of column numbers below the headings.
      if (c.length == schema.length &&
          c.every(
            (value) =>
                RegExp(r'^\(?\d{1,2}\)?$')
                    .hasMatch(PrintedOcrParser.digits(value)),
          ))
        continue;
      if (c.length != schema.length) {
        if (c.isNotEmpty && _serial.hasMatch(PrintedOcrParser.digits(c.first)))
          unresolved++;
        continue;
      }
      final row = Map<String, String>.fromIterables(schema, c);
      final seq = int.tryParse(
        PrintedOcrParser.digits(row['serial'] ?? '')
            .replaceAll(RegExp(r'[.)]'), ''),
      );
      if (seq == null || seq < 1 || (lastSerial != null && seq <= lastSerial)) {
        if (seq != null || c.skip(1).any((value) => value.isNotEmpty))
          unresolved++;
        continue;
      }
      lastSerial = seq;
      var name = norm(row['name'] ?? '');
      if (LegalAliasParser.pnoPattern.allMatches(name).length > 1) {
        unresolved++;
        continue;
      }
      final pno =
          LegalAliasParser.pno(name) ??
          LegalAliasParser.pno('PNO ' + (row['pno'] ?? ''));
      name = LegalAliasParser.withoutPno(name);
      final contactText = PrintedOcrParser.digits(row['phone'] ?? name);
      final mobileMatches = _phone.allMatches(contactText).toList();
      final phone = mobileMatches.length == 1
          ? mobileMatches.single.group(1)
          : null;
      if (row['phone'] == null && phone != null) {
        // Digit normalization preserves UTF-16 length; remove only the phone
        // by its offsets so a printed उ०नि० prefix retains its spelling.
        final match = mobileMatches.single;
        name = norm(
          '${name.substring(0, match.start)} ${name.substring(match.end)}'
              .replaceAll(
                RegExp(
                  r'(?:\b(?:mob(?:ile)?|phone)\s*(?:no\.?)?|मोबाइल)\s*[:：.-]?\s*$',
                  caseSensitive: false,
                ),
                '',
              ),
        );
      }
      if (!PrintedOcrParser._nameOnly(name)) {
        unresolved++;
        continue;
      }
      String supplied(String? value) {
        final clean = norm(value ?? '');
        return RegExp(r'^[-–—]+$').hasMatch(clean) ? '' : clean;
      }

      final relativeRaw = supplied(
        row['relative'] ?? row['father'] ?? row['husband'],
      );
      final relativeMatch = RegExp(
        r'^(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?)(?:\s*[:：\-–]\s*|\s+)(.*)$',
        caseSensitive: false,
      ).firstMatch(relativeRaw);
      final relative = supplied(relativeMatch?.group(2) ?? relativeRaw);
      final relationship = relative.isEmpty
          ? null
          : relativeMatch == null
          ? (row['father'] != null
                ? 'पिता'
                : row['husband'] != null
                ? 'पति'
                : null)
          : RegExp(
              r'^(?:पति|husband)',
              caseSensitive: false,
            ).hasMatch(relativeMatch.group(1)!)
          ? 'पति'
          : 'पिता';
      final address = supplied(row['address']).replaceFirst(
        RegExp(r'^(?:निवासी|नि[०0.]|r/o)\s*[:：]?\s+', caseSensitive: false),
        '',
      );
      final identity = LegalPersonIdentity(
        name: name,
        relativeName: relative.isEmpty ? null : relative,
        relationship: relationship,
        residence: address.isEmpty ? null : address,
      );
      rows.add(
        OcrCandidate(
          group,
          name,
          raw,
          i + 1,
          page: page,
          identity: identity,
          phone: group == 'witness' ? phone : null,
          pno: group == 'witness' ? pno : null,
          role: group == 'witness' && (row['role'] ?? '').isNotEmpty
              ? row['role']
              : null,
          sourceType: kind,
        ),
      );
    }
    if (offences.isNotEmpty)
      add('sections', offences.join(', '), offenceRaw.join('\n'), offenceStart);
    return _NcrbPage(
      kind,
      rows,
      number,
      year,
      station,
      accusedTable,
      witnessTable,
      columns,
      lastSerial,
      unresolvedRows: unresolved,
      personTableLines: Set.unmodifiable(personTableLines),
    );
  }
}
).hasMatch(lines[index + count])) {
          return count + 1;
        }
        return count;
      }
      if (index + count >= lines.length || count == 4) break;
      final next = clean(lines[index + count]);
      if (next.isEmpty || RegExp(r'^\d').hasMatch(PrintedOcrParser.digits(next)) ||
          !RegExp(r'^(?:relative|father|husband|present|address|alias|\()', caseSensitive: false).hasMatch(next)) break;
      joined = norm('$joined $next');
    }
    return null;
  }

  static final _flatSerial = RegExp(r'^([0-9०-९]{1,3})(?:[.)।])?\s+(.+)
    List<String> lines,
    int index,
  ) {
    var joined = '';
    for (var count = 1; count <= 3 && index + count <= lines.length; count++) {
      final line = PrintedOcrParser.digits(norm(lines[index + count - 1]));
      // A column/table row is never part of a wrapped section heading.
      if (line.contains('|') || line.contains('\t') || line.isEmpty) break;
      joined = norm('$joined $line');
      if (_witness.hasMatch(joined)) return (group: 'witness', consumed: count);
      if (_accused.hasMatch(joined)) return (group: 'accused', consumed: count);
    }
    return null;
  }

  static _NcrbPage parse(
    String text,
    int page, {
    _NcrbPage? previous,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) {
    final hasFormMarker = _charge.hasMatch(text) || _fir.hasMatch(text);
    final kind = _closure.hasMatch(text)
        ? ''
        : _charge.hasMatch(text)
        ? 'charge_sheet'
        : _fir.hasMatch(text)
        ? 'fir'
        : '';
    final rows = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? number, year, station;
    String? group = switch (hint) {
      OcrDocumentHint.witnessList => 'witness',
      OcrDocumentHint.accusedList => 'accused',
      OcrDocumentHint.automatic => null,
    };
    List<String>? columns;
    var accusedTable = false, witnessTable = false;
    int? lastSerial;
    final offences = <String>[];
    final offenceRaw = <String>[];
    var offenceStart = 0;
    var offenceTable = false;
    var chargeDateContext = false;
    var unresolved = 0;
    final personTableLines = <int>{};
    var headingLines = <int>{};
    void add(String key, String value, String raw, int line) {
      if (value.trim().isNotEmpty)
        rows.add(
          OcrCandidate(
            key,
            value.trim(),
            raw,
            line,
            page: page,
            sourceType: kind,
          ),
        );
    }

    // Only a form marker plus consecutive row numbering and the previous
    // explicit table schema permit a headerless continuation.
    if (kind.isNotEmpty &&
        !_number.hasMatch(text) &&
        previous?.kind == kind &&
        previous?.columns != null &&
        previous?.serial != null) {
      final prior = previous!;
      final matches = lines
          .map(cells)
          .where(
            (c) =>
                c.length == prior.columns!.length &&
                _serial.hasMatch(PrintedOcrParser.digits(c.first)),
          );
      final firstRow = matches.isEmpty ? null : matches.first;
      if (firstRow != null &&
          int.tryParse(
                PrintedOcrParser.digits(firstRow.first)
                    .replaceAll(RegExp(r'[.)]'), ''),
              ) ==
              prior.serial! + 1) {
        columns = prior.columns;
        lastSerial = prior.serial;
        group = prior.witnessTable
            ? 'witness'
            : prior.accusedTable
            ? 'accused'
            : null;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim(),
          line = PrintedOcrParser.digits(lines[i].trim());
      if (line.isEmpty) continue;
      final cnr = _cnr.firstMatch(line);
      if (cnr != null) {
        add(
          'cnr',
          cnr.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
          raw,
          i + 1,
        );
        continue;
      }
      final reg = _reg.firstMatch(line);
      if (reg != null) {
        add('case_no', reg.group(1)!, raw, i + 1);
        continue;
      }
      final heading = _headingAt(lines, i);
      if ((heading != null || cells(raw).length == 1) &&
          _excluded.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      if (heading != null) {
        group = heading.group;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        columns = null;
        lastSerial = null;
        headingLines = {
          for (var offset = 0; offset < heading.consumed; offset++)
            i + offset + 1,
        };
        i += heading.consumed - 1;
        continue;
      }
      if (cells(raw).length == 1 && _stop.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      // A standalone witness sheet has no case-level form context. It may
      // still contain a fully labelled table or a user-selected table type.
      if (!hasFormMarker && group == null) continue;
      final n = columns == null ? _number.firstMatch(line) : null;
      final y = columns == null ? _year.firstMatch(line) : null;
      if (n != null) {
        number = n.group(1);
        add('crime_no', number!, raw, i + 1);
        if (n.group(2) != null) {
          year = n.group(2);
          add('year', year!, raw, i + 1);
        }
      }
      if (y != null) {
        year = y.group(1) ?? y.group(2);
        add('year', year!, raw, i + 1);
      }
      final ps = columns == null ? _station.firstMatch(raw) : null;
      final district = columns == null ? _district.firstMatch(raw) : null;
      final court = columns == null ? _court.firstMatch(raw) : null;
      if (ps != null) {
        station = norm(ps.group(1)!.split(RegExp(r'\s{2,}')).first);
        add('thana', station, raw, i + 1);
      }
      if (district != null)
        add(
          'district',
          district.group(1)!.split(RegExp(r'\s{2,}')).first,
          raw,
          i + 1,
        );
      if (court != null)
        add(
          'court',
          court
              .group(1)!
              .replaceFirst(RegExp(r'\s*\(के न्यायालय में\)\s*$'), ''),
          raw,
          i + 1,
        );
      if (n != null ||
          y != null ||
          ps != null ||
          district != null ||
          court != null)
        continue;
      if (columns == null &&
          kind == 'charge_sheet' &&
          RegExp(
            r'final\s+report\s*/\s*charge\s*sheet\s*no|charge\s*sheet\s*no',
            caseSensitive: false,
          ).hasMatch(line)) {
        chargeDateContext = true;
        continue;
      }
      if (chargeDateContext) {
        final d = _date.firstMatch(line);
        if (d != null) {
          final parsed = PrintedOcrParser.date(
            d.group(1)!.replaceAll('.', '/'),
          );
          if (parsed != null) add('chargesheet_date', parsed, raw, i + 1);
          chargeDateContext = false;
          continue;
        }
        chargeDateContext = false;
      }
      if (RegExp(r'(?:acts|अधिनियम)', caseSensitive: false).hasMatch(line) &&
          RegExp(r'(?:sections|धारा)', caseSensitive: false).hasMatch(line)) {
        offenceTable = true;
        group = null;
        columns = null;
        continue;
      }
      if (offenceTable) {
        final c = cells(line);
        if (c.length == 3 &&
            _serial.hasMatch(c[0]) &&
            _section.hasMatch(c[2]) &&
            c[1].isNotEmpty) {
          if (offences.isEmpty) offenceStart = i + 1;
          final act = norm(c[1]);
          offences.add(c[2] + ' (' + act + ')');
          offenceRaw.add(raw);
          continue;
        }
        offenceTable = false;
      }
      if (group == null) continue;
      final foundHeader = _headerAt(lines, i);
      final c = cells(raw);
      if (foundHeader == null && c.length >= 3 && header(c.first) == 'serial') {
        // A changed or damaged header invalidates the old mapping. A damaged
        // data row below an unchanged header can be skipped independently.
        if (columns != null) personTableLines.add(i + 1);
        columns = null;
        lastSerial = null;
        continue;
      }
      if (foundHeader != null) {
        columns = foundHeader.columns;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        personTableLines.addAll(headingLines);
        for (var offset = 0; offset < foundHeader.consumed; offset++) {
          personTableLines.add(i + offset + 1);
        }
        i += foundHeader.consumed - 1;
        continue;
      }
      final schema = columns;
      if (schema == null) continue;
      personTableLines.add(i + 1);
      // NCRB prints a separate row of column numbers below the headings.
      if (c.length == schema.length &&
          c.every(
            (value) =>
                RegExp(r'^\(?\d{1,2}\)?$')
                    .hasMatch(PrintedOcrParser.digits(value)),
          ))
        continue;
      if (c.length != schema.length) {
        if (c.isNotEmpty && _serial.hasMatch(PrintedOcrParser.digits(c.first)))
          unresolved++;
        continue;
      }
      final row = Map<String, String>.fromIterables(schema, c);
      final seq = int.tryParse(
        PrintedOcrParser.digits(row['serial'] ?? '')
            .replaceAll(RegExp(r'[.)]'), ''),
      );
      if (seq == null || seq < 1 || (lastSerial != null && seq <= lastSerial)) {
        if (seq != null || c.skip(1).any((value) => value.isNotEmpty))
          unresolved++;
        continue;
      }
      lastSerial = seq;
      var name = norm(row['name'] ?? '');
      if (LegalAliasParser.pnoPattern.allMatches(name).length > 1) {
        unresolved++;
        continue;
      }
      final pno =
          LegalAliasParser.pno(name) ??
          LegalAliasParser.pno('PNO ' + (row['pno'] ?? ''));
      name = LegalAliasParser.withoutPno(name);
      final contactText = PrintedOcrParser.digits(row['phone'] ?? name);
      final mobileMatches = _phone.allMatches(contactText).toList();
      final phone = mobileMatches.length == 1
          ? mobileMatches.single.group(1)
          : null;
      if (row['phone'] == null && phone != null) {
        // Digit normalization preserves UTF-16 length; remove only the phone
        // by its offsets so a printed उ०नि० prefix retains its spelling.
        final match = mobileMatches.single;
        name = norm(
          '${name.substring(0, match.start)} ${name.substring(match.end)}'
              .replaceAll(
                RegExp(
                  r'(?:\b(?:mob(?:ile)?|phone)\s*(?:no\.?)?|मोबाइल)\s*[:：.-]?\s*$',
                  caseSensitive: false,
                ),
                '',
              ),
        );
      }
      if (!PrintedOcrParser._nameOnly(name)) {
        unresolved++;
        continue;
      }
      String supplied(String? value) {
        final clean = norm(value ?? '');
        return RegExp(r'^[-–—]+$').hasMatch(clean) ? '' : clean;
      }

      final relativeRaw = supplied(
        row['relative'] ?? row['father'] ?? row['husband'],
      );
      final relativeMatch = RegExp(
        r'^(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?)(?:\s*[:：\-–]\s*|\s+)(.*)$',
        caseSensitive: false,
      ).firstMatch(relativeRaw);
      final relative = supplied(relativeMatch?.group(2) ?? relativeRaw);
      final relationship = relative.isEmpty
          ? null
          : relativeMatch == null
          ? (row['father'] != null
                ? 'पिता'
                : row['husband'] != null
                ? 'पति'
                : null)
          : RegExp(
              r'^(?:पति|husband)',
              caseSensitive: false,
            ).hasMatch(relativeMatch.group(1)!)
          ? 'पति'
          : 'पिता';
      final address = supplied(row['address']).replaceFirst(
        RegExp(r'^(?:निवासी|नि[०0.]|r/o)\s*[:：]?\s+', caseSensitive: false),
        '',
      );
      final identity = LegalPersonIdentity(
        name: name,
        relativeName: relative.isEmpty ? null : relative,
        relationship: relationship,
        residence: address.isEmpty ? null : address,
      );
      rows.add(
        OcrCandidate(
          group,
          name,
          raw,
          i + 1,
          page: page,
          identity: identity,
          phone: group == 'witness' ? phone : null,
          pno: group == 'witness' ? pno : null,
          role: group == 'witness' && (row['role'] ?? '').isNotEmpty
              ? row['role']
              : null,
          sourceType: kind,
        ),
      );
    }
    if (offences.isNotEmpty)
      add('sections', offences.join(', '), offenceRaw.join('\n'), offenceStart);
    return _NcrbPage(
      kind,
      rows,
      number,
      year,
      station,
      accusedTable,
      witnessTable,
      columns,
      lastSerial,
      unresolvedRows: unresolved,
      personTableLines: Set.unmodifiable(personTableLines),
    );
  }
}
);
  static final _flatLabel = RegExp(
    r'(?:^|\s)(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?|वर्तमान\s+पता|स्थायी\s+पता|पता|present\s+address|permanent\s+address|address|निवासी|mobile(?:\s*(?:no\.?|number))?|मोबाइल(?:\s*(?:नं\.?|नंबर))?|phone(?:\s+number)?|PNO)\s*[:：]\s*',
    caseSensitive: false,
  );
  static final _numberedAddress = RegExp(r'\s+1[.)]\s+');

  static ({int serial, OcrCandidate candidate})? _flatPerson(
    String raw, String group, String kind, int page, int line,
    {required bool uncertain},
  ) {
    final row = _flatSerial.firstMatch(raw);
    if (row == null) return null;
    final serial = int.parse(PrintedOcrParser.digits(row.group(1)!));
    if (serial < 1) return null;
    final body = row.group(2)!;
    final labels = _flatLabel.allMatches(body).toList();
    // Never split an unlabelled stream into guessed names and addresses.
    if (labels.isEmpty) return null;
    final nameText = norm(body.substring(0, labels.first.start));
    final pno = LegalAliasParser.pno(nameText);
    final name = LegalAliasParser.withoutPno(nameText);
    if (name.isEmpty || !PrintedOcrParser._nameOnly(name) ||
        RegExp(r'\b(?:name|alias|relative|serial)\b|क्रमांक|अज्ञात', caseSensitive: false).hasMatch(name)) return null;
    String? relative, relationship, address, phone, explicitPno;
    var conflictingRelative = false, conflictingAddress = false,
        conflictingPhone = false, conflictingPno = false;
    for (var i = 0; i < labels.length; i++) {
      final marker = labels[i].group(1)!.toLowerCase();
      var value = norm(body.substring(labels[i].end,
          i + 1 < labels.length ? labels[i + 1].start : body.length));
      if (RegExp(r'^(?:पिता|पति|father|husband)', caseSensitive: false).hasMatch(marker)) {
        // The printed Present Address column often begins with "1." even
        // when the OCR lost the column gutter. Do not join later unlabelled
        // lines: a wrapped relative name may be interleaved with the address.
        final addressStart = _numberedAddress.firstMatch(value);
        if (addressStart != null) {
          final part = value.substring(addressStart.end).trim();
          if (part.isNotEmpty && part.length <= 300) {
            if (address != null && address != part) conflictingAddress = true;
            address ??= part;
          }
          value = value.substring(0, addressStart.start).trim();
        } else if (RegExp(r'^1[.)]\s+').hasMatch(value)) {
          final part = value.replaceFirst(RegExp(r'^1[.)]\s+'), '').trim();
          if (part.isNotEmpty && part.length <= 300) {
            if (address != null && address != part) conflictingAddress = true;
            address ??= part;
          }
          value = '';
        }
        if (value.isNotEmpty && PrintedOcrParser._nameOnly(value)) {
          final relation = RegExp(r'^(?:पति|husband)', caseSensitive: false).hasMatch(marker) ? 'पति' : 'पिता';
          if (relative != null && (relative != value || relationship != relation)) conflictingRelative = true;
          relative ??= value;
          relationship ??= relation;
        }
      } else if (RegExp(r'^(?:mobile|phone|मोबाइल)', caseSensitive: false).hasMatch(marker)) {
        final number = RegExp(r'^(?:\+?91[\s-]?)?([6-9]\d{9})
    List<String> lines,
    int index,
  ) {
    var joined = '';
    for (var count = 1; count <= 3 && index + count <= lines.length; count++) {
      final line = PrintedOcrParser.digits(norm(lines[index + count - 1]));
      // A column/table row is never part of a wrapped section heading.
      if (line.contains('|') || line.contains('\t') || line.isEmpty) break;
      joined = norm('$joined $line');
      if (_witness.hasMatch(joined)) return (group: 'witness', consumed: count);
      if (_accused.hasMatch(joined)) return (group: 'accused', consumed: count);
    }
    return null;
  }

  static _NcrbPage parse(
    String text,
    int page, {
    _NcrbPage? previous,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) {
    final hasFormMarker = _charge.hasMatch(text) || _fir.hasMatch(text);
    final kind = _closure.hasMatch(text)
        ? ''
        : _charge.hasMatch(text)
        ? 'charge_sheet'
        : _fir.hasMatch(text)
        ? 'fir'
        : '';
    final rows = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? number, year, station;
    String? group = switch (hint) {
      OcrDocumentHint.witnessList => 'witness',
      OcrDocumentHint.accusedList => 'accused',
      OcrDocumentHint.automatic => null,
    };
    List<String>? columns;
    var accusedTable = false, witnessTable = false;
    int? lastSerial;
    final offences = <String>[];
    final offenceRaw = <String>[];
    var offenceStart = 0;
    var offenceTable = false;
    var chargeDateContext = false;
    var unresolved = 0;
    final personTableLines = <int>{};
    var headingLines = <int>{};
    void add(String key, String value, String raw, int line) {
      if (value.trim().isNotEmpty)
        rows.add(
          OcrCandidate(
            key,
            value.trim(),
            raw,
            line,
            page: page,
            sourceType: kind,
          ),
        );
    }

    // Only a form marker plus consecutive row numbering and the previous
    // explicit table schema permit a headerless continuation.
    if (kind.isNotEmpty &&
        !_number.hasMatch(text) &&
        previous?.kind == kind &&
        previous?.columns != null &&
        previous?.serial != null) {
      final prior = previous!;
      final matches = lines
          .map(cells)
          .where(
            (c) =>
                c.length == prior.columns!.length &&
                _serial.hasMatch(PrintedOcrParser.digits(c.first)),
          );
      final firstRow = matches.isEmpty ? null : matches.first;
      if (firstRow != null &&
          int.tryParse(
                PrintedOcrParser.digits(firstRow.first)
                    .replaceAll(RegExp(r'[.)]'), ''),
              ) ==
              prior.serial! + 1) {
        columns = prior.columns;
        lastSerial = prior.serial;
        group = prior.witnessTable
            ? 'witness'
            : prior.accusedTable
            ? 'accused'
            : null;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim(),
          line = PrintedOcrParser.digits(lines[i].trim());
      if (line.isEmpty) continue;
      final cnr = _cnr.firstMatch(line);
      if (cnr != null) {
        add(
          'cnr',
          cnr.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
          raw,
          i + 1,
        );
        continue;
      }
      final reg = _reg.firstMatch(line);
      if (reg != null) {
        add('case_no', reg.group(1)!, raw, i + 1);
        continue;
      }
      final heading = _headingAt(lines, i);
      if ((heading != null || cells(raw).length == 1) &&
          _excluded.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      if (heading != null) {
        group = heading.group;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        columns = null;
        lastSerial = null;
        headingLines = {
          for (var offset = 0; offset < heading.consumed; offset++)
            i + offset + 1,
        };
        i += heading.consumed - 1;
        continue;
      }
      if (cells(raw).length == 1 && _stop.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      // A standalone witness sheet has no case-level form context. It may
      // still contain a fully labelled table or a user-selected table type.
      if (!hasFormMarker && group == null) continue;
      final n = columns == null ? _number.firstMatch(line) : null;
      final y = columns == null ? _year.firstMatch(line) : null;
      if (n != null) {
        number = n.group(1);
        add('crime_no', number!, raw, i + 1);
        if (n.group(2) != null) {
          year = n.group(2);
          add('year', year!, raw, i + 1);
        }
      }
      if (y != null) {
        year = y.group(1) ?? y.group(2);
        add('year', year!, raw, i + 1);
      }
      final ps = columns == null ? _station.firstMatch(raw) : null;
      final district = columns == null ? _district.firstMatch(raw) : null;
      final court = columns == null ? _court.firstMatch(raw) : null;
      if (ps != null) {
        station = norm(ps.group(1)!.split(RegExp(r'\s{2,}')).first);
        add('thana', station, raw, i + 1);
      }
      if (district != null)
        add(
          'district',
          district.group(1)!.split(RegExp(r'\s{2,}')).first,
          raw,
          i + 1,
        );
      if (court != null)
        add(
          'court',
          court
              .group(1)!
              .replaceFirst(RegExp(r'\s*\(के न्यायालय में\)\s*$'), ''),
          raw,
          i + 1,
        );
      if (n != null ||
          y != null ||
          ps != null ||
          district != null ||
          court != null)
        continue;
      if (columns == null &&
          kind == 'charge_sheet' &&
          RegExp(
            r'final\s+report\s*/\s*charge\s*sheet\s*no|charge\s*sheet\s*no',
            caseSensitive: false,
          ).hasMatch(line)) {
        chargeDateContext = true;
        continue;
      }
      if (chargeDateContext) {
        final d = _date.firstMatch(line);
        if (d != null) {
          final parsed = PrintedOcrParser.date(
            d.group(1)!.replaceAll('.', '/'),
          );
          if (parsed != null) add('chargesheet_date', parsed, raw, i + 1);
          chargeDateContext = false;
          continue;
        }
        chargeDateContext = false;
      }
      if (RegExp(r'(?:acts|अधिनियम)', caseSensitive: false).hasMatch(line) &&
          RegExp(r'(?:sections|धारा)', caseSensitive: false).hasMatch(line)) {
        offenceTable = true;
        group = null;
        columns = null;
        continue;
      }
      if (offenceTable) {
        final c = cells(line);
        if (c.length == 3 &&
            _serial.hasMatch(c[0]) &&
            _section.hasMatch(c[2]) &&
            c[1].isNotEmpty) {
          if (offences.isEmpty) offenceStart = i + 1;
          final act = norm(c[1]);
          offences.add(c[2] + ' (' + act + ')');
          offenceRaw.add(raw);
          continue;
        }
        offenceTable = false;
      }
      if (group == null) continue;
      final foundHeader = _headerAt(lines, i);
      final c = cells(raw);
      if (foundHeader == null && c.length >= 3 && header(c.first) == 'serial') {
        // A changed or damaged header invalidates the old mapping. A damaged
        // data row below an unchanged header can be skipped independently.
        if (columns != null) personTableLines.add(i + 1);
        columns = null;
        lastSerial = null;
        continue;
      }
      if (foundHeader != null) {
        columns = foundHeader.columns;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        personTableLines.addAll(headingLines);
        for (var offset = 0; offset < foundHeader.consumed; offset++) {
          personTableLines.add(i + offset + 1);
        }
        i += foundHeader.consumed - 1;
        continue;
      }
      final schema = columns;
      if (schema == null) continue;
      personTableLines.add(i + 1);
      // NCRB prints a separate row of column numbers below the headings.
      if (c.length == schema.length &&
          c.every(
            (value) =>
                RegExp(r'^\(?\d{1,2}\)?$')
                    .hasMatch(PrintedOcrParser.digits(value)),
          ))
        continue;
      if (c.length != schema.length) {
        if (c.isNotEmpty && _serial.hasMatch(PrintedOcrParser.digits(c.first)))
          unresolved++;
        continue;
      }
      final row = Map<String, String>.fromIterables(schema, c);
      final seq = int.tryParse(
        PrintedOcrParser.digits(row['serial'] ?? '')
            .replaceAll(RegExp(r'[.)]'), ''),
      );
      if (seq == null || seq < 1 || (lastSerial != null && seq <= lastSerial)) {
        if (seq != null || c.skip(1).any((value) => value.isNotEmpty))
          unresolved++;
        continue;
      }
      lastSerial = seq;
      var name = norm(row['name'] ?? '');
      if (LegalAliasParser.pnoPattern.allMatches(name).length > 1) {
        unresolved++;
        continue;
      }
      final pno =
          LegalAliasParser.pno(name) ??
          LegalAliasParser.pno('PNO ' + (row['pno'] ?? ''));
      name = LegalAliasParser.withoutPno(name);
      final contactText = PrintedOcrParser.digits(row['phone'] ?? name);
      final mobileMatches = _phone.allMatches(contactText).toList();
      final phone = mobileMatches.length == 1
          ? mobileMatches.single.group(1)
          : null;
      if (row['phone'] == null && phone != null) {
        // Digit normalization preserves UTF-16 length; remove only the phone
        // by its offsets so a printed उ०नि० prefix retains its spelling.
        final match = mobileMatches.single;
        name = norm(
          '${name.substring(0, match.start)} ${name.substring(match.end)}'
              .replaceAll(
                RegExp(
                  r'(?:\b(?:mob(?:ile)?|phone)\s*(?:no\.?)?|मोबाइल)\s*[:：.-]?\s*$',
                  caseSensitive: false,
                ),
                '',
              ),
        );
      }
      if (!PrintedOcrParser._nameOnly(name)) {
        unresolved++;
        continue;
      }
      String supplied(String? value) {
        final clean = norm(value ?? '');
        return RegExp(r'^[-–—]+$').hasMatch(clean) ? '' : clean;
      }

      final relativeRaw = supplied(
        row['relative'] ?? row['father'] ?? row['husband'],
      );
      final relativeMatch = RegExp(
        r'^(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?)(?:\s*[:：\-–]\s*|\s+)(.*)$',
        caseSensitive: false,
      ).firstMatch(relativeRaw);
      final relative = supplied(relativeMatch?.group(2) ?? relativeRaw);
      final relationship = relative.isEmpty
          ? null
          : relativeMatch == null
          ? (row['father'] != null
                ? 'पिता'
                : row['husband'] != null
                ? 'पति'
                : null)
          : RegExp(
              r'^(?:पति|husband)',
              caseSensitive: false,
            ).hasMatch(relativeMatch.group(1)!)
          ? 'पति'
          : 'पिता';
      final address = supplied(row['address']).replaceFirst(
        RegExp(r'^(?:निवासी|नि[०0.]|r/o)\s*[:：]?\s+', caseSensitive: false),
        '',
      );
      final identity = LegalPersonIdentity(
        name: name,
        relativeName: relative.isEmpty ? null : relative,
        relationship: relationship,
        residence: address.isEmpty ? null : address,
      );
      rows.add(
        OcrCandidate(
          group,
          name,
          raw,
          i + 1,
          page: page,
          identity: identity,
          phone: group == 'witness' ? phone : null,
          pno: group == 'witness' ? pno : null,
          role: group == 'witness' && (row['role'] ?? '').isNotEmpty
              ? row['role']
              : null,
          sourceType: kind,
        ),
      );
    }
    if (offences.isNotEmpty)
      add('sections', offences.join(', '), offenceRaw.join('\n'), offenceStart);
    return _NcrbPage(
      kind,
      rows,
      number,
      year,
      station,
      accusedTable,
      witnessTable,
      columns,
      lastSerial,
      unresolvedRows: unresolved,
      personTableLines: Set.unmodifiable(personTableLines),
    );
  }
}
).firstMatch(PrintedOcrParser.digits(value))?.group(1);
        if (number != null) {
          if (phone != null && phone != number) conflictingPhone = true;
          phone ??= number;
        }
      } else if (marker == 'pno') {
        final number = LegalAliasParser.pno('PNO $value');
        if (number != null) {
          if (explicitPno != null && explicitPno != number) conflictingPno = true;
          explicitPno ??= number;
        }
      } else if (value.isNotEmpty && value.length <= 300 &&
          !RegExp(r'^[-–—]+
    List<String> lines,
    int index,
  ) {
    var joined = '';
    for (var count = 1; count <= 3 && index + count <= lines.length; count++) {
      final line = PrintedOcrParser.digits(norm(lines[index + count - 1]));
      // A column/table row is never part of a wrapped section heading.
      if (line.contains('|') || line.contains('\t') || line.isEmpty) break;
      joined = norm('$joined $line');
      if (_witness.hasMatch(joined)) return (group: 'witness', consumed: count);
      if (_accused.hasMatch(joined)) return (group: 'accused', consumed: count);
    }
    return null;
  }

  static _NcrbPage parse(
    String text,
    int page, {
    _NcrbPage? previous,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) {
    final hasFormMarker = _charge.hasMatch(text) || _fir.hasMatch(text);
    final kind = _closure.hasMatch(text)
        ? ''
        : _charge.hasMatch(text)
        ? 'charge_sheet'
        : _fir.hasMatch(text)
        ? 'fir'
        : '';
    final rows = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? number, year, station;
    String? group = switch (hint) {
      OcrDocumentHint.witnessList => 'witness',
      OcrDocumentHint.accusedList => 'accused',
      OcrDocumentHint.automatic => null,
    };
    List<String>? columns;
    var accusedTable = false, witnessTable = false;
    int? lastSerial;
    final offences = <String>[];
    final offenceRaw = <String>[];
    var offenceStart = 0;
    var offenceTable = false;
    var chargeDateContext = false;
    var unresolved = 0;
    final personTableLines = <int>{};
    var headingLines = <int>{};
    void add(String key, String value, String raw, int line) {
      if (value.trim().isNotEmpty)
        rows.add(
          OcrCandidate(
            key,
            value.trim(),
            raw,
            line,
            page: page,
            sourceType: kind,
          ),
        );
    }

    // Only a form marker plus consecutive row numbering and the previous
    // explicit table schema permit a headerless continuation.
    if (kind.isNotEmpty &&
        !_number.hasMatch(text) &&
        previous?.kind == kind &&
        previous?.columns != null &&
        previous?.serial != null) {
      final prior = previous!;
      final matches = lines
          .map(cells)
          .where(
            (c) =>
                c.length == prior.columns!.length &&
                _serial.hasMatch(PrintedOcrParser.digits(c.first)),
          );
      final firstRow = matches.isEmpty ? null : matches.first;
      if (firstRow != null &&
          int.tryParse(
                PrintedOcrParser.digits(firstRow.first)
                    .replaceAll(RegExp(r'[.)]'), ''),
              ) ==
              prior.serial! + 1) {
        columns = prior.columns;
        lastSerial = prior.serial;
        group = prior.witnessTable
            ? 'witness'
            : prior.accusedTable
            ? 'accused'
            : null;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim(),
          line = PrintedOcrParser.digits(lines[i].trim());
      if (line.isEmpty) continue;
      final cnr = _cnr.firstMatch(line);
      if (cnr != null) {
        add(
          'cnr',
          cnr.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
          raw,
          i + 1,
        );
        continue;
      }
      final reg = _reg.firstMatch(line);
      if (reg != null) {
        add('case_no', reg.group(1)!, raw, i + 1);
        continue;
      }
      final heading = _headingAt(lines, i);
      if ((heading != null || cells(raw).length == 1) &&
          _excluded.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      if (heading != null) {
        group = heading.group;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        columns = null;
        lastSerial = null;
        headingLines = {
          for (var offset = 0; offset < heading.consumed; offset++)
            i + offset + 1,
        };
        i += heading.consumed - 1;
        continue;
      }
      if (cells(raw).length == 1 && _stop.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      // A standalone witness sheet has no case-level form context. It may
      // still contain a fully labelled table or a user-selected table type.
      if (!hasFormMarker && group == null) continue;
      final n = columns == null ? _number.firstMatch(line) : null;
      final y = columns == null ? _year.firstMatch(line) : null;
      if (n != null) {
        number = n.group(1);
        add('crime_no', number!, raw, i + 1);
        if (n.group(2) != null) {
          year = n.group(2);
          add('year', year!, raw, i + 1);
        }
      }
      if (y != null) {
        year = y.group(1) ?? y.group(2);
        add('year', year!, raw, i + 1);
      }
      final ps = columns == null ? _station.firstMatch(raw) : null;
      final district = columns == null ? _district.firstMatch(raw) : null;
      final court = columns == null ? _court.firstMatch(raw) : null;
      if (ps != null) {
        station = norm(ps.group(1)!.split(RegExp(r'\s{2,}')).first);
        add('thana', station, raw, i + 1);
      }
      if (district != null)
        add(
          'district',
          district.group(1)!.split(RegExp(r'\s{2,}')).first,
          raw,
          i + 1,
        );
      if (court != null)
        add(
          'court',
          court
              .group(1)!
              .replaceFirst(RegExp(r'\s*\(के न्यायालय में\)\s*$'), ''),
          raw,
          i + 1,
        );
      if (n != null ||
          y != null ||
          ps != null ||
          district != null ||
          court != null)
        continue;
      if (columns == null &&
          kind == 'charge_sheet' &&
          RegExp(
            r'final\s+report\s*/\s*charge\s*sheet\s*no|charge\s*sheet\s*no',
            caseSensitive: false,
          ).hasMatch(line)) {
        chargeDateContext = true;
        continue;
      }
      if (chargeDateContext) {
        final d = _date.firstMatch(line);
        if (d != null) {
          final parsed = PrintedOcrParser.date(
            d.group(1)!.replaceAll('.', '/'),
          );
          if (parsed != null) add('chargesheet_date', parsed, raw, i + 1);
          chargeDateContext = false;
          continue;
        }
        chargeDateContext = false;
      }
      if (RegExp(r'(?:acts|अधिनियम)', caseSensitive: false).hasMatch(line) &&
          RegExp(r'(?:sections|धारा)', caseSensitive: false).hasMatch(line)) {
        offenceTable = true;
        group = null;
        columns = null;
        continue;
      }
      if (offenceTable) {
        final c = cells(line);
        if (c.length == 3 &&
            _serial.hasMatch(c[0]) &&
            _section.hasMatch(c[2]) &&
            c[1].isNotEmpty) {
          if (offences.isEmpty) offenceStart = i + 1;
          final act = norm(c[1]);
          offences.add(c[2] + ' (' + act + ')');
          offenceRaw.add(raw);
          continue;
        }
        offenceTable = false;
      }
      if (group == null) continue;
      final foundHeader = _headerAt(lines, i);
      final c = cells(raw);
      if (foundHeader == null && c.length >= 3 && header(c.first) == 'serial') {
        // A changed or damaged header invalidates the old mapping. A damaged
        // data row below an unchanged header can be skipped independently.
        if (columns != null) personTableLines.add(i + 1);
        columns = null;
        lastSerial = null;
        continue;
      }
      if (foundHeader != null) {
        columns = foundHeader.columns;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        personTableLines.addAll(headingLines);
        for (var offset = 0; offset < foundHeader.consumed; offset++) {
          personTableLines.add(i + offset + 1);
        }
        i += foundHeader.consumed - 1;
        continue;
      }
      final schema = columns;
      if (schema == null) continue;
      personTableLines.add(i + 1);
      // NCRB prints a separate row of column numbers below the headings.
      if (c.length == schema.length &&
          c.every(
            (value) =>
                RegExp(r'^\(?\d{1,2}\)?$')
                    .hasMatch(PrintedOcrParser.digits(value)),
          ))
        continue;
      if (c.length != schema.length) {
        if (c.isNotEmpty && _serial.hasMatch(PrintedOcrParser.digits(c.first)))
          unresolved++;
        continue;
      }
      final row = Map<String, String>.fromIterables(schema, c);
      final seq = int.tryParse(
        PrintedOcrParser.digits(row['serial'] ?? '')
            .replaceAll(RegExp(r'[.)]'), ''),
      );
      if (seq == null || seq < 1 || (lastSerial != null && seq <= lastSerial)) {
        if (seq != null || c.skip(1).any((value) => value.isNotEmpty))
          unresolved++;
        continue;
      }
      lastSerial = seq;
      var name = norm(row['name'] ?? '');
      if (LegalAliasParser.pnoPattern.allMatches(name).length > 1) {
        unresolved++;
        continue;
      }
      final pno =
          LegalAliasParser.pno(name) ??
          LegalAliasParser.pno('PNO ' + (row['pno'] ?? ''));
      name = LegalAliasParser.withoutPno(name);
      final contactText = PrintedOcrParser.digits(row['phone'] ?? name);
      final mobileMatches = _phone.allMatches(contactText).toList();
      final phone = mobileMatches.length == 1
          ? mobileMatches.single.group(1)
          : null;
      if (row['phone'] == null && phone != null) {
        // Digit normalization preserves UTF-16 length; remove only the phone
        // by its offsets so a printed उ०नि० prefix retains its spelling.
        final match = mobileMatches.single;
        name = norm(
          '${name.substring(0, match.start)} ${name.substring(match.end)}'
              .replaceAll(
                RegExp(
                  r'(?:\b(?:mob(?:ile)?|phone)\s*(?:no\.?)?|मोबाइल)\s*[:：.-]?\s*$',
                  caseSensitive: false,
                ),
                '',
              ),
        );
      }
      if (!PrintedOcrParser._nameOnly(name)) {
        unresolved++;
        continue;
      }
      String supplied(String? value) {
        final clean = norm(value ?? '');
        return RegExp(r'^[-–—]+$').hasMatch(clean) ? '' : clean;
      }

      final relativeRaw = supplied(
        row['relative'] ?? row['father'] ?? row['husband'],
      );
      final relativeMatch = RegExp(
        r'^(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?)(?:\s*[:：\-–]\s*|\s+)(.*)$',
        caseSensitive: false,
      ).firstMatch(relativeRaw);
      final relative = supplied(relativeMatch?.group(2) ?? relativeRaw);
      final relationship = relative.isEmpty
          ? null
          : relativeMatch == null
          ? (row['father'] != null
                ? 'पिता'
                : row['husband'] != null
                ? 'पति'
                : null)
          : RegExp(
              r'^(?:पति|husband)',
              caseSensitive: false,
            ).hasMatch(relativeMatch.group(1)!)
          ? 'पति'
          : 'पिता';
      final address = supplied(row['address']).replaceFirst(
        RegExp(r'^(?:निवासी|नि[०0.]|r/o)\s*[:：]?\s+', caseSensitive: false),
        '',
      );
      final identity = LegalPersonIdentity(
        name: name,
        relativeName: relative.isEmpty ? null : relative,
        relationship: relationship,
        residence: address.isEmpty ? null : address,
      );
      rows.add(
        OcrCandidate(
          group,
          name,
          raw,
          i + 1,
          page: page,
          identity: identity,
          phone: group == 'witness' ? phone : null,
          pno: group == 'witness' ? pno : null,
          role: group == 'witness' && (row['role'] ?? '').isNotEmpty
              ? row['role']
              : null,
          sourceType: kind,
        ),
      );
    }
    if (offences.isNotEmpty)
      add('sections', offences.join(', '), offenceRaw.join('\n'), offenceStart);
    return _NcrbPage(
      kind,
      rows,
      number,
      year,
      station,
      accusedTable,
      witnessTable,
      columns,
      lastSerial,
      unresolvedRows: unresolved,
      personTableLines: Set.unmodifiable(personTableLines),
    );
  }
}
).hasMatch(value)) {
        if (address != null && address != value) conflictingAddress = true;
        address ??= value;
      }
    }
    if (conflictingRelative || uncertain) { relative = null; relationship = null; }
    if (conflictingAddress || uncertain) address = null;
    if (conflictingPhone) phone = null;
    if (conflictingPno || (pno != null && explicitPno != null && pno != explicitPno)) explicitPno = null;
    else explicitPno ??= pno;
    return (serial: serial, candidate: OcrCandidate(
      group, name, raw, line, page: page, sourceType: kind,
      identity: LegalPersonIdentity(name: name, relationship: relationship,
        relativeName: relative, residence: address),
      phone: group == 'witness' ? phone : null,
      pno: group == 'witness' ? explicitPno : null,
    ));
  }

  static ({String group, int consumed})? _headingAt(
    List<String> lines,
    int index,
  ) {
    var joined = '';
    for (var count = 1; count <= 3 && index + count <= lines.length; count++) {
      final line = PrintedOcrParser.digits(norm(lines[index + count - 1]));
      // A column/table row is never part of a wrapped section heading.
      if (line.contains('|') || line.contains('\t') || line.isEmpty) break;
      joined = norm('$joined $line');
      if (_witness.hasMatch(joined)) return (group: 'witness', consumed: count);
      if (_accused.hasMatch(joined)) return (group: 'accused', consumed: count);
    }
    return null;
  }

  static _NcrbPage parse(
    String text,
    int page, {
    _NcrbPage? previous,
    OcrDocumentHint hint = OcrDocumentHint.automatic,
  }) {
    final hasFormMarker = _charge.hasMatch(text) || _fir.hasMatch(text);
    final kind = _closure.hasMatch(text)
        ? ''
        : _charge.hasMatch(text)
        ? 'charge_sheet'
        : _fir.hasMatch(text)
        ? 'fir'
        : '';
    final rows = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? number, year, station;
    String? group = switch (hint) {
      OcrDocumentHint.witnessList => 'witness',
      OcrDocumentHint.accusedList => 'accused',
      OcrDocumentHint.automatic => null,
    };
    List<String>? columns;
    var accusedTable = false, witnessTable = false;
    int? lastSerial;
    final offences = <String>[];
    final offenceRaw = <String>[];
    var offenceStart = 0;
    var offenceTable = false;
    var chargeDateContext = false;
    var unresolved = 0;
    final personTableLines = <int>{};
    var headingLines = <int>{};
    void add(String key, String value, String raw, int line) {
      if (value.trim().isNotEmpty)
        rows.add(
          OcrCandidate(
            key,
            value.trim(),
            raw,
            line,
            page: page,
            sourceType: kind,
          ),
        );
    }

    // Only a form marker plus consecutive row numbering and the previous
    // explicit table schema permit a headerless continuation.
    if (kind.isNotEmpty &&
        !_number.hasMatch(text) &&
        previous?.kind == kind &&
        previous?.columns != null &&
        previous?.serial != null) {
      final prior = previous!;
      final matches = lines
          .map(cells)
          .where(
            (c) =>
                c.length == prior.columns!.length &&
                _serial.hasMatch(PrintedOcrParser.digits(c.first)),
          );
      final firstRow = matches.isEmpty ? null : matches.first;
      if (firstRow != null &&
          int.tryParse(
                PrintedOcrParser.digits(firstRow.first)
                    .replaceAll(RegExp(r'[.)]'), ''),
              ) ==
              prior.serial! + 1) {
        columns = prior.columns;
        lastSerial = prior.serial;
        group = prior.witnessTable
            ? 'witness'
            : prior.accusedTable
            ? 'accused'
            : null;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim(),
          line = PrintedOcrParser.digits(lines[i].trim());
      if (line.isEmpty) continue;
      final cnr = _cnr.firstMatch(line);
      if (cnr != null) {
        add(
          'cnr',
          cnr.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
          raw,
          i + 1,
        );
        continue;
      }
      final reg = _reg.firstMatch(line);
      if (reg != null) {
        add('case_no', reg.group(1)!, raw, i + 1);
        continue;
      }
      final heading = _headingAt(lines, i);
      if ((heading != null || cells(raw).length == 1) &&
          _excluded.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      if (heading != null) {
        group = heading.group;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        columns = null;
        lastSerial = null;
        headingLines = {
          for (var offset = 0; offset < heading.consumed; offset++)
            i + offset + 1,
        };
        i += heading.consumed - 1;
        continue;
      }
      if (cells(raw).length == 1 && _stop.hasMatch(line)) {
        group = null;
        columns = null;
        lastSerial = null;
        witnessTable = false;
        accusedTable = false;
        headingLines = {};
        continue;
      }
      // A standalone witness sheet has no case-level form context. It may
      // still contain a fully labelled table or a user-selected table type.
      if (!hasFormMarker && group == null) continue;
      final n = columns == null ? _number.firstMatch(line) : null;
      final y = columns == null ? _year.firstMatch(line) : null;
      if (n != null) {
        number = n.group(1);
        add('crime_no', number!, raw, i + 1);
        if (n.group(2) != null) {
          year = n.group(2);
          add('year', year!, raw, i + 1);
        }
      }
      if (y != null) {
        year = y.group(1) ?? y.group(2);
        add('year', year!, raw, i + 1);
      }
      final ps = columns == null ? _station.firstMatch(raw) : null;
      final district = columns == null ? _district.firstMatch(raw) : null;
      final court = columns == null ? _court.firstMatch(raw) : null;
      if (ps != null) {
        station = norm(ps.group(1)!.split(RegExp(r'\s{2,}')).first);
        add('thana', station, raw, i + 1);
      }
      if (district != null)
        add(
          'district',
          district.group(1)!.split(RegExp(r'\s{2,}')).first,
          raw,
          i + 1,
        );
      if (court != null)
        add(
          'court',
          court
              .group(1)!
              .replaceFirst(RegExp(r'\s*\(के न्यायालय में\)\s*$'), ''),
          raw,
          i + 1,
        );
      if (n != null ||
          y != null ||
          ps != null ||
          district != null ||
          court != null)
        continue;
      if (columns == null &&
          kind == 'charge_sheet' &&
          RegExp(
            r'final\s+report\s*/\s*charge\s*sheet\s*no|charge\s*sheet\s*no',
            caseSensitive: false,
          ).hasMatch(line)) {
        chargeDateContext = true;
        continue;
      }
      if (chargeDateContext) {
        final d = _date.firstMatch(line);
        if (d != null) {
          final parsed = PrintedOcrParser.date(
            d.group(1)!.replaceAll('.', '/'),
          );
          if (parsed != null) add('chargesheet_date', parsed, raw, i + 1);
          chargeDateContext = false;
          continue;
        }
        chargeDateContext = false;
      }
      if (RegExp(r'(?:acts|अधिनियम)', caseSensitive: false).hasMatch(line) &&
          RegExp(r'(?:sections|धारा)', caseSensitive: false).hasMatch(line)) {
        offenceTable = true;
        group = null;
        columns = null;
        continue;
      }
      if (offenceTable) {
        final c = cells(line);
        if (c.length == 3 &&
            _serial.hasMatch(c[0]) &&
            _section.hasMatch(c[2]) &&
            c[1].isNotEmpty) {
          if (offences.isEmpty) offenceStart = i + 1;
          final act = norm(c[1]);
          offences.add(c[2] + ' (' + act + ')');
          offenceRaw.add(raw);
          continue;
        }
        offenceTable = false;
      }
      if (group == null) continue;
      final foundHeader = _headerAt(lines, i);
      final c = cells(raw);
      if (foundHeader == null && c.length >= 3 && header(c.first) == 'serial') {
        // A changed or damaged header invalidates the old mapping. A damaged
        // data row below an unchanged header can be skipped independently.
        if (columns != null) personTableLines.add(i + 1);
        columns = null;
        lastSerial = null;
        continue;
      }
      if (foundHeader != null) {
        columns = foundHeader.columns;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
        personTableLines.addAll(headingLines);
        for (var offset = 0; offset < foundHeader.consumed; offset++) {
          personTableLines.add(i + offset + 1);
        }
        i += foundHeader.consumed - 1;
        continue;
      }
      final schema = columns;
      if (schema == null) continue;
      personTableLines.add(i + 1);
      // NCRB prints a separate row of column numbers below the headings.
      if (c.length == schema.length &&
          c.every(
            (value) =>
                RegExp(r'^\(?\d{1,2}\)?$')
                    .hasMatch(PrintedOcrParser.digits(value)),
          ))
        continue;
      if (c.length != schema.length) {
        if (c.isNotEmpty && _serial.hasMatch(PrintedOcrParser.digits(c.first)))
          unresolved++;
        continue;
      }
      final row = Map<String, String>.fromIterables(schema, c);
      final seq = int.tryParse(
        PrintedOcrParser.digits(row['serial'] ?? '')
            .replaceAll(RegExp(r'[.)]'), ''),
      );
      if (seq == null || seq < 1 || (lastSerial != null && seq <= lastSerial)) {
        if (seq != null || c.skip(1).any((value) => value.isNotEmpty))
          unresolved++;
        continue;
      }
      lastSerial = seq;
      var name = norm(row['name'] ?? '');
      if (LegalAliasParser.pnoPattern.allMatches(name).length > 1) {
        unresolved++;
        continue;
      }
      final pno =
          LegalAliasParser.pno(name) ??
          LegalAliasParser.pno('PNO ' + (row['pno'] ?? ''));
      name = LegalAliasParser.withoutPno(name);
      final contactText = PrintedOcrParser.digits(row['phone'] ?? name);
      final mobileMatches = _phone.allMatches(contactText).toList();
      final phone = mobileMatches.length == 1
          ? mobileMatches.single.group(1)
          : null;
      if (row['phone'] == null && phone != null) {
        // Digit normalization preserves UTF-16 length; remove only the phone
        // by its offsets so a printed उ०नि० prefix retains its spelling.
        final match = mobileMatches.single;
        name = norm(
          '${name.substring(0, match.start)} ${name.substring(match.end)}'
              .replaceAll(
                RegExp(
                  r'(?:\b(?:mob(?:ile)?|phone)\s*(?:no\.?)?|मोबाइल)\s*[:：.-]?\s*$',
                  caseSensitive: false,
                ),
                '',
              ),
        );
      }
      if (!PrintedOcrParser._nameOnly(name)) {
        unresolved++;
        continue;
      }
      String supplied(String? value) {
        final clean = norm(value ?? '');
        return RegExp(r'^[-–—]+$').hasMatch(clean) ? '' : clean;
      }

      final relativeRaw = supplied(
        row['relative'] ?? row['father'] ?? row['husband'],
      );
      final relativeMatch = RegExp(
        r'^(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?)(?:\s*[:：\-–]\s*|\s+)(.*)$',
        caseSensitive: false,
      ).firstMatch(relativeRaw);
      final relative = supplied(relativeMatch?.group(2) ?? relativeRaw);
      final relationship = relative.isEmpty
          ? null
          : relativeMatch == null
          ? (row['father'] != null
                ? 'पिता'
                : row['husband'] != null
                ? 'पति'
                : null)
          : RegExp(
              r'^(?:पति|husband)',
              caseSensitive: false,
            ).hasMatch(relativeMatch.group(1)!)
          ? 'पति'
          : 'पिता';
      final address = supplied(row['address']).replaceFirst(
        RegExp(r'^(?:निवासी|नि[०0.]|r/o)\s*[:：]?\s+', caseSensitive: false),
        '',
      );
      final identity = LegalPersonIdentity(
        name: name,
        relativeName: relative.isEmpty ? null : relative,
        relationship: relationship,
        residence: address.isEmpty ? null : address,
      );
      rows.add(
        OcrCandidate(
          group,
          name,
          raw,
          i + 1,
          page: page,
          identity: identity,
          phone: group == 'witness' ? phone : null,
          pno: group == 'witness' ? pno : null,
          role: group == 'witness' && (row['role'] ?? '').isNotEmpty
              ? row['role']
              : null,
          sourceType: kind,
        ),
      );
    }
    if (offences.isNotEmpty)
      add('sections', offences.join(', '), offenceRaw.join('\n'), offenceStart);
    return _NcrbPage(
      kind,
      rows,
      number,
      year,
      station,
      accusedTable,
      witnessTable,
      columns,
      lastSerial,
      unresolvedRows: unresolved,
      personTableLines: Set.unmodifiable(personTableLines),
    );
  }
}
