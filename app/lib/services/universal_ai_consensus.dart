import 'dart:convert';

import '../utils/case_extraction_identity.dart';
import 'pairvi_ai.dart';

/// Combines already evidence-validated text proposals without majority voting.
/// Ambiguous identities and correspondence remain separate; conflicting fields
/// and differing people are omitted and surfaced for review.
class UniversalAiPairviConsensus {
  static String _field(PairviAiValue value) =>
      jsonEncode([value.key, PairviAiCase.compact(value.value)]);

  static String _person(PairviAiPerson person) => jsonEncode([
    person.kind, _field(person.name), person.details.map(_field).toList()..sort(),
  ]);

  static String _record(PairviAiCase item, {bool includeEvidence = false}) => jsonEncode([
    item.fields.map((field) => includeEvidence
      ? jsonEncode([_field(field), field.page, PairviAiCase.compact(field.evidence)])
      : _field(field)).toList()..sort(),
    item.people.map(_person).toList()..sort(),
  ]);

  static bool _matches(PairviAiCase left, PairviAiCase right, PairviAiForm form) {
    if (form == PairviAiForm.caseDraft) {
      return CaseExtractionIdentity.matches(left.value, right.value);
    }
    return _record(left, includeEvidence: form == PairviAiForm.dak) ==
      _record(right, includeEvidence: form == PairviAiForm.dak);
  }

  static PairviAiPlan? combine(List<PairviAiPlan> plans, {required PairviAiForm form}) {
    if (plans.isEmpty) return null;
    final first = plans.first;
    if (plans.any((plan) => plan.action != first.action || plan.query != first.query)) {
      return const PairviAiPlan(PairviAiAction.unsupported,
        recognitionWarnings: ['AI कार्यों में मतभेद है; समीक्षा करें।']);
    }
    if (first.action != PairviAiAction.caseDraft) return first;
    final records = [
      for (var source = 0; source < plans.length; source++)
        for (final item in plans[source].cases) (source: source, item: item),
    ];
    final consumed = <int>{};
    final cases = <PairviAiCase>[];
    final warnings = <String>{for (final plan in plans) ...plan.recognitionWarnings};
    for (var index = 0; index < records.length; index++) {
      if (!consumed.add(index)) continue;
      final seed = records[index];
      final group = [seed];
      for (var source = 0; source < plans.length; source++) {
        if (source == seed.source) continue;
        final candidates = <int>[
          for (var i = 0; i < records.length; i++)
            if (records[i].source == source && _matches(seed.item, records[i].item, form)) i,
        ];
        if (candidates.length != 1 || consumed.contains(candidates.single)) continue;
        final candidate = records[candidates.single];
        final reciprocal = records.where((record) => record.source == seed.source &&
          _matches(record.item, candidate.item, form)).length;
        if (reciprocal != 1 || !group.every((record) => _matches(record.item, candidate.item, form))) continue;
        group.add(candidate);
        consumed.add(candidates.single);
      }
      final keys = {for (final record in group) ...record.item.fields.map((field) => field.key)};
      final fields = <PairviAiValue>[];
      for (final key in keys) {
        final variants = <String, PairviAiValue>{};
        for (final record in group) {
          for (final field in record.item.fields.where((field) => field.key == key)) {
            variants.putIfAbsent(_field(field), () => field);
          }
        }
        if (variants.length == 1) {
          final corroborating = [
            for (final record in group)
              ...record.item.fields.where((field) => field.key == key &&
                  _field(field) == variants.keys.single),
          ]..sort((a, b) => b.confidence.compareTo(a.confidence));
          fields.add(corroborating.first);
        } else {
          warnings.add('कुछ फ़ील्ड में AI परिणाम अलग हैं; स्रोत जाँचें।');
        }
      }
      final people = group.first.item.people;
      final fingerprint = (people.map(_person).toList()..sort()).join('\n');
      final peopleAgree = group.every((record) =>
        (record.item.people.map(_person).toList()..sort()).join('\n') == fingerprint);
      if (!peopleAgree) warnings.add('व्यक्ति विवरण में मतभेद है; स्रोत जाँचें।');
      if (group.length == 1 && plans.length > 1) {
        warnings.add('कुछ रिकॉर्ड की पहचान अन्य परिणामों से नहीं मिली; अलग समीक्षा करें।');
      }
      cases.add(PairviAiCase(List.unmodifiable(fields),
        peopleAgree ? List.unmodifiable(people) : const []));
    }
    return PairviAiPlan(PairviAiAction.caseDraft, cases: List.unmodifiable(cases),
      recognitionWarnings: List.unmodifiable(warnings));
  }
}
