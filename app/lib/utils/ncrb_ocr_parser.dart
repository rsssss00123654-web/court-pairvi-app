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
  const _NcrbPage(this.kind, this.rows, this.number, this.year, this.station,
      this.accusedTable, this.witnessTable, this.columns, this.serial);
  String? get identity => number == null || year == null || station == null
      ? null : [number!.replaceFirst(RegExp(r'^0+(?=\d)'), ''), year, station!.replaceAll(RegExp(r'\s+'), '').toLowerCase()].join('|');
}

class _NcrbParser {
  static final _fir = RegExp(r'\bfirst\s+information\s+report\b|प्रथम\s+सूचना\s+रिपोर्ट|\bI\.?\s*I\.?\s*F\.?\s*[-–]?\s*I\b', caseSensitive: false);
  static final _charge = RegExp(r'\bfinal\s+form\s*/?\s*report\b|\bI\.?\s*I\.?\s*F\.?\s*[-–]?\s*V\b|अंतिम\s+फार्म\s*/?\s*रिपोर्ट', caseSensitive: false);
  static final _witness = RegExp(r'particulars\s+of\s+witnesses\s+to\s+be\s+examined|पूछताछ\s+किए\s+जाने\s+वाले\s+गवाहों|परीक्षित\s+किए\s+जाने\s+वाले\s+साक्षियों', caseSensitive: false);
  static final _accused = RegExp(r'details\s+of\s+known\s*/\s*suspected\s*/\s*unknown\s+accused|particulars\s+of\s+accused\s+persons|ज्ञात\s*/\s*संदिग्ध\s*/\s*अज्ञात\s+अभियुक्त', caseSensitive: false);
  static final _excluded = RegExp(r'not\s+charge\s*sheeted|आरोप\s*पत्र\s+नहीं|अभियुक्तों\s+का\s+विवरण\s+जिनके', caseSensitive: false);
  static final _stop = RegExp(r'reasons\s+for\s+delay|particulars\s+of\s+properties|brief\s+facts|result\s+of\s+laboratory|if\s+fir\s+is\s+false|crime\s+evidence|^\s*(?:14|15|16|17|18)[.)]\s+', caseSensitive: false);
  static final _number = RegExp(r'(?:\bFIR\s*No\.?|\bFIR\s*Number|प्र\.?\s*सू\.?\s*रि\.?\s*सं\.?)\s*(?:\([^)]*\))?\s*[:：\-–]\s*(\d{1,8})(?:\s*/\s*(\d{4}))?', caseSensitive: false);
  static final _year = RegExp(r'\bYear\s*(?:\([^)]*\))?\s*[:：\-–]\s*((?:19|20)\d{2})|वर्ष\s*[:：\-–]\s*((?:19|20)\d{2})', caseSensitive: false);
  static final _station = RegExp(r'^(?:\s*\d+[.)]\s*)?(?:P\.?\s*S\.?|Police\s+Station|थाना)\s*(?:\([^)]*\))?\s*[:：\-–]\s*([^\n|]+)', caseSensitive: false);
  static final _district = RegExp(r'^(?:\s*\d+[.)]\s*)?(?:District|जिला|जनपद)\s*(?:\([^)]*\))?\s*[:：\-–]\s*([^\n|]+)', caseSensitive: false);
  static final _court = RegExp(r'^IN\s+THE\s+COURT\s+OF\s*[:：\-–]\s*(.+)$', caseSensitive: false);
  static final _date = RegExp(r'^Date\s*(?:\([^)]*\))?\s*[:：\-–]\s*(\d{1,2}[/.-]\d{1,2}[/.-]\d{4})', caseSensitive: false);
  static final _cnr = RegExp(r'^(?:CNR\s*[:：\-–]?\s*)?([A-Z]{4}\s*(?:\d\s*){12})$', caseSensitive: false);
  static final _reg = RegExp(r'^Reg(?:istration)?\s*[:：\-–]\s*(\d+/\d{2,4})$', caseSensitive: false);
  static final _serial = RegExp(r'^\d{1,3}[.)]?$');
  static final _section = RegExp(r'^\d{1,4}(?:\([A-Za-z0-9]+\))*[A-Za-z]?(?:\s*[,/]\s*\d{1,4}(?:\([A-Za-z0-9]+\))*[A-Za-z]?)*$');
  static final _phone = RegExp(r'(?:^|[\s:/-])(?:\+?91[\s-]?)?([6-9]\d{9})(?=$|[\s,;/])');
  static String norm(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
  static List<String> cells(String s) => s.split(s.contains('|') ? '|' : RegExp(r'\t| {2,}')).map((x) => x.trim()).toList();
  static String? header(String s) {
    final v = norm(s).toLowerCase();
    if (RegExp(r'^(?:s\.?\s*no\.?|serial|क्र\.?\s*सं\.?|क्रमांक)').hasMatch(v)) return 'serial';
    if (RegExp(r'^(?:father|पिता)').hasMatch(v) && !v.contains('husband') && !v.contains('पति')) return 'father';
    if (RegExp(r'^(?:husband|पति)').hasMatch(v)) return 'husband';
    if (RegExp(r"^(?:relative.s\s+name|father|रिश्तेदार)").hasMatch(v)) return 'relative';
    if (RegExp(r'^(?:name|नाम|mob(?:ile)?\s*no)').hasMatch(v)) return 'name';
    if (RegExp(r'^(?:alias|उपनाम)').hasMatch(v)) return 'alias';
    if (RegExp(r'^(?:present\s+address|address|वर्तमान\s+पता|पता)').hasMatch(v)) return 'address';
    if (RegExp(r'^(?:date\s*/?\s*year|date\s+of\s+birth|year\s+of\s+birth|जन्म)').hasMatch(v)) return 'birth';
    if (RegExp(r'^(?:occupation|व्यवसाय)').hasMatch(v)) return 'occupation';
    if (RegExp(r'^(?:type\s+of\s+evidence|type\s+of\s+witness|साक्ष्य\s+का\s+प्रकार|साक्षी\s+का\s+प्रकार)').hasMatch(v)) return 'role';
    if (RegExp(r'^(?:phone|mobile|मोबाइल)').hasMatch(v)) return 'phone';
    if (RegExp(r'^pno').hasMatch(v)) return 'pno';
    return null;
  }

  static _NcrbPage parse(String text, int page, {_NcrbPage? previous}) {
    final kind = _charge.hasMatch(text) ? 'charge_sheet' : _fir.hasMatch(text) ? 'fir' : '';
    final rows = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? number, year, station, group;
    List<String>? columns;
    var accusedTable = false, witnessTable = false;
    int? lastSerial;
    final offences = <String>[];
    final offenceRaw = <String>[];
    var offenceStart = 0;
    var offenceTable = false;
    var chargeDateContext = false;
    void add(String key, String value, String raw, int line) {
      if (value.trim().isNotEmpty) rows.add(OcrCandidate(key, value.trim(), raw, line, page: page, sourceType: kind));
    }
    // Only a form marker plus consecutive row numbering and the previous
    // explicit table schema permit a headerless continuation.
    if (kind.isNotEmpty && !_number.hasMatch(text) && previous?.kind == kind && previous?.columns != null && previous?.serial != null) {
      final prior = previous!;
      final matches = lines.map(cells).where((c) => c.length == prior.columns!.length && _serial.hasMatch(PrintedOcrParser.digits(c.first)));
      final firstRow = matches.isEmpty ? null : matches.first;
      if (firstRow != null && int.tryParse(PrintedOcrParser.digits(firstRow.first).replaceAll(RegExp(r'[.)]'), '')) == prior.serial! + 1) {
        columns = prior.columns;
        lastSerial = prior.serial;
        group = prior.witnessTable ? 'witness' : prior.accusedTable ? 'accused' : null;
        witnessTable = group == 'witness';
        accusedTable = group == 'accused';
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim(), line = PrintedOcrParser.digits(lines[i].trim());
      if (line.isEmpty) continue;
      final cnr = _cnr.firstMatch(line);
      if (cnr != null) { add('cnr', cnr.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(), raw, i + 1); continue; }
      final reg = _reg.firstMatch(line);
      if (reg != null) { add('case_no', reg.group(1)!, raw, i + 1); continue; }
      if (kind.isEmpty) continue;
      final n = _number.firstMatch(line), y = _year.firstMatch(line);
      if (n != null) { number = n.group(1); add('crime_no', number!, raw, i + 1); if (n.group(2) != null) { year = n.group(2); add('year', year!, raw, i + 1); } }
      if (y != null) { year = y.group(1) ?? y.group(2); add('year', year!, raw, i + 1); }
      final ps = _station.firstMatch(raw), district = _district.firstMatch(raw), court = _court.firstMatch(raw);
      if (ps != null) { station = norm(ps.group(1)!.split(RegExp(r'\s{2,}')).first); add('thana', station!, raw, i + 1); }
      if (district != null) add('district', district.group(1)!.split(RegExp(r'\s{2,}')).first, raw, i + 1);
      if (court != null) add('court', court.group(1)!.replaceFirst(RegExp(r'\s*\(के न्यायालय में\)\s*$'), ''), raw, i + 1);
      if (n != null || y != null || ps != null || district != null || court != null) continue;
      if (kind == 'charge_sheet' && RegExp(r'final\s+report\s*/\s*charge\s*sheet\s*no|charge\s*sheet\s*no', caseSensitive: false).hasMatch(line)) {
        chargeDateContext = true; continue;
      }
      if (chargeDateContext) {
        final d = _date.firstMatch(line);
        if (d != null) {
          final parsed = PrintedOcrParser.date(d.group(1)!.replaceAll('.', '/'));
          if (parsed != null) add('chargesheet_date', parsed, raw, i + 1);
          chargeDateContext = false; continue;
        }
        chargeDateContext = false;
      }
      if (RegExp(r'(?:acts|अधिनियम)', caseSensitive: false).hasMatch(line) && RegExp(r'(?:sections|धारा)', caseSensitive: false).hasMatch(line)) {
        offenceTable = true; group = null; columns = null; continue;
      }
      if (offenceTable) {
        final c = cells(line);
        if (c.length == 3 && _serial.hasMatch(c[0]) && _section.hasMatch(c[2]) && c[1].isNotEmpty) {
          if (offences.isEmpty) offenceStart = i + 1;
          final act = norm(c[1]);
          offences.add(c[2] + ' (' + act + ')');
          offenceRaw.add(raw);
          continue;
        }
        offenceTable = false;
      }
      if (_excluded.hasMatch(line) || _stop.hasMatch(line)) { group = null; columns = null; lastSerial = null; continue; }
      if (_witness.hasMatch(line)) { group = 'witness'; witnessTable = true; accusedTable = false; columns = null; lastSerial = null; continue; }
      if (_accused.hasMatch(line)) { group = 'accused'; accusedTable = true; witnessTable = false; columns = null; lastSerial = null; continue; }
      if (group == null) continue;
      final c = cells(raw);
      final keys = c.map(header).toList();
      if (keys.length >= 3 && keys.every((k) => k != null) && keys.toSet().length == keys.length && keys.contains('serial') && keys.contains('name') && keys.contains('address')) {
        columns = keys.cast<String>(); continue;
      }
      final schema = columns;
      if (schema == null || c.length != schema.length) { if (c.length > 1) columns = null; continue; }
      final row = Map<String, String>.fromIterables(schema, c);
      final seq = int.tryParse(PrintedOcrParser.digits(row['serial'] ?? '').replaceAll(RegExp(r'[.)]'), ''));
      if (seq == null || (lastSerial != null && seq != lastSerial + 1)) { columns = null; continue; }
      var name = norm(row['name'] ?? '');
      final pno = LegalAliasParser.pno(name) ?? LegalAliasParser.pno('PNO ' + (row['pno'] ?? ''));
      name = LegalAliasParser.withoutPno(name);
      final contactText = PrintedOcrParser.digits(row['phone'] ?? name);
      final mobileMatches = _phone.allMatches(contactText).toList();
      final phone = mobileMatches.length == 1 ? mobileMatches.single.group(1) : null;
      if (row['phone'] == null && phone != null) name = norm(name.replaceAll(_phone, ' '));
      if (!PrintedOcrParser._nameOnly(name)) { columns = null; continue; }
      final relativeRaw = norm(row['relative'] ?? row['father'] ?? row['husband'] ?? '');
      final relativeMatch = RegExp(r'^(पिता(?:\s*का\s*नाम)?|पति(?:\s*का\s*नाम)?|father(?:.s)?(?:\s+name)?|husband(?:.s)?(?:\s+name)?)\s*[:：\-–]?\s*(.+)$', caseSensitive: false).firstMatch(relativeRaw);
      final relative = relativeMatch?.group(2) ?? relativeRaw;
      final relationship = relativeMatch == null ? (row['father'] != null ? 'पिता' : row['husband'] != null ? 'पति' : null) : RegExp(r'^(?:पति|husband)', caseSensitive: false).hasMatch(relativeMatch.group(1)!) ? 'पति' : 'पिता';
      final address = norm(row['address'] ?? '');
      final identity = LegalPersonIdentity(name: name, relativeName: relative.isEmpty ? null : relative,
        relationship: relationship, residence: address.isEmpty ? null : address);
      rows.add(OcrCandidate(group, name, raw, i + 1, page: page, identity: identity,
        phone: group == 'witness' ? phone : null, pno: group == 'witness' ? pno : null,
        role: group == 'witness' && (row['role'] ?? '').isNotEmpty ? row['role'] : null, sourceType: kind));
      lastSerial = seq;
    }
    if (offences.isNotEmpty) add('sections', offences.join(', '), offenceRaw.join('\n'), offenceStart);
    return _NcrbPage(kind, rows, number, year, station, accusedTable, witnessTable, columns, lastSerial);
  }
}
