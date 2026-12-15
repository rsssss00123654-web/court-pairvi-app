import '../utils/legal_alias_parser.dart';
import '../models/person_details.dart';
import '../models/dak_record.dart';
import 'pairvi_ai.dart';

/// Local validation between proposal review and an editable form. No writes.
class PairviAiFormPolicy {
  static PairviAiCase validate({
    required PairviAiCase original,
    required PairviAiCase selected,
    required PairviAiForm form,
    Map<String, String> caseIdentity = const {},
    String? witnessName,
    String? eventKind,
    Set<String>? allowedFields,
    Set<String>? allowedEventStatuses,
  }) {
    if (original.conflictsWith(caseIdentity)) {
      throw const PairviAiException(
        'प्रस्ताव और खुले मुकदमे की पहचान अलग है। सही दस्तावेज़ चुनें।',
      );
    }
    final subject = original.value('event_witness_name');
    if (witnessName != null &&
        subject.isNotEmpty &&
        _personConflicts(subject, witnessName)) {
      throw const PairviAiException(
        'यह विवरण दूसरे साक्षी का है। खुले साक्षी का स्रोत चुनें।',
      );
    }
    if (eventKind != null &&
        original.value('event_kind').isNotEmpty &&
        original.value('event_kind') != eventKind) {
      throw const PairviAiException(
        'प्रस्ताव दूसरे प्रकार के साक्षी विवरण का है।',
      );
    }
    final allowed = PairviAiRegistry.editableFields(form)
        .intersection(allowedFields ?? PairviAiRegistry.editableFields(form));
    if (form == PairviAiForm.dak) {
      final selectedCategory = selected.value('dak_category');
      final originalCategory = original.value('dak_category');
      if (selectedCategory.isNotEmpty && selectedCategory != originalCategory) {
        throw const PairviAiException(
          'डाक की श्रेणी का प्रस्ताव बदल गया। फिर से जाँचें।',
        );
      }
      final category = DakCategory.values
          .where((c) => c.name == originalCategory)
          .firstOrNull;
      if (category != null) {
        allowed.removeWhere(
          (key) => key != 'dak_category' && !category.fieldsForSubject(original.value('subject')).contains(key),
        );
      }
    }
    final values = <PairviAiValue>[];
    for (final field in selected.fields) {
      if (!allowed.contains(field.key)) continue;
      if (PairviAiRegistry.normalize(field.key, field.value, form: form) !=
          field.value) {
        throw const PairviAiException('चुना मान इस फॉर्म में मान्य नहीं है।');
      }
      if (field.key == 'event_status' &&
          (allowedEventStatuses == null ||
              !allowedEventStatuses.contains(field.value))) {
        throw const PairviAiException(
          'चुनी स्थिति इस साक्षी विवरण में लागू नहीं हो सकती।',
        );
      }
      if (field.key == 'event_status' &&
          (eventKind == null || original.value('event_kind') != eventKind)) {
        throw const PairviAiException(
          'स्थिति भरने के लिए स्रोत में विवरण का प्रकार भी स्पष्ट लिखें, जैसे मुख्य परीक्षा या समन।',
        );
      }
      if (!original.fields.contains(field)) {
        throw const PairviAiException(
          'प्रस्ताव बदल गया है। फिर से समीक्षा करें।',
        );
      }
      values.add(field);
    }
    if (form == PairviAiForm.witness) {
      if (selected.people.length != 1 ||
          selected.people.single.kind != 'witness' ||
          !original.people.contains(selected.people.single)) {
        throw const PairviAiException(
          'एक साक्षी चुनें। हर साक्षी के लिए अलग फॉर्म भरें।',
        );
      }
      final person = selected.people.single;
      final details = PersonDetails.fromMap({
        for (final field in person.details) field.key: field.value,
      });
      if (details
              .combined(
                LegalAliasParser.withPno(
                  person.name.value,
                  person.value('pno'),
                ),
              )
              .length >
          500) {
        throw const PairviAiException(
          'साक्षी की पहचान बहुत लंबी है। विवरण जाँचकर फॉर्म स्वयं भरें।',
        );
      }
      return PairviAiCase(values, selected.people);
    }
    if (selected.people.isNotEmpty) {
      throw const PairviAiException(
        'इस फॉर्म में व्यक्ति का प्रस्ताव लागू नहीं हो सकता।',
      );
    }
    return PairviAiCase(values, const []);
  }

  static bool _personConflicts(String proposed, String current) {
    final a = LegalAliasParser.withoutPno(proposed),
        b = LegalAliasParser.withoutPno(current);
    final ai = LegalAliasParser.parse(a), bi = LegalAliasParser.parse(b);
    final pairs = <(String?, String?)>[
      (ai?.name ?? a, bi?.name ?? b),
      (LegalAliasParser.pno(proposed), LegalAliasParser.pno(current)),
      (ai?.relativeName, bi?.relativeName),
      (ai?.residence, bi?.residence),
      (ai?.policeStation, bi?.policeStation),
      (ai?.district, bi?.district),
    ];
    return pairs.any(
      (p) =>
          (p.$1?.isNotEmpty ?? false) &&
          (p.$2?.isNotEmpty ?? false) &&
          PairviAiCase.compact(p.$1!) != PairviAiCase.compact(p.$2!),
    );
  }
}
