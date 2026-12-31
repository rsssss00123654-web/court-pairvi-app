part of 'pairvi_ai.dart';

/// Treat model output as untrusted data, never executable commands.
class PairviAiDecoder {
  static Map<String, dynamic> _object(Object? v) {
    if (v is! Map || v.keys.any((k) => k is! String)) {
      throw const PairviAiException('AI का संरचित उत्तर अमान्य है।');
    }
    return Map<String, dynamic>.from(v);
  }

  static List<dynamic> _list(Object? v, int max) {
    if (v is! List || v.length > max)
      throw const PairviAiException('AI उत्तर की सूची अमान्य है।');
    return v;
  }

  static String _str(Object? v, int max) =>
      v is String && v.length <= max ? v.trim() : '';

  static PairviAiPlan decode(
    String json, {
    required String instruction,
    required bool hasDocument,
    required bool caseOnly,
    int documentPages = 20,
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    List<String>? operatorSources,
  }) {
    if (json.length > 200000)
      throw const PairviAiException('AI उत्तर बहुत बड़ा है।');
    final root = _object(jsonDecode(json));
    final actions = PairviAiAction.values.where(
      (a) => a.name == root['action'],
    );
    if (actions.length != 1)
      throw const PairviAiException('असमर्थित AI कार्य।');
    final action = actions.single;
    final records = _list(root['cases'], 20);
    if (action != PairviAiAction.caseDraft) {
      if (hasDocument ||
          caseOnly ||
          form != PairviAiForm.caseDraft ||
          records.isNotEmpty) {
        throw const PairviAiException(
          'इस फॉर्म में यह AI कार्य समर्थित नहीं है।',
        );
      }
      final query = _str(root['query'], 120);
      if (action == PairviAiAction.search &&
          (query.isEmpty ||
              !PairviAiCase.compact(instruction)
                  .contains(PairviAiCase.compact(query)))) {
        throw const PairviAiException('खोज शब्द निर्देश में स्पष्ट नहीं है।');
      }
      return PairviAiPlan(action, query: query);
    }
    PairviAiValue? read(Object? raw, {bool person = false, String? fixedKey}) {
      final item = _object(raw);
      final key = fixedKey ?? _str(item['key'], 40);
      final fullDakIdentity = form == PairviAiForm.dak && DakRecord.personFieldKeys.contains(key);
      final value = _str(item['value'], fullDakIdentity ? 2000 : 500);
      final evidence = _str(item['evidence'], fullDakIdentity ? 4000 : 1000);
      final page = item['page'];
      if (PairviAiRegistry.missing(value) ||
          evidence.isEmpty ||
          page is! int ||
          page < 0 ||
          page > documentPages ||
          (!hasDocument && page != 0))
        return null;
      if (page == 0 &&
          !(operatorSources ?? [instruction]).any(
            (source) =>
                PairviAiCase.compact(source)
                    .contains(PairviAiCase.compact(evidence)),
          ))
        return null;
      final normalized = person
          ? _personValue(key, value)
          : PairviAiRegistry.normalize(key, value, form: form);
      if (normalized == null) return null;
      if (form == PairviAiForm.dak &&
          !DakOcrParser.hasFieldRole(key, normalized, evidence)) return null;
      // The quote is not independently verified for documents. The UI
      // requires review. Reject values absent from the quote where exact
      // matching is meaningful; dates can have a normalized representation.
      if (key.endsWith('_date')) {
        if (key == 'chargesheet_date' && !RegExp(UniversalParserLabels.dispatchDatePattern, caseSensitive: false).hasMatch(evidence)) return null;
        if (key == 'next_date' &&
            !UniversalParserLabels.hasHearingDateRole(evidence, expectedDate: normalized))
          return null;
        final dates =
            RegExp(r'\b(?:\d{4}-\d{2}-\d{2}|\d{1,2}[-/.]\d{1,2}[-/.]\d{4})\b')
                .allMatches(PrintedOcrParser.digits(evidence))
                .map(
                  (m) =>
                      PrintedOcrParser.date(m.group(0)!.replaceAll('.', '/')),
                )
                .whereType<String>()
                .toSet();
        if (dates.length != 1 || !dates.contains(normalized)) return null;
      } else if (PairviAiRegistry.options.containsKey(key)) {
        if (!PairviAiRegistry.optionInEvidence(key, normalized, evidence))
          return null;
      } else if (key == 'relationship') {
        if (!PairviAiRegistry.relationshipInEvidence(normalized, evidence))
          return null;
      } else if (!(form == PairviAiForm.dak && key == 'witness_phone') &&
          !PairviAiCase.compact(evidence).contains(PairviAiCase.compact(value))) {
        return null;
      }
      // This is evidence strength, not model confidence: a direct value
      // match in a shorter source quote scores higher. Reaching this point
      // also means the field-specific validators above accepted the value.
      final compactEvidence = PairviAiCase.compact(evidence);
      final compactValue = PairviAiCase.compact(value);
      final direct = compactEvidence.contains(compactValue);
      final contextPenalty = (compactEvidence.length - compactValue.length)
          .clamp(0, 200) ~/ 10;
      final confidence = (direct ? 90 - contextPenalty : 65).clamp(50, 95).toInt();
      return PairviAiValue(key, normalized, evidence, page,
          confidence: confidence);
    }

    List<PairviAiValue> unique(List<PairviAiValue> values) =>
        ParserConflicts.uniqueByField(values, (v) => v.key, (v) => v.value);

    final cases = <PairviAiCase>[];
    for (final raw in records) {
      final record = _object(raw);
      final decodedFields = [
        for (final v in _list(record['fields'], 80))
          if (read(v) case final value?) value,
      ];
      final byPage = <int, List<PairviAiValue>>{};
      if (form == PairviAiForm.dak) {
        for (final field in decodedFields) {
          byPage.putIfAbsent(field.page, () => []).add(field);
        }
      }
      // A multi-page model record must not combine unrelated letters. Keep
      // each original source page independently reviewable, including page 0
      // operator text. Same-letter continuation is a manual, reviewed choice.
      for (final allFields
          in form == PairviAiForm.dak
              ? byPage.values
              : <List<PairviAiValue>>[decodedFields]) {
        for (final key in {
          ...PairviAiRegistry.identityFields,
          'event_witness_name',
          'event_kind',
          if (form == PairviAiForm.dak) 'dak_category',
        }) {
          if (allFields
                  .where((f) => f.key == key)
                  .map((f) => PairviAiCase.compact(f.value))
                  .toSet()
                  .length >
              1) {
            throw const PairviAiException(
              'एक प्रस्ताव में अलग पहचान मिली। अलग दस्तावेज़ / रिकॉर्ड चुनें।',
            );
          }
        }
        final fields = unique(allFields);
        if (form == PairviAiForm.dak) {
          final categories = fields
              .where((f) => f.key == 'dak_category')
              .toList();
          final proposedCategory = categories.isEmpty
              ? null
              : DakCategory.values.byName(categories.single.value);
          // Category-specific schemas never borrow person or case-only fields.
          // A category may be omitted when the operator will choose it locally.
          if (proposedCategory != null && proposedCategory != DakCategory.other) {
            fields.removeWhere(
              (field) =>
                  field.key != 'dak_category' &&
                  !proposedCategory.ocrFieldKeys.contains(field.key),
            );
          }
        }
        if (eventKind != null &&
            fields.any((f) => f.key == 'event_kind' && f.value != eventKind)) {
          throw const PairviAiException(
            'यह प्रस्ताव दूसरे प्रकार के साक्षी विवरण का है।',
          );
        }
        final people = <PairviAiPerson>[];
        for (final rawPerson in _list(record['people'], 100)) {
          final p = _object(rawPerson);
          final kind = _str(p['kind'], 20);
          if (kind != 'accused' && kind != 'witness') continue;
          if (form != PairviAiForm.caseDraft &&
              !(form == PairviAiForm.witness && kind == 'witness'))
            continue;
          final name = read(p['name'], person: true, fixedKey: 'name');
          if (name == null) continue;
          final details = unique([
            for (final v in _list(p['details'], 20))
              if (read(v, person: true) case final value?)
                if (value.key != 'name' &&
                    (kind == 'witness' ||
                        !const {'phone', 'pno', 'role'}.contains(value.key)))
                  value,
          ]);
          people.add(PairviAiPerson(kind, name, details));
        }
        if (fields.isNotEmpty || people.isNotEmpty)
          cases.add(PairviAiCase(fields, people));
      }
    }
    if (form == PairviAiForm.dak && cases.length > 20) {
      throw const PairviAiException(
        'डाक प्रस्ताव बहुत अधिक हैं। कम पृष्ठ चुनकर फिर जाँचें।',
      );
    }
    return PairviAiPlan(action, cases: List.unmodifiable(cases));
  }

  static String? _personValue(String key, String value) {
    if (value.length > 300 || PairviAiRegistry.missing(value)) return null;
    switch (key) {
      case 'name':
      case 'relative_name':
        return value.length <= 120 &&
                RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$')
                    .hasMatch(LegalAliasParser.nameForValidation(value))
            ? value
            : null;
      case 'relationship':
        return const {
              'पिता',
              'पति',
              'माता',
              'पुत्र',
              'पुत्री',
              'पत्नी',
            }.contains(value)
            ? value
            : null;
      case 'residence':
      case 'person_police_station':
      case 'person_district':
        return value;
      case 'role':
        return value.length <= 120 ? value : null;
      case 'phone':
        final d = PrintedOcrParser.digits(value)
            .replaceAll(RegExp(r'[\s-]'), '');
        return RegExp(r'^[6-9]\d{9}$').hasMatch(d) ? d : null;
      case 'pno':
        final d = PrintedOcrParser.digits(value);
        return RegExp(r'^\d{6,12}$').hasMatch(d) ? d : null;
      default:
        return null;
    }
  }
}
