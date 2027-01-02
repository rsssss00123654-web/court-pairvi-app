part of 'dak_ocr_parser.dart';

abstract final class _DakIdentityEngine {
  /// A name appearing in a quote is not enough to assign a legal role. Require
  /// the proposed value adjacent to its explicit source role; never turn an
  /// applicant's father, recipient or surety into the applicant itself.
  static bool hasFieldRole(String key, String value, String evidence, {bool witnessOnly = false}) {
    if (key == 'witness_phone') {
      final number = DakPersonIdentity.witnessPhone(value);
      if (number == null) return false;
      // AI may not promote an unlabelled number, a device number, or a
      // generic contact quoted without the witness role.
      final direct = RegExp(
        r'(?:साक्षी|गवाह)\s*(?:का\s*)?(?:मोबाइल|फोन)(?:\s*(?:नंबर|नम्बर|संख्या))?\s*[:：]?\s*([+0-9०-९() -]{10,24})',
        caseSensitive: false,
      ).allMatches(evidence).toList();
      return direct.length == 1 &&
          DakPersonIdentity.witnessPhone(direct.single[1]!) == number;
    }
    const roles = <String, String>{
      'applicant_name': r'आवेदक|आवेदिका|प्रार्थी|प्रार्थिनी|applicant|petitioner',
      'recipient_name': r'प्राप्तकर्ता|संबंधित\s*व्यक्ति|साक्षी(?:गण)?|गवाह|वादी|नोटिस\s*बनाम|recipient|witness|notice\s+to',
      'father_name': r'पिता|पुत्री?|father|s/o|d/o',
      'opponent_name': r'विपक्षी(?:गण)?|प्रतिपक्षी|प्रतिवादी|opponent|respondent|opposite\s+party',
      'accused_name': r'अभियुक्त(?:गण)?|accused',
      'surety_name': r'जमानतदार|प्रतिभू|surety|guarantor',
    };
    final role = witnessOnly && key == 'recipient_name'
        ? roles[key]!.replaceFirst('|वादी', '') : roles[key];
    if (role == null) return true;
    if (_roleKeys.contains(key) && value.contains('\n')) {
      final rows = value.trim().split(RegExp(r'\r?\n'));
      final numbered = RegExp(r'^\s*[0-9०-९]+[.)]\s*\S');
      if (rows.length > DakPersonIdentity.maxPeople || rows.any((row) => !numbered.hasMatch(row))) return false;
      final compatibleHeadings = switch (key) {
        'recipient_name' => r'साक्षीगण|गवाह(?:ों)?|witness(?:es)?',
        'opponent_name' => r'विपक्षीगण|प्रतिवादीगण|opponents',
        'accused_name' => r'अभियुक्तगण|accused',
        'surety_name' => r'जमानतदार(?:ों)?|प्रतिभू|sureties',
        _ => r'आवेदक(?:गण|ों)?|applicants',
      };
      final lines = evidence.split(RegExp(r'\r?\n'));
      final heading = RegExp(r'^\s*(?:' + compatibleHeadings +
          r')(?:\s*के\s*नाम)?\s*[:：]?\s*$', caseSensitive: false);
      final at = lines.indexWhere(heading.hasMatch);
      if (at < 0 || at + rows.length >= lines.length) return false;
      for (var i = 0; i < rows.length; i++) {
        if (lines[at + i + 1].trim() != rows[i].trim()) return false;
      }
      return true;
    }
    String clean(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final text = clean(evidence);
    final person = RegExp.escape(clean(value));
    final marker = '(?:$role)(?:[’\x27]s)?(?:\\s*(?:का\\s*नाम(?:\\s*एवं\\s*पता)?|name))?';
    final prefix = RegExp(
      '(^|[\\s,;:：।(])$marker\\s*(?:[:：,–-]\\s*)?(?:(?:श्री|श्रीमती|कुमारी|Mr\\.?|Mrs\\.?)\\s+)?$person(?=\$|[\\s,;:：।).])',
      caseSensitive: false,
    );
    if (prefix.hasMatch(text)) return true;
    // A father's name follows its relation marker; suffix forms like
    // 'राम के पिता' identify the child and must not make राम the father.
    if (key == 'father_name') return false;
    return RegExp(
      '(^|[\\s,;:：।(])$person\\s*(?:[,–-]\\s*)?(?:$role)(?=\$|[\\s,;:：।).])',
      caseSensitive: false,
    ).hasMatch(text);
  }

  /// A person block may contain literal relationship/address markers on
  /// adjacent lines. Never borrow details from another person.
  static List<DakLabelledValue> _roleFacts(
      List<DakLabelledValue> facts, String source, DakCategory? category) {
    final result = <DakLabelledValue>[];
    for (final fact in facts) {
      if (!const {'applicant_name','recipient_name','opponent_name','accused_name','surety_name'}.contains(fact.key)) {
        result.add(fact); continue;
      }
      if (fact.value.contains('\n')) {
        // Split only a complete, explicitly numbered opponent list where
        // every row has its own unambiguous address. Preserve row identifiers
        // so no address can migrate to another person. Otherwise retain the
        // entire verbatim block for editing and do not invent separate fields.
        if (fact.key == 'opponent_name' && category == DakCategory.application1734 &&
            !facts.any((item) => item.key == 'opponent_address')) {
          final names = <String>[], addresses = <String>[];
          final numbers = <String>{};
          for (final row in fact.value.split('\n')) {
            final match = RegExp(r'^([0-9०-९]+)[.)]\s*(.+)$').firstMatch(row.trim());
            if (match == null || !numbers.add(SmartParserCore.digits(match[1]!))) break;
            final value = match[2]!.replaceAll(RegExp(r',\s*(?=निवासी|पुत्र|पिता|थाना|जनपद)'), ' ');
            final identity = LegalAliasParser.parse(value);
            if (identity == null || identity.residence == null) break;
            final number = match[1]!;
            names.add('$number. $value');
            addresses.add('$number. ' + [
              identity.residence!,
              if (identity.policeStation != null) 'थाना ' + identity.policeStation!,
              if (identity.district != null) 'जनपद ' + identity.district!,
            ].join(', '));
          }
          if (names.length == fact.value.split('\n').length && names.length > 1) {
            result.add(DakLabelledValue(fact.key, fact.label, names.join('\n'), fact.evidence));
            result.add(DakLabelledValue('opponent_address', fact.label, addresses.join('\n'), fact.evidence));
            continue;
          }
        }
        result.add(fact); continue;
      }
      final offset = source.indexOf(fact.evidence);
      if (offset < 0 || source.indexOf(fact.evidence, offset + fact.evidence.length) >= 0) {
        result.add(fact); continue;
      }
      var block = fact.value;
      var evidence = fact.evidence;
      final suffix = source.substring(offset + fact.evidence.length);
      for (final line in (suffix.split('\n').first.trim().isEmpty
          ? suffix.split('\n').skip(1).take(3) : const <String>[])) {
        final next = line.trim();
        if (!RegExp(r'^(?:पुत्री?|पिता|पति|पत्नी|माता|निवासी|थाना|जनपद|district|[swd]/o|r/o|p/s)(?=\s|[:：])',
            caseSensitive: false).hasMatch(next)) break;
        if (next.contains('|') || next.contains('\t')) break;
        block += ' $next';
        evidence += '\n$line';
      }
      final identity = LegalAliasParser.parse(block);
      if (identity == null) { result.add(fact); continue; }
      final ownsAddress = fact.key == 'recipient_name' &&
          (category == DakCategory.witnessSummons || category == DakCategory.mediation) ||
          fact.key == 'applicant_name' && category == DakCategory.application1734 ||
          fact.key == 'opponent_name' && category == DakCategory.application1734;
      // Preserve the complete source identity in the existing person field.
      // Retain structured legacy address fields for compatibility.
      result.add(DakLabelledValue(fact.key, fact.label, block.trim(), evidence));
      if (!ownsAddress) continue;
      final address = [
        if (identity.residence != null) identity.residence!,
        if (identity.policeStation != null) 'थाना ' + identity.policeStation!,
        if (identity.district != null) 'जनपद ' + identity.district!,
      ].join(', ');
      if (address.isNotEmpty) {
        final key = fact.key == 'opponent_name' ? 'opponent_address' : 'address';
        if (!facts.any((item) => item.key == key)) {
          result.add(DakLabelledValue(key, fact.label, address, evidence));
        }
      }
      if (fact.key == 'recipient_name' &&
          const {'पुत्र','पुत्री','पिता'}.contains(identity.relationship) &&
          identity.relativeName != null &&
          !facts.any((item) => item.key == 'father_name')) {
        result.add(DakLabelledValue('father_name', fact.label, identity.relativeName!, evidence));
      }
    }
    return result;
  }

  static bool isPlaintiffLabel(String label) =>
      const {'वादी', 'वादी का नाम'}.contains(DakLearning.labelKey(label));

  static const _roleKeys = {
    'applicant_name', 'recipient_name', 'opponent_name', 'accused_name', 'surety_name',
  };

  /// Join adjacent explicitly scoped facts inside ONE reading of ONE letter.
  /// No shared father/address/phone is applied to multiple people.
  static List<DakLabelledValue> _scopedIdentityFacts(List<DakLabelledValue> facts,
      DakCategory category, String subject, String source, List<String> warnings,
      {bool typed = false}) {
    final result = <DakLabelledValue>[];
    final people = <String, List<DakLabelledValue>>{};
    final contacts = <DakLabelledValue>[];
    final opponentAddresses = <String, String>{};
    final ordinals = <DakLabelledValue, int>{};
    final usedOrdinals = <String, Set<int>>{};
    int? pendingOrdinal, activeOrdinal;
    int? declaredWitnessCount;
    String? waitingForIndexedRole;
    final declaredRoles = category.personIdentityLabels(subject);
    DakLabelledValue? current;
    final parts = <DakLabelledValue>[];
    String span(Iterable<String> evidence) {
      final quotes = evidence.toSet().where((value) => value.isNotEmpty).toList();
      if (quotes.isEmpty) return '';
      final start = source.indexOf(quotes.first);
      if (start < 0) return quotes.first;
      var end = start + quotes.first.length;
      for (final quote in quotes.skip(1)) {
        if (source.substring(start, end).contains(quote)) continue;
        final offset = source.indexOf(quote, end);
        if (offset < 0 || offset + quote.length - start > DakRecord.maxInformationLength) return quotes.first;
        end = offset + quote.length;
      }
      return source.substring(start, end);
    }
    void finish() {
      final person = current;
      if (person == null) return;
      current = null;
      String? one(String key) {
        final values = parts.where((p) => p.key == key).map((p) => p.value.trim()).toSet();
        if (values.length > 1) warnings.add('एक व्यक्ति के विवरण में अलग-अलग मान मिले; मूल से जाँचें।');
        return values.length == 1 ? values.single : null;
      }
      final address = one('residence') ?? '';
      // A labelled address with an embedded थाना/जनपद still needs a
      // residence boundary after the relative's name (typed paths only).
      final location = typed && address.isNotEmpty &&
          !RegExp(r'^(?:निवासी|पता|थाना|जनपद|r/o|district|p/s)(?=\s|[:：])',
            caseSensitive: false).hasMatch(address)
          ? 'निवासी $address' : address;
      final permanent = one('permanent') ?? '';
      final pno = one('pno') ?? '';
      final addresses = [if (location.isNotEmpty) location,
        if (permanent.isNotEmpty) 'स्थायी पता: $permanent'].join('; ');
      final name = pno.isEmpty ? person.value : LegalAliasParser.withPno(person.value, pno);
      final identity = DakPersonIdentity.combine(name,
        relative: one('relative') ?? '', address: addresses);
      if (person.key == 'opponent_name' && address.isNotEmpty) {
        opponentAddresses[identity] = address;
      }
      final quote = span([person.evidence, ...parts.map((p) => p.evidence)]);
      String role = person.key;
      var text = identity;
      final type = DakRecord.letterSubjectType(subject);
      if (role == 'surety_name' &&
          (category == DakCategory.vehicleRelease || category == DakCategory.other) &&
          [DakRecord.vehicleOrderType, DakRecord.vehicleUnspecifiedType].contains(type)) {
        role = 'applicant_name';
        text = 'जमानतदार: $text';
      }
      final row = DakLabelledValue(role, person.label, text, quote);
      people.putIfAbsent(role, () => []).add(row);
      if (activeOrdinal != null) ordinals[row] = activeOrdinal!;
      activeOrdinal = null;
      parts.clear();
    }
    final witnessPhones = const {'मोबाइल नंबर','मोबाइल संख्या','मोबाइल नम्बर'};
    var rejectedPlaintiff = false;
    for (final fact in facts) {
      final key = fact.key;
      if (const {'witness_number', 'opponent_number', 'accused_number', 'witness_total'}.contains(key)) {
        finish();
        rejectedPlaintiff = false;
        waitingForIndexedRole = switch (key) {
          'witness_number' => 'recipient_name',
          'opponent_number' => 'opponent_name',
          'accused_number' => 'accused_name',
          _ => null,
        };
        pendingOrdinal = waitingForIndexedRole == null ? null : ParserPersonMatch.ordinal(fact.value);
        if (pendingOrdinal != null) {
          final seen = usedOrdinals.putIfAbsent(waitingForIndexedRole!, () => <int>{});
          if (!seen.add(pendingOrdinal)) warnings.add('व्यक्ति क्रमांक $pendingOrdinal दो बार मिला। मूल पाठ जाँचें।');
        }
        if (key == 'witness_total') {
          final count = int.tryParse(SmartParserCore.digits(fact.value));
          if (count != null && count > 0) declaredWitnessCount = count;
        }
        continue;
      }
      if (_roleKeys.contains(key)) {
        finish();
        if (category == DakCategory.witnessSummons &&
            key == 'recipient_name' && isPlaintiffLabel(fact.label)) {
          // The plaintiff is not by itself proof of the witness role.
          rejectedPlaintiff = true;
          continue;
        }
        if (waitingForIndexedRole != null && key != waitingForIndexedRole) {
          warnings.add('क्रमांक के बाद अपेक्षित व्यक्ति का नाम नहीं मिला; मूल पाठ जाँचें।');
        }
        activeOrdinal = key == waitingForIndexedRole ? pendingOrdinal : null;
        pendingOrdinal = null;
        waitingForIndexedRole = null;
        rejectedPlaintiff = false;
        current = fact;
        continue;
      }
      if ((rejectedPlaintiff || waitingForIndexedRole != null) &&
          const {'father_name', 'address', 'opponent_address', 'person_relative',
            'person_witness_address', 'witness_phone', 'document_details'}.contains(key)) {
        continue;
      }
      final owner = current?.key;
      if (const {'person_pno','person_permanent_address'}.contains(key)) {
        if (owner != null && !rejectedPlaintiff && waitingForIndexedRole == null) {
          final number = SmartParserCore.digits(fact.value).replaceAll(RegExp(r'[ -]+'), '');
          if (key == 'person_permanent_address') {
            parts.add(DakLabelledValue('permanent', fact.label, fact.value, fact.evidence));
          } else if (RegExp(r'^\d{6,12}$').hasMatch(number)) {
            parts.add(DakLabelledValue('pno', fact.label, number, fact.evidence));
          } else {
            warnings.add('PNO अस्पष्ट है; मूल पाठ जाँचें।');
          }
        }
        continue;
      }
      if (category == DakCategory.witnessSummons &&
          (key == 'witness_phone' || key == 'document_details' && witnessPhones.contains(fact.label))) {
        if ((key == 'witness_phone' || owner == 'recipient_name') &&
            DakPersonIdentity.witnessPhone(fact.value) != null) contacts.add(fact);
        continue;
      }
      final explicitAddressRole = const {
        'person_accused_address': 'accused_name',
        'person_surety_address': 'surety_name',
        'person_witness_address': 'recipient_name',
      }[key];
      if (key == 'address' || key == 'opponent_address' ||
          key == 'father_name' || key == 'person_relative' || explicitAddressRole != null) {
        final explicitOpponent = key == 'opponent_address';
        final legacyOwner = category.personLegacyOwner(key, subject);
        final explicitlyApplicant = const {'आवेदक का पता','प्रार्थी का पता','प्रार्थिनी का पता','आवेदिका का पता'}.contains(fact.label);
        final ambiguousBailComponent = category == DakCategory.suretyVerification &&
            explicitAddressRole == null && const {'address','father_name','person_relative'}.contains(key) &&
            facts.any((item) => item.key == 'accused_name') &&
            facts.any((item) => item.key == 'surety_name') &&
            !(current?.value.contains(fact.value) ?? false);
        final ownerMatches = owner != null && !ambiguousBailComponent &&
          (explicitAddressRole == null || owner == explicitAddressRole) &&
          (!explicitOpponent || owner == 'opponent_name') &&
          (!explicitlyApplicant || owner == 'applicant_name');
        if (ownerMatches) {
          final relative = key == 'father_name' || key == 'person_relative';
          parts.add(DakLabelledValue(relative ? 'relative' : 'residence', fact.label,
            key == 'person_relative' ? '${fact.label.split(' ').first} ${fact.value}' : fact.value,
            fact.evidence));
        }
        // Keep familiar legacy fields where the owner is defined. Scoped
        // details for a different role exist only in that role's text.
        if (key != 'person_relative' && (owner == null || owner == legacyOwner ||
            explicitlyApplicant && legacyOwner == 'applicant_name')) {
          result.add(fact);
        } else if (owner == 'opponent_name' && key == 'address' && !explicitlyApplicant &&
            category == DakCategory.application1734) {
          result.add(DakLabelledValue('opponent_address', fact.label, fact.value, fact.evidence));
        }
        continue;
      }
      finish();
      result.add(fact);
    }
    finish();
    for (final entry in people.entries) {
      final rows = <String, DakLabelledValue>{
        for (final row in entry.value) if (row.value.isNotEmpty) '${ordinals[row] ?? ''}|${row.value}': row,
      }.values.toList();
      if (rows.length <= 1) {
        result.addAll(rows);
        continue;
      }
      // Repetition alone can be conflicting OCR or typed values for one
      // name box (e.g. "आवेदक राम, आवेदक श्याम"). Numbered lists are already
      // kept as a single verbatim fact above. For repeated labels, enough
      // independent role-scoped detail must establish that this is a list.
      // Two independently detailed witnesses can establish a third bare-name
      // witness in the same list; arbitrary bare values alone cannot.
      final names = rows.map((row) => DakPersonIdentity.namesOnly(row.value)).toSet();
      final scopedRows = rows.where((row) =>
          DakPersonIdentity.hasRelative(row.value) || DakPersonIdentity.hasAddress(row.value)).length;
      final separatelyScoped = scopedRows == rows.length ||
          (category == DakCategory.witnessSummons && entry.key == 'recipient_name' &&
              scopedRows >= 2 && scopedRows == rows.length - 1);
      final explicitOrdinals = rows.map((row) => ordinals[row]).toList();
      final independentlyNumbered = explicitOrdinals.every((n) => n != null) &&
          explicitOrdinals.toSet().length == rows.length;
      // Identical bare names are ambiguous unless independently numbered.
      // In typed text, independently complete and distinct identities are
      // sufficient evidence even if their names happen to be identical.
      final distinctComplete = typed && rows.map((row) => row.value).toSet().length == rows.length &&
          rows.every((row) => DakPersonIdentity.hasRelative(row.value) &&
              DakPersonIdentity.hasAddress(row.value));
      final separateVehicleRoles = entry.key == 'applicant_name' &&
          rows.length == 2 &&
          rows.where((row) => row.value.startsWith('जमानतदार: ')).length == 1;
      if (!declaredRoles.containsKey(entry.key) || rows.length > DakPersonIdentity.maxPeople ||
          rows.any((row) => row.value.contains('\n')) ||
          names.contains('') || (!independentlyNumbered && !distinctComplete && names.length != rows.length) ||
          (!independentlyNumbered && !separatelyScoped && !separateVehicleRoles)) {
        result.removeWhere((fact) => category.personLegacyOwner(fact.key, subject) == entry.key);
        result.addAll(rows); // preserve the normal scalar-conflict behavior
        continue;
      }
      final text = [for (var i = 0; i < rows.length; i++) '${independentlyNumbered ? explicitOrdinals[i] : i + 1}. ${rows[i].value}'].join('\n');
      if (text.length > DakPersonIdentity.maxLength) {
        warnings.add('व्यक्तियों का विवरण सीमा से अधिक है; मूल पाठ सुरक्षित है। स्वयं भरें।');
        result.addAll(rows);
        continue;
      }
      result.add(DakLabelledValue(entry.key, rows.first.label, text,
        span(rows.map((row) => row.evidence))));
      // A role-local legacy component must not be shared by distinct people.
      result.removeWhere((fact) => category.personLegacyOwner(fact.key, subject) == entry.key);
      if (typed && category == DakCategory.application1734 &&
          entry.key == 'opponent_name' &&
          rows.every((row) => opponentAddresses.containsKey(row.value))) {
        // The numbered addresses align to the exact same person list;
        // no shared applicant/last address is inferred for another person.
        result.add(DakLabelledValue('opponent_address', rows.first.label,
          [for (var i = 0; i < rows.length; i++)
            '${independentlyNumbered ? explicitOrdinals[i] : i + 1}. ${opponentAddresses[rows[i].value]}'].join('\n'),
          span(rows.map((row) => row.evidence))));
      }
    }
    for (final numbers in usedOrdinals.values) {
      final ordered = numbers.toList()..sort();
      if (ordered.length > 1 && ordered.last - ordered.first + 1 != ordered.length) {
        warnings.add('व्यक्ति क्रमांक में अंतर है; मूल पाठ जाँचें।');
      }
    }
    // Explicit plaintiff and accused establish a caption, never a witness.
    if (typed && category == DakCategory.witnessSummons &&
        !facts.any((f) => f.key == 'parties')) {
      final plaintiffs = facts.where((f) => f.key == 'recipient_name' && isPlaintiffLabel(f.label)).toList();
      final accused = facts.where((f) => f.key == 'accused_name').toList();
      if (plaintiffs.length == 1 && accused.length == 1 &&
          !plaintiffs.single.value.contains('\n') && !accused.single.value.contains('\n')) {
        final quotes = [plaintiffs.single.evidence, accused.single.evidence]
          ..sort((a,b) => source.indexOf(a).compareTo(source.indexOf(b)));
        result.add(DakLabelledValue('parties', 'वादी बनाम',
          '${plaintiffs.single.value} बनाम ${DakPersonIdentity.namesOnly(accused.single.value)}', span(quotes)));
      }
    }
    final witnesses = people['recipient_name'] ?? const <DakLabelledValue>[];
    if (declaredWitnessCount != null && category == DakCategory.witnessSummons) {
      final recognizedValues = result.where((row) => row.key == 'recipient_name')
          .map((row) => row.value).toSet();
      final recognized = recognizedValues.length == 1
          ? recognizedValues.single.split('\n').where((line) => line.trim().isNotEmpty).length
          : 0;
      if (recognized != declaredWitnessCount) {
        warnings.add('कुल $declaredWitnessCount साक्षी लिखे हैं; $recognized पहचाने गए। मूल पाठ जाँचें।');
      }
    }
    final numbers = contacts.map((c) => DakPersonIdentity.witnessPhone(c.value)!).toSet();
    if (category == DakCategory.witnessSummons && witnesses.length == 1 &&
        !witnesses.single.value.contains('\n') && numbers.length == 1) {
      result.add(DakLabelledValue('witness_phone', contacts.first.label, numbers.single, contacts.first.evidence));
    } else if (contacts.isNotEmpty) {
      warnings.add('साक्षी का एक स्पष्ट मोबाइल नंबर नहीं मिला; स्वयं सत्यापित करें।');
    }
    return result;
  }

}
