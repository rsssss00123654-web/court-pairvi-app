part of 'printed_ocr_parser.dart';

abstract final class _PrintedPageEngine {
  static ({OcrDraft draft, ({String group, int serial})? continuation}) _parse(
    String text, {
    ({String group, int serial})? previous,
    Set<int> skipPersonLines = const {},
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
      if (first >= 0 && PrintedOcrParser._continuedHeading.hasMatch(lines[first].trim())) {
        final heading = lines[first].trim().toLowerCase();
        final next = lines
            .skip(first + 1)
            .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
        final serial = PrintedOcrParser._numberedRow.firstMatch(next.trim())?.group(1);
        final otherGroup = previous.group == 'witness' ? 'accused' : 'witness';
        if (!heading.startsWith(otherGroup) &&
            serial != null &&
            int.parse(PrintedOcrParser.digits(serial)) == previous.serial + 1) {
          group = previous.group;
          continuationHeading = first;
        }
      }
    }
    final tableSeparator = RegExp(r'\t| {2,}');
    List<String> cells(String value) => value
        .split(value.contains('|') ? '|' : tableSeparator)
        .map((v) => v.trim())
        .toList();
    String? columnKey(String value) {
      final v = value.toLowerCase();
      if (const [
        'क्रम',
        'क्रम संख्या',
        'क्र.सं.',
        'क्रमांक',
        's.no',
        's.no.',
        'no',
        'serial',
      ].contains(v))
        return 'serial';
      if (const [
        'नाम',
        'साक्षी का नाम',
        'अभियुक्त का नाम',
        'name',
        'witness name',
        'accused name',
      ].contains(v))
        return 'name';
      if (const ['मोबाइल', 'मोबाइल नंबर', 'फोन', 'phone', 'mobile'].contains(v))
        return 'phone';
      if (const ['भूमिका', 'पद', 'role', 'designation'].contains(v))
        return 'role';
      if (const [
        'पिता का नाम',
        'पति का नाम',
        'father name',
        'husband name',
      ].contains(v))
        return v;
      if (const ['निवास', 'पता', 'address', 'residence'].contains(v))
        return 'address';
      if (const ['थाना', 'police station', 'ps'].contains(v)) return 'station';
      if (const ['जनपद', 'district'].contains(v)) return 'district';
      return null;
    }

    void add(String key, String value, String raw, int line) {
      final clean = value.trim();
      if (clean.isNotEmpty) candidates.add(OcrCandidate(key, clean, raw, line));
    }

    final contact = RegExp(
      r'^(?:मोबाइल(?:\s*(?:नंबर|नं[०0.]?))?|मो[०0.]?|mobile(?:\s*no\.?)?|mob\.?|m[o0]\.?|phone)\s*[:：.\-–]?\s*(?:\+91[\s-]?)?([6-9]\d{9})$',
      caseSensitive: false,
    );
    bool addPerson(
      String key,
      String value,
      String raw,
      int line, {
      String? phone,
      String? pno,
    }) {
      final identity = LegalAliasParser.parse(value);
      if (identity != null) {
        candidates.add(
          OcrCandidate(
            key,
            identity.name,
            raw,
            line,
            identity: identity,
            phone: phone,
            pno: pno,
          ),
        );
        return true;
      }
      if (PrintedOcrParser._nameOnly(value)) {
        candidates.add(
          OcrCandidate(key, value, raw, line, phone: phone, pno: pno),
        );
        return true;
      }
      return false;
    }

    final fields = <String, String>{
      'case_no': r'मुकदमा\s*(?:संख्या|सं\.?)|वाद\s*(?:संख्या|सं\.?)|मु[०0.]?\s*(?:नं[०0.]?|सं[०0.]?)|case\s*(?:no\.?|number)',
      'crime_no': r'अपराध\s*(?:संख्या|सं[०0.]?)(?:\s*\(FIR\))?|(?:मु[०0.]?\s*)?अ[०0.]?\s*सं[०0.]?|crime\s*(?:no\.?|number)|fir\s*(?:no\.?|number)',
      'year': r'अपराध\s*वर्ष|वर्ष|(?:fir\s*)?year',
      'cnr': r'cnr(?:\s*(?:no\.?|number|नंबर|नम्बर))?',
      'thana': r'थाना|police\s*station|p/s|ps',
      'sections': r'अधिनियम\s*और\s*धाराएँ|धारा(?:एँ|एं|यें)?|धाराएँ|u/s|sections?',
      'parties': r'पक्षकार|parties',
      'court': r'न्यायालय|court(?:\s*name)?',
      'next_date': UniversalParserLabels.explicitNextHeadingPattern,
      'officer': r'अभियोजन\s*अधिकारी(?:\s*/\s*पैरोकार)?|पैरोकार|prosecution\s*officer',
      'chargesheet_date': UniversalParserLabels.dispatchDatePattern,
      'cognizance_date': r'संज्ञान\s*(?:दिनांक|तिथि|की\s*तारीख)|cognizance\s*date',
      'charge_date':
          r'आरोप\s*(?:गठन\s*(?:दिनांक|तिथि)|तय\s*होने\s*की\s*तारीख)|charge\s*fram(?:e|ing)\s*date',
      'stage': r'कार्यवाही\s*की\s*स्थिति|केस\s*स्टेज|case\s*stage',
      'file_category': r'(?:फाइल|फ़ाइल)\s*(?:की\s*)?श्रेणी|file\s*category',
      'witness':
          r'साक्षी(?:\s*का\s*नाम)?|गवाह(?:\s*का\s*नाम)?|witness(?:\s*name)?',
      'accused': r'अभियुक्त(?:\s*का\s*नाम)?|accused(?:\s*name)?',
      'chief_exam': r'मुख्य\s*परीक्षा|chief\s*examination',
      'cross_exam': r'जिरह|प्रति\s*परीक्षा|cross\s*examination',
      're_exam': r'पुनः\s*परीक्षा|re[- ]?examination',
      'remaining_witnesses': r'(?:शेष|बाकी)\s*(?:साक्षी|गवाह)|remaining\s*witnesses',
      'next_action': r'(?:अगली|अग्रिम)\s*कार्यवाही|next\s*action',
      'remarks': r'(?:पैरवी\s*की\s*)?टिप्पणी|remarks',
      'disposal_note': r'निस्तारण\s*(?:का\s*)?विवरण|disposal\s*note',
      'summon_status': r'मुकदमे\s*के\s*समन\s*की\s*स्थिति|case\s*summon\s*status',
      'custody_status': r'अभियुक्त\s*की\s*स्थिति|case\s*custody\s*status',
      'disposal_status': r'मुकदमे\s*के\s*निस्तारण\s*की\s*स्थिति|case\s*disposal\s*status',
      'pending_since_date': r'मुकदमा\s*कब\s*से\s*लंबित\s*है|pending\s*since\s*date',
      'district': r'जनपद|जिला|district',
      'complainant': r'वादी|शिकायतकर्ता|complainant',
      'investigator': r'विवेचक|investigating\s*officer',
      'hearing_date': r'कार्यवाही\s*की\s*तारीख|सुनवाई\s*(?:दिनांक|तिथि)|hearing\s*date',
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
    final summonsDocument = RegExp(
      r'(?:सम्?मन\s*साक्षी|साक्षी\s*सम्?मन|witness summons)',
      caseSensitive: false,
    ).hasMatch(text);
    final bailDocument = RegExp(
      r'(?:अग्रिम\s*जमानत|अग्रिम\s*ज़मानत|anticipatory bail)',
      caseSensitive: false,
    ).hasMatch(text);
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      final line = PrintedOcrParser.digits(raw);
      if (skipPersonLines.contains(i + 1)) {
        group = null;
        columns = null;
        serialAtPageEnd = null;
        damagedTable = false;
        continue;
      }
      if (line.isEmpty || i == continuationHeading) continue;
      serialAtPageEnd = null;
      if (RegExp(
        r'^(?:साक्षीगण|साक्षियों\s*की\s*सूची|गवाहों\s*की\s*सूची|नाम\s*पता\s*साक्षी|साक्षी\s*(?:का\s*)?नाम\s*(?:व\s*)?पता|witness(?:es|\s*list))\s*[:：]?\s*$',
        caseSensitive: false,
      ).hasMatch(line)) {
        group = 'witness';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (RegExp(
        r'^(?:अभियुक्तगण|अभियुक्तों\s*की\s*सूची|accused\s*list)\s*[:：]?\s*$',
        caseSensitive: false,
      ).hasMatch(line)) {
        group = 'accused';
        columns = null;
        damagedTable = false;
        continue;
      }
      if (group != null) {
        if (line.contains('|') || tableSeparator.hasMatch(line)) {
          final parts = cells(line);
          final keys = parts.map(columnKey).toList();
          if (keys.every((k) => k != null) &&
              keys.contains('name') &&
              keys.toSet().length == keys.length) {
            columns = keys.cast<String>();
            damagedTable = false;
            continue;
          }
          final header = columns;
          if (!damagedTable &&
              header != null &&
              parts.length == header.length) {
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
            final identity =
                relative == null &&
                    address == null &&
                    station == null &&
                    district == null
                ? null
                : LegalPersonIdentity(
                    name: name,
                    relativeName: relative,
                    residence: address,
                    policeStation: station,
                    district: district == null
                        ? null
                        : LegalAliasParser.districtName(district) ?? district,
                  );
            if (PrintedOcrParser._nameOnly(name) &&
                !(field(father) != null && field(husband) != null) &&
                (relative == null || PrintedOcrParser._nameOnly(relative)) &&
                [
                  address,
                  station,
                  district,
                ].every((v) => v == null || v.length <= 160) &&
                (serial == null || RegExp(r'^\d{1,3}$').hasMatch(serial)) &&
                (phone == null ||
                    phone.isEmpty ||
                    RegExp(r'^\d{10}$').hasMatch(phone)) &&
                (role == null || role.length <= 80)) {
              candidates.add(
                OcrCandidate(
                  group,
                  name,
                  raw,
                  i + 1,
                  identity: identity,
                  phone: group == 'witness' && phone != null && phone.isNotEmpty
                      ? phone
                      : null,
                  role: group == 'witness' && role != null && role.isNotEmpty
                      ? role
                      : null,
                ),
              );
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
        }
        final row = PrintedOcrParser._numberedRow.firstMatch(raw);
        if (group != null && columns == null && row != null) {
          final firstLine = i + 1;
          var personText = row.group(2)!;
          var evidence = raw;
          while (i + 1 < lines.length &&
              PrintedOcrParser._indentedPersonDetail.hasMatch(lines[i + 1])) {
            final detail = lines[i + 1].trim();
            final combined = '$personText $detail';
            if (LegalAliasParser.parse(combined) == null) break;
            personText = combined;
            evidence = '$evidence\n$detail';
            i++;
          }
          String? phone;
          String? pno;
          if (group == 'witness') {
            pno = LegalAliasParser.pno(personText);
            if (pno != null)
              personText = LegalAliasParser.withoutPno(personText);
            while (i + 1 < lines.length) {
              final next = lines[i + 1].trim();
              final nextPno = LegalAliasParser.pno(next);
              final isPnoOnly =
                  nextPno != null && LegalAliasParser.withoutPno(next).isEmpty;
              final nextPhone = contact.firstMatch(PrintedOcrParser.digits(next))?.group(1);
              if (isPnoOnly && pno == null) {
                pno = nextPno;
              } else if (nextPhone != null && phone == null) {
                phone = nextPhone;
              } else {
                break;
              }
              evidence = evidence + '\n' + next;
              i++;
            }
          }
          if (addPerson(
            group,
            personText,
            evidence,
            firstLine,
            phone: phone,
            pno: pno,
          )) {
            serialAtPageEnd = int.parse(PrintedOcrParser.digits(row.group(1)!));
          } else {
            unresolved++;
          }
          continue;
        }
        group = null;
        columns = null;
      }
      final courtLine = RegExp(
        r'^न्यायालय\s+(श्रीमान\s+.+|किशोर\s+न्याय\s+बोर्ड.*)$',
      ).firstMatch(raw);
      final boardLine = summonsDocument
          ? RegExp(r'^(किशोर\s+न्याय\s+बोर्ड(?:[,\s].*)?)$').firstMatch(raw)
          : null;
      if (courtLine != null || boardLine != null) {
        add('court', (courtLine ?? boardLine)!.group(1)!, raw, i + 1);
        continue;
      }
      if (summonsDocument) {
        final party = RegExp(r'^बनाम\s*[:：\-–—]\s*(.+)$').firstMatch(raw);
        if (party != null) {
          if (!addPerson('accused', party.group(1)!, raw, i + 1)) unresolved++;
          continue;
        }
      }
      if (bailDocument) {
        // A procedural bail section is not an FIR offence.
        final fir = RegExp(
          r'^(?:\d+\s*[.)\-–]\s*)?(?:मु[०0.]?\s*अ[०0.]?\s*सं[०0.]?|अपराध\s*संख्या|FIR\s*(?:No\.?)?)\s*[:：\-–—]?\s*(\d+/\d{4})(?:\s+.*)?$',
          caseSensitive: false,
        ).firstMatch(line);
        if (fir != null) {
          final id = fir.group(1)!;
          add('crime_no', id, raw, i + 1);
          add('year', id.split('/').last, raw, i + 1);
          final sections = RegExp(
            r'धारा\s*[:：\-–—]?\s*([0-9][0-9,()/\s]*(?:IPC|BNS|आईपीसी|बीएनएस)?)',
            caseSensitive: false,
          ).firstMatch(line)?.group(1)?.trim();
          if (sections != null && sections.isNotEmpty)
            add('sections', sections, raw, i + 1);
          continue;
        }
        final applicant = PrintedOcrParser._numberedRow.firstMatch(raw);
        if (applicant != null &&
            LegalAliasParser.parse(applicant.group(2)!) != null &&
            RegExp(r'\s(?:पुत्र|पुत्री|पत्नी)\s')
                .hasMatch(applicant.group(2)!)) {
          add('parties', applicant.group(2)!, raw, i + 1);
          continue;
        }
      }
      for (final field in fields.entries) {
        final match = RegExp(
          '^(?:${field.value})\\s*[:：–—-]\\s*(.+)\$',
          caseSensitive: false,
        ).firstMatch(raw);
        if (match == null) continue;
        final original = match.group(1)!.trim();
        final value = PrintedOcrParser.digits(original);
        final key = field.key;
        if (key == 'case_no' || key == 'crime_no') {
          final id = value.replaceAll(RegExp(r'\s+'), '');
          if (RegExp(r'^\d+(?:/\d{2,4})?$').hasMatch(id)) {
            add(key, id, raw, i + 1);
            if (key == 'crime_no') {
              final year = RegExp(r'/((?:19|20)\d{2})$')
                  .firstMatch(id)
                  ?.group(1);
              if (year != null) add('year', year, raw, i + 1);
            }
          }
        } else if (key == 'year') {
          if (RegExp(r'^(?:19|20)\d{2}$').hasMatch(value))
            add(key, value, raw, i + 1);
        } else if (key == 'cnr') {
          final cnr = value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          if (RegExp(r'^[A-Z]{4}[0-9]{12}$').hasMatch(cnr))
            add(key, cnr, raw, i + 1);
        } else if (key.endsWith('_date')) {
          final parsed = PrintedOcrParser.date(value);
          if (parsed != null) add(key, parsed, raw, i + 1);
        } else if (key == 'witness' || key == 'accused') {
          final pno = key == 'witness' ? LegalAliasParser.pno(original) : null;
          if (!addPerson(
            key,
            pno == null ? original : LegalAliasParser.withoutPno(original),
            raw,
            i + 1,
            pno: pno,
          )) {
            unresolved++;
          }
        } else if (key == 'sections' && bailDocument) {
          continue;
        } else if (value.length <= 500) {
          add(
            key,
            key == 'district'
                ? LegalAliasParser.districtName(original) ?? original
                : PrintedOcrParser._displayOptionAliases[key]?[original] ?? original,
            raw,
            i + 1,
          );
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
