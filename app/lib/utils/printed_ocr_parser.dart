import 'dart:typed_data';

import 'legal_alias_parser.dart';

typedef OcrPageProgress = void Function(int completed, int total);

class OcrScanCancelled implements Exception {
  const OcrScanCancelled();
}

/// Local printed-text extraction. No inferred facts or database writes.
class OcrCandidate {
  final String key, value, rawLine;
  final int line;
  final String? phone, role;
  final int page;
  final int? continuedPage, continuedLine;
  final LegalPersonIdentity? identity;
  const OcrCandidate(this.key, this.value, this.rawLine, this.line, {this.phone, this.role, this.page = 1, this.identity, this.continuedPage, this.continuedLine});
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

class OcrDraft {
  final List<OcrCandidate> candidates;
  final String rawText;
  final int pageCount;
  final List<String> sourceDocuments;
  final int unresolvedPersonRows;
  final Set<String> repeatedPhotoDocuments;
  final Map<int, OcrPagePreview> previews;
  const OcrDraft(this.candidates, this.rawText, {
    this.pageCount = 1,
    this.sourceDocuments = const [],
    this.unresolvedPersonRows = 0,
    this.repeatedPhotoDocuments = const {},
    this.previews = const {},
  });

  OcrDraft withSourceDocuments(List<String> documents, {bool fromPhotos = false, Map<int, OcrPagePreview> previews = const {}}) {
    final seen = <String>{};
    final repeated = <String>{
      if (fromPhotos)
        for (final document in documents)
          if (!seen.add(document)) document,
    };
    return OcrDraft(candidates, rawText, pageCount: pageCount,
        sourceDocuments: List.unmodifiable(documents),
        unresolvedPersonRows: unresolvedPersonRows,
        repeatedPhotoDocuments: Set.unmodifiable(repeated), previews: Map.unmodifiable(previews));
  }
  bool hasConflict(String key) => candidates.where((c) => c.key == key)
      .map((c) => c.value).toSet().length > 1;
}

class PrintedOcrParser {
  static const labels = <String, String>{
    'case_no': 'मुकदमा संख्या', 'crime_no': 'अपराध संख्या',
    'year': 'अपराध वर्ष', 'cnr': 'CNR', 'thana': 'थाना',
    'sections': 'धारा', 'parties': 'पक्षकार', 'court': 'न्यायालय',
    'next_date': 'अग्रिम तिथि', 'officer': 'अभियोजन अधिकारी',
    'chargesheet_date': 'आरोपपत्र दिनांक', 'cognizance_date': 'संज्ञान दिनांक',
    'charge_date': 'आरोप गठन दिनांक', 'stage': 'केस स्टेज',
    'file_category': 'फाइल श्रेणी', 'witness': 'साक्षी का नाम',
    'accused': 'अभियुक्त का नाम',
    'chief_exam': 'मुख्य परीक्षा', 'cross_exam': 'जिरह',
    're_exam': 'पुनः परीक्षा', 'remaining_witnesses': 'शेष साक्षी',
    'next_action': 'अगली कार्यवाही', 'remarks': 'टिप्पणी',
    'disposal_note': 'निस्तारण विवरण',
    'district': 'जनपद (मैन्युअल जाँच)', 'complainant': 'वादी (मैन्युअल जाँच)',
    'investigator': 'विवेचक (मैन्युअल जाँच)', 'hearing_date': 'सुनवाई दिनांक (मैन्युअल जाँच)',
    'order_text': 'आदेश (मैन्युअल जाँच)', 'summons': 'समन (मैन्युअल जाँच)',
    'warrant': 'वारंट (मैन्युअल जाँच)', 'act': 'अधिनियम (मैन्युअल जाँच)',
    'order_no': 'आदेश संख्या (मैन्युअल जाँच)',
    'order_date': 'आदेश की तारीख (मैन्युअल जाँच)',
    'summons_no': 'समन संख्या (मैन्युअल जाँच)',
    'summons_date': 'समन जारी होने की तारीख (मैन्युअल जाँच)',
    'warrant_no': 'वारंट संख्या (मैन्युअल जाँच)',
    'warrant_date': 'वारंट जारी होने की तारीख (मैन्युअल जाँच)',
    'service_date': 'तामील की तारीख (मैन्युअल जाँच)',
  };
  static String digits(String text) => text.replaceAllMapped(
      RegExp(r'[०-९]'), (m) => String.fromCharCode(m.group(0)!.codeUnitAt(0) - 0x0966 + 0x30));

  static String? date(String input) {
    final value = digits(input.trim());
    final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(value);
    if (iso == null && dmy == null) return null;
    final y = int.parse(iso?.group(1) ?? dmy!.group(3)!);
    final m = int.parse(iso?.group(2) ?? dmy!.group(2)!);
    final d = int.parse(iso?.group(3) ?? dmy!.group(1)!);
    if (y < 1900 || y > 2100 || m < 1 || m > 12 || d < 1 || d > 31) return null;
    final parsed = DateTime(y, m, d);
    if (parsed.year != y || parsed.month != m || parsed.day != d) return null;
    return parsed.toIso8601String().substring(0, 10);
  }

  static bool _nameOnly(String value) => value.length <= 120 &&
      RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$').hasMatch(value) &&
      !RegExp(r'(?:पुत्र|पुत्री|पत्नी|निवासी|पता|मोबाइल|थाना|जनपद|विवेचक|धारा|दिनांक|\b(?:address|phone|father|son|wife|district)\b)', caseSensitive: false).hasMatch(value);

  static final _indentedPersonDetail = RegExp(
    r'^ +(?:पुत्री|पुत्र|पत्नी|निवासी|नि[०0.]|[swd]/o|r/o)(?=\s|[:：])',
    caseSensitive: false,
  );

  static final _numberedRow = RegExp(r'^([0-9०-९]{1,4})[.)।-]\s*(.+));
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|मु[०0.]?\s*(?:नं[०0.]?|सं[०0.]?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं[०0.]?)|(?:मु[०0.]?\s*)?अ[०0.]?\s*सं[०0.]?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|(?:तारीख|दिनांक)\s*पेशी|पेशी\s*(?:तिथि|तारीख|दिनांक)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|जिला|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    final summonsDocument = RegExp(r'(?:सम्?मन\s*साक्षी|साक्षी\s*सम्?मन|witness summons)', caseSensitive: false).hasMatch(text);
    final bailDocument = RegExp(r'(?:अग्रिम\s*जमानत|अग्रिम\s*ज़मानत|anticipatory bail)', caseSensitive: false).hasMatch(text);
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|नाम\s*पता\s*साक्षी|साक्षी\s*(?:का\s*)?नाम\s*(?:व\s*)?पता|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      // Only explicit document context permits these otherwise ambiguous labels.
      final courtLine = RegExp(r'^न्यायालय\s+(श्रीमान\s+.+|किशोर\s+न्याय\s+बोर्ड.*)
        final match = RegExp('^(?:${field.value})\\s*[:：\\-–—]\\s*(.+)\
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final original = raw.substring(match.start(1)).trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              original, raw, i + 1)) {
            unresolved++;
          }
        } else if (key == 'sections' && bailDocument) {
          // A standalone section on a bail application may be procedural.
          continue;
        } else if (value.length <= 500) {
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
).firstMatch(raw);
      final boardLine = summonsDocument
          ? RegExp(r'^(किशोर\s+न्याय\s+बोर्ड(?:[,\s].*)?)
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
).firstMatch(raw)
          : null;
      if (courtLine != null || boardLine != null) {
        add('court', (courtLine ?? boardLine)!.group(1)!, raw, i + 1);
        continue;
      }
      if (summonsDocument) {
        final party = RegExp(r'^बनाम\s*[:：\-–—]\s*(.+)
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
).firstMatch(raw);
        if (party != null) {
          if (!addPerson('accused', party.group(1)!, raw, i + 1)) unresolved++;
          continue;
        }
      }
      if (bailDocument) {
        // Do not confuse the procedural bail section with FIR offences.
        final fir = RegExp(r'^(?:\d+\s*[.)\-–]\s*)?(?:मु[०0.]?\s*अ[०0.]?\s*सं[०0.]?|अपराध\s*संख्या|FIR\s*(?:No\.?)?)\s*[:：\-–—]?\s*(\d+/\d{4})(?:\s+.*)?
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
, caseSensitive: false).firstMatch(line);
        if (fir != null) {
          final id = fir.group(1)!;
          add('crime_no', id, raw, i + 1);
          add('year', id.split('/').last, raw, i + 1);
          final sections = RegExp(r'धारा\s*[:：\-–—]?\s*([0-9][0-9,()/\s]*(?:IPC|BNS|आईपीसी|बीएनएस)?)', caseSensitive: false).firstMatch(line)?.group(1)?.trim();
          if (sections != null && sections.isNotEmpty) add('sections', sections, raw, i + 1);
          continue;
        }
        // An explicitly numbered applicant row with a relationship is evidence,
        // not a guess from a free-form paragraph.
        final applicant = _numberedRow.firstMatch(raw);
        if (applicant != null && LegalAliasParser.parse(applicant.group(2)!) != null &&
            RegExp(r'\s(?:पुत्र|पुत्री|पत्नी)\s').hasMatch(applicant.group(2)!)) {
          // Bail applicants are not necessarily accused. Keep them as parties.
          add('parties', applicant.group(2)!, raw, i + 1);
          continue;
        }
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
, caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
).firstMatch(raw);
      final boardLine = summonsDocument
          ? RegExp(r'^(किशोर\s+न्याय\s+बोर्ड(?:[,\s].*)?)
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
).firstMatch(raw)
          : null;
      if (courtLine != null || boardLine != null) {
        add('court', (courtLine ?? boardLine)!.group(1)!, raw, i + 1);
        continue;
      }
      if (summonsDocument) {
        final party = RegExp(r'^बनाम\s*[:：\-–—]\s*(.+)
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
).firstMatch(raw);
        if (party != null) {
          if (!addPerson('accused', party.group(1)!, raw, i + 1)) unresolved++;
          continue;
        }
      }
      if (bailDocument) {
        // Do not confuse the procedural bail section with FIR offences.
        final fir = RegExp(r'^(?:\d+\s*[.)\-–]\s*)?(?:मु[०0.]?\s*अ[०0.]?\s*सं[०0.]?|अपराध\s*संख्या|FIR\s*(?:No\.?)?)\s*[:：\-–—]?\s*(\d+/\d{4})(?:\s+.*)?
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
, caseSensitive: false).firstMatch(line);
        if (fir != null) {
          final id = fir.group(1)!;
          add('crime_no', id, raw, i + 1);
          add('year', id.split('/').last, raw, i + 1);
          final sections = RegExp(r'धारा\s*[:：\-–—]?\s*([0-9][0-9,()/\s]*(?:IPC|BNS|आईपीसी|बीएनएस)?)', caseSensitive: false).firstMatch(line)?.group(1)?.trim();
          if (sections != null && sections.isNotEmpty) add('sections', sections, raw, i + 1);
          continue;
        }
        // An explicitly numbered applicant row with a relationship is evidence,
        // not a guess from a free-form paragraph.
        final applicant = _numberedRow.firstMatch(raw);
        if (applicant != null && LegalAliasParser.parse(applicant.group(2)!) != null &&
            RegExp(r'\s(?:पुत्र|पुत्री|पत्नी)\s').hasMatch(applicant.group(2)!)) {
          // Bail applicants are not necessarily accused. Keep them as parties.
          add('parties', applicant.group(2)!, raw, i + 1);
          continue;
        }
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
);
  static final _continuedHeading = RegExp(
    r'^(?:जारी|क्रमशः|continued|(?:witness|accused) list continued)\s*[:：.]?$',
    caseSensitive: false,
  );

  static const maxPages = 20;
  static const maxTextChars = 200000;

  static OcrDraft parsePages(List<String> pages) {
    if (pages.isEmpty || pages.length > maxPages) {
      throw ArgumentError('OCR page count out of bounds');
    }
    if (pages.fold<int>(0, (sum, text) => sum + text.length) > maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    final all = <OcrCandidate>[];
    final raw = <String>[];
    ({String group, int serial})? previous;
    var unresolved = 0;
    for (var i = 0; i < pages.length; i++) {
      final input = pages[i];
      final lines = input.split(RegExp(r'\r?\n'));
      final prior = previous;
      if (prior != null && all.isNotEmpty && all.last.isPerson &&
          all.last.page == i && all.last.key == prior.group) {
        final heading = lines.indexWhere((line) => line.trim().isNotEmpty);
        if (heading >= 0 && _continuedHeading.hasMatch(lines[heading].trim())) {
          final otherGroup = prior.group == 'witness' ? 'accused' : 'witness';
          var next = heading + 1;
          while (next < lines.length && lines[next].trim().isEmpty) {
            next++;
          }
          if (next < lines.length && !lines[heading].trim().toLowerCase().startsWith(otherGroup)) {
            final continued = _numberedRow.firstMatch(lines[next].trim());
            final detail = continued?.group(2);
            final last = all.last;
            final firstRow = _numberedRow.firstMatch(last.rawLine.split('\n').first);
            if (continued != null && detail != null && firstRow != null &&
                int.parse(digits(continued.group(1)!)) == prior.serial &&
                _indentedPersonDetail.hasMatch(' $detail')) {
              final original = last.rawLine.replaceFirst(firstRow.group(0)!, firstRow.group(2)!);
              final identity = LegalAliasParser.parse(
                '${original.replaceAll("\n", " ")} $detail',
              );
              if (identity != null && identity.name == last.value) {
                all[all.length - 1] = OcrCandidate(
                  last.key, last.value, last.rawLine, last.line,
                  page: last.page, identity: identity, role: last.role, phone: last.phone,
                  continuedPage: i + 1, continuedLine: next + 1,
                );
                lines[next] = '';
              }
            }
          }
        }
      }
      final parsed = _parse(lines.join('\n'), previous: previous);
      final page = i + 1;
      previous = parsed.continuation;
      unresolved += parsed.draft.unresolvedPersonRows;
      raw.add('--- पृष्ठ $page ---\n$input');
      for (final c in parsed.draft.candidates) {
        all.add(OcrCandidate(c.key, c.value, c.rawLine, c.line,
            phone: c.phone, role: c.role, page: page, identity: c.identity));
      }
    }
    return OcrDraft(List.unmodifiable(all), raw.join('\n\n'),
        pageCount: pages.length, unresolvedPersonRows: unresolved);
  }

  static OcrDraft parse(String text) => _parse(text).draft;

  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
  }) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    int? serialAtPageEnd;
    var damagedTable = false;
    var unresolved = 0;
    var continuationHeading = -1;
    if (previous != null) {
      final first = lines.indexWhere((line) => line.trim().isNotEmpty);
      if (first >= 0 && _continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines.skip(first + 1).firstWhere(
          (line) => line.trim().isNotEmpty,
          orElse: () => '',
        );
        final serial = _numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) =>
        value.split(value.contains('|') ? '|' : tableSeparator).map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      if (const ['पिता का नाम', 'पति का नाम', 'father name', 'husband name'].contains(v)) return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v)) return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    bool addPerson(String key, String value, String raw, int line) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(OcrCandidate(key, identity.name, raw, line, identity: identity));
        return true;
      }
      if (_nameOnly(value)) {
        add(key, value, raw, line);
        return true;
      }
      return false;
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': r'अग्रिम\s*(?:तिथि|तारीख)|अगली\s*(?:तिथि|तारीख)|next\s*(?:hearing\s*)?date',
      'officer': r'अभियोजन\s*अधिकारी|prosecution\s*officer',
      'chargesheet_date': r'आरोपपत्र\s*(?:दिनांक|तिथि)|charge\s*sheet\s*date',
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि)|cognizance\s*date',
      'charge_date': r'आरोप\s*गठन\s*(?:दिनांक|तिथि)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'केस\s*स्टेज|case\s*stage',
      'file_category': r'फाइल\s*श्रेणी|फ़ाइल\s*श्रेणी|file\s*category',
      'witness': r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'शेष\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'अगली\s*कार्यवाही|next\s*action',
      'remarks': r'टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*विवरण|disposal\s*note',
      'district': r'जनपद|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
      'order_no': r'आदेश\s*(?:संख्या|सं\.?)|order\s*(?:no\.?|number)',
      'order_date': r'आदेश\s*(?:दिनांक|तिथि|तारीख)|order\s*date',
      'summons_no': r'समन\s*(?:संख्या|सं\.?)|summons\s*(?:no\.?|number)',
      'summons_date': r'समन\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|summons\s*(?:issue\s*)?date',
      'warrant_no': r'वारंट\s*(?:संख्या|सं\.?)|warrant\s*(?:no\.?|number)',
      'warrant_date': r'वारंट\s*(?:जारी\s*)?(?:दिनांक|तिथि|तारीख)|warrant\s*(?:issue\s*)?date',
      'service_date': r'तामील\s*(?:दिनांक|तिथि|तारीख)|service\s*date',
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable && header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            final father = row['पिता का नाम'] ?? row['father name'];
            final husband = row['पति का नाम'] ?? row['husband name'];
            String? field(String? value) =>
                value == null || value.isEmpty ? null : value;
            final relative = field(father) ?? field(husband);
            final address = field(row['address']);
            final station = field(row['station']);
            final district = field(row['district']);
            final identity = relative == null && address == null && station == null && district == null
                ? null
                : LegalPersonIdentity(
                    name: name, relativeName: relative, residence: address,
                    policeStation: station,
                    district: district == null ? null : LegalAliasParser.districtName(district) ?? district,
                  );
            if (_nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || _nameOnly(relative)) &&
                [address, station, district].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1, identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          if (header != null) {
            // A damaged table needs an explicit header before accepting more rows.
            unresolved++;
            damagedTable = true;
            continue;
          }
          group = null;
          columns = null;
          continue;
        }
        final row = _numberedRow.firstMatch(raw);
        if (columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              _indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          if (addPerson(group, personText, evidence, firstLine)) {
            serialAtPageEnd = int.parse(digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      for (final field in fields.entries) {
        final match = RegExp('^(?:${field.value})\\s*[:：]\\s*(.+)\$', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        final value = match.group(1)!.trim();
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$').firstMatch(id)?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value)) add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr)) add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          if (!addPerson(key,
              raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim(), raw, i + 1)) {
            unresolved++;
          }
        } else if (value.length <= 500) {
          final original = raw.substring(raw.indexOf(RegExp(r'[:：\-–—]')) + 1).trim();
          add(key, key == 'district' ? LegalAliasParser.districtName(original) ?? original : original, raw, i + 1);
        }
        break;
      }
    }
    return (
      draft: OcrDraft(
        List.unmodifiable(candidates),
        text,
        unresolvedPersonRows: unresolved,
      ),
      continuation: group != null && serialAtPageEnd != null
          ? (group: group, serial: serialAtPageEnd)
          : null,
    );
  }
}
