/// Local printed-text extraction. No inferred facts or database writes.
class OcrCandidate {
  final String key, value, rawLine;
  final int line;
  final String? phone, role;
  const OcrCandidate(this.key, this.value, this.rawLine, this.line, {this.phone, this.role});
  bool get isPerson => key == 'witness' || key == 'accused';
  String get confidence => 'UNKNOWN';
}

class OcrDraft {
  final List<OcrCandidate> candidates;
  final String rawText;
  const OcrDraft(this.candidates, this.rawText);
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

  static OcrDraft parse(String text) {
    final candidates = <OcrCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    String? group;
    List<String>? columns;
    List<String> cells(String value) => value.split(value.contains('|') ? '|' : '\t').map((v) => v.trim()).toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const ['क्रम', 'क्रम संख्या', 'क्र.सं.', 'क्रमांक', 's.no', 's.no.', 'no', 'serial'].contains(v)) return 'serial';
      if (const ['नाम', 'साक्षी का नाम', 'अभियुक्त का नाम', 'name', 'witness name', 'accused name'].contains(v)) return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v)) return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v)) return 'role';
      return null;
    }
    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }
    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं\.?)|मु\s*\.?\s*अ\s*\.?\s*सं\s*\.?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number))?',
      'thana': r'थाना|police\s*station',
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
      'order_text': r'आदेश|order\s*text',
      'summons': r'समन|summons',
      'warrant': r'वारंट|warrant',
      'act': r'अधिनियम|act',
    };
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = digits(raw);
      if (line.isEmpty) continue;
      if (RegExp(r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|witness(?:es|\s*list))\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'witness';
        columns = null;
        continue;
      }
      if (RegExp(r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$', caseSensitive: false).hasMatch(line)) {
        group = 'accused';
        columns = null;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || line.contains('\t')) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) && keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            continue;
          }
          final header = columns;
          if (header != null && parts.length == header.length) {
            final row = Map<String, String>.fromIterables(header, parts);
            final name = row['name']!;
            final serial = row['serial'];
            final phone = row['phone'];
            final role = row['role'];
            if (_nameOnly(name) && (serial == null || RegExp(r'^\d{1,3} = RegExp(r'^\s*\d{1,3}[.)।]\s+(.+)$').firstMatch(line);
        if (row != null && _nameOnly(row.group(1)!.trim())) {
          add(group, row.group(1)!, raw, i + 1);
          continue;
        }
        group = null;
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
          if (_nameOnly(value)) add(key, value, raw, i + 1);
        } else if (value.length <= 500) {
          add(key, raw.substring(raw.indexOf(RegExp(r'[:：]')) + 1), raw, i + 1);
        }
        break;
      }
    }
    return OcrDraft(List.unmodifiable(candidates), text);
  }
}
).hasMatch(serial)) &&
                (phone == null || phone.isEmpty || RegExp(r'^\d{10} = RegExp(r'^\s*\d{1,3}[.)।]\s+(.+)$').firstMatch(line);
        if (row != null && _nameOnly(row.group(1)!.trim())) {
          add(group, row.group(1)!, raw, i + 1);
          continue;
        }
        group = null;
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
          if (_nameOnly(value)) add(key, value, raw, i + 1);
        } else if (value.length <= 500) {
          add(key, raw.substring(raw.indexOf(RegExp(r'[:：]')) + 1), raw, i + 1);
        }
        break;
      }
    }
    return OcrDraft(List.unmodifiable(candidates), text);
  }
}
).hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(OcrCandidate(group, name, raw, i + 1,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty ? phone : null,
                  role: group == 'witness' && role != null && role.isNotEmpty ? role : null));
              continue;
            }
          }
          group = null;
          columns = null;
          continue;
        }
        final row = RegExp(r'^\s*\d{1,3}[.)।]\s+(.+)$').firstMatch(line);
        if (row != null && _nameOnly(row.group(1)!.trim())) {
          add(group, row.group(1)!, raw, i + 1);
          continue;
        }
        group = null;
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
          if (_nameOnly(value)) add(key, value, raw, i + 1);
        } else if (value.length <= 500) {
          add(key, raw.substring(raw.indexOf(RegExp(r'[:：]')) + 1), raw, i + 1);
        }
        break;
      }
    }
    return OcrDraft(List.unmodifiable(candidates), text);
  }
}
