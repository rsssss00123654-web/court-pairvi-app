import '../models/witness_event.dart';
import '../ui/app_fields.dart';
import 'pairvi_ai.dart';

/// A composer prompt, not a proposed field value or an instruction to save.
class PairviAiSuggestion {
  const PairviAiSuggestion({required this.label, required this.instruction});

  final String label;
  final String instruction;
}

/// A snapshot used only on the phone to identify the receiving form and offer
/// relevant composer prompts. It is deliberately separate from request/history
/// DTOs: current form values and record identities are never cloud context.
class PairviAiContext {
  PairviAiContext({
    required this.form,
    Map<String, String> currentValues = const {},
    Map<String, String> caseIdentity = const {},
    this.witnessName,
    this.eventKind,
    Set<String>? allowedFields,
  }) : currentValues = Map<String, String>.unmodifiable(currentValues),
       caseIdentity = Map<String, String>.unmodifiable(caseIdentity),
       allowedFields = allowedFields == null
           ? null
           : Set<String>.unmodifiable(allowedFields);

  final PairviAiForm form;
  final Map<String, String> currentValues;
  final Map<String, String> caseIdentity;
  final String? witnessName;
  final String? eventKind;
  final Set<String>? allowedFields;

  String get title => '${PairviAiRegistry.formLabels[form]} फॉर्म';

  List<String> get summaryLines {
    final identity = {
      for (final key in PairviAiRegistry.identityFields)
        key: caseIdentity[key] ?? currentValues[key] ?? '',
    };
    final person =
        witnessName ??
        (form == PairviAiForm.witness ? currentValues['name'] : null);
    final kind = WitnessEvent.kindLabels[eventKind];
    return List<String>.unmodifiable([
      for (final key in ['case_no', 'crime_no', 'year', 'thana', 'cnr'])
        if (!_missing(identity[key]))
          '${PairviAiRegistry.label(key)}: ${_brief(identity[key]!)}',
      if (!_missing(person)) 'साक्षी: ${_brief(person!)}',
      if (kind != null) 'कार्यवाही: $kind',
    ]);
  }

  /// These are useful empty fields, not a claim that every one is mandatory.
  List<String> get missingLabels => List<String>.unmodifiable([
    for (final key in _relevantFields)
      if (_allows(key) && _missing(currentValues[key])) _label(key),
  ]);

  Iterable<String> get _relevantFields => switch (form) {
    PairviAiForm.caseDraft => const [
      'case_no',
      'crime_no',
      'year',
      'thana',
      'sections',
      'court',
      'next_date',
    ],
    PairviAiForm.witness => [
      'name',
      // Existing editors store the relative/address in the combined name.
      // Only separate supplied controls can be assessed independently.
      if (currentValues.containsKey('relative_name')) 'relative_name',
      if (currentValues.containsKey('residence')) 'residence',
      'phone',
      'role',
    ],
    PairviAiForm.hearing => const [
      'hearing_date',
      'next_date',
      'stage',
      'order_note',
    ],
    PairviAiForm.task => const ['task_title', 'task_due_date', 'task_priority'],
    PairviAiForm.dak => allowedFields ?? PairviAiRegistry.editableFields(form),
    PairviAiForm.witnessEvent => [
      'event_date',
      'event_status',
      if (const {
        'absent',
        'exempted',
        'failed',
        'returned',
        'cancelled',
      }.contains(currentValues['event_status']))
        'event_reason',
    ],
  };

  bool _allows(String key) {
    // Witness people are reviewed as whole identities, outside the ordinary
    // field allowlist (which is intentionally empty for this receiving form).
    if (form == PairviAiForm.witness) return true;
    return PairviAiRegistry.editableFields(form).contains(key) &&
        (allowedFields == null || allowedFields!.contains(key));
  }

  List<PairviAiSuggestion> get suggestions {
    final missing = _relevantFields
        .where((key) => _allows(key) && _missing(currentValues[key]))
        .toSet();
    final result = <PairviAiSuggestion>[];
    void addWhen(Set<String> fields, String label, String instruction) {
      if (fields.any(missing.contains)) {
        result.add(PairviAiSuggestion(label: label, instruction: instruction));
      }
    }

    switch (form) {
      case PairviAiForm.caseDraft:
        addWhen(
          {'case_no', 'crime_no', 'year', 'thana'},
          'केस की पहचान भरें',
          'मुकदमा संख्या, अपराध संख्या, चार अंकों का अपराध वर्ष और थाना केवल दिए गए स्रोत से भरें।',
        );
        addWhen(
          {'sections'},
          'धाराएँ जोड़ें',
          'दिए गए स्रोत में स्पष्ट लिखे अधिनियम और धाराएँ निकालें।',
        );
        addWhen(
          {'next_date'},
          'अगली पेशी भरें',
          'दिए गए स्रोत से केवल अगली तय पेशी की पूरी तारीख निकालें। पिछली सुनवाई को अगली पेशी न मानें।',
        );
        addWhen(
          {'court'},
          'न्यायालय भरें',
          'दिए गए स्रोत में स्पष्ट लिखा न्यायालय का नाम निकालें।',
        );
      case PairviAiForm.witness:
        addWhen(
          {'name', 'relative_name', 'residence'},
          'साक्षी का पूरा विवरण',
          'साक्षी का नाम, पिता या संबंधी का नाम, संबंध और पूरा पता केवल दिए गए स्रोत से निकालें।',
        );
        addWhen(
          {'phone'},
          'साक्षी का मोबाइल',
          'दिए गए स्रोत में स्पष्ट रूप से इसी साक्षी से जुड़ा मोबाइल नंबर निकालें। साक्षी का पूरा नाम साथ लिखें।',
        );
        addWhen(
          {'role'},
          'साक्षी का क्रम / भूमिका',
          'दिए गए स्रोत में स्पष्ट साक्षी का नाम और उसका क्रम या भूमिका निकालें।',
        );
      case PairviAiForm.hearing:
        addWhen(
          {'hearing_date'},
          'कार्यवाही की तारीख',
          'दिए गए स्रोत से हुई सुनवाई की पूरी तारीख निकालें।',
        );
        addWhen(
          {'order_note'},
          'कार्यवाही का विवरण',
          'दिए गए स्रोत में दर्ज कार्यवाही का विवरण ज्यों का त्यों निकालें।',
        );
        addWhen(
          {'next_date'},
          'अगली पेशी भरें',
          'दिए गए स्रोत से स्पष्ट अगली तय पेशी की पूरी तारीख निकालें।',
        );
        addWhen(
          {'stage'},
          'कार्यवाही की स्थिति',
          'दिए गए स्रोत में स्पष्ट कार्यवाही की स्थिति निकालें। अनुमान न लगाएँ।',
        );
      case PairviAiForm.task:
        addWhen(
          {'task_title'},
          'काम का विवरण',
          'मेरे दिए विवरण से पैरवी के काम का शीर्षक निकालें।',
        );
        addWhen(
          {'task_due_date'},
          'काम की अंतिम तारीख',
          'मेरे दिए विवरण से काम पूरा करने की स्पष्ट पूरी तारीख निकालें।',
        );
        addWhen(
          {'task_priority'},
          'काम की प्राथमिकता',
          'मेरे दिए विवरण में बताई प्राथमिकता निकालें। अनुमान न लगाएँ।',
        );
      case PairviAiForm.witnessEvent:
        addWhen(
          {'event_date'},
          'कार्यवाही की तारीख',
          'दिए गए स्रोत में साक्षी की इस कार्यवाही की स्पष्ट पूरी तारीख निकालें।',
        );
        addWhen(
          {'event_status'},
          'साक्षी की स्थिति',
          'दिए गए स्रोत में इस प्रकार की साक्षी कार्यवाही की स्पष्ट स्थिति निकालें। संबंधित साक्षी का पूरा नाम साथ लिखें।',
        );
        addWhen(
          {'event_reason'},
          'कारण / टिप्पणी',
          'दिए गए स्रोत में साक्षी की कार्यवाही का जो कारण स्पष्ट लिखा है, वही निकालें।',
        );
      case PairviAiForm.dak:
        addWhen(
          {'dak_category'},
          'डाक का प्रकार पहचानें',
          'दस्तावेज़ के स्पष्ट शीर्षक से डाक की श्रेणी पहचानें। श्रेणी संदिग्ध हो तो उसे खाली छोड़ें।',
        );
        addWhen(
          {
            'applicant_name',
            'recipient_name',
            'father_name',
            'opponent_name',
            'accused_name',
            'surety_name',
            'address',
          },
          'नाम और पता निकालें',
          'केवल इसी डाक में स्पष्ट आवेदक, प्राप्तकर्ता, पिता, विपक्षी और पता उनकी सही भूमिका के साथ निकालें। अलग दस्तावेज़ों के व्यक्ति न मिलाएँ।',
        );
        addWhen(
          {'crime_no', 'sections', 'case_no', 'appeal_no', 'court_name'},
          'डाक का विवरण निकालें',
          'चुने दस्तावेज़ में स्पष्ट नंबर, धाराएँ और न्यायालय निकालें। जो लिखा नहीं है, उसे खाली रखें।',
        );
        addWhen(
          {'next_date'},
          'डाक की पेशी तारीख',
          'डाक में स्पष्ट अगली पेशी की पूरी तारीख निकालें। पत्र जारी होने की तारीख को पेशी न मानें।',
        );
    }
    return List<PairviAiSuggestion>.unmodifiable(result.take(4));
  }

  static String _label(String key) => key == 'name'
      ? 'साक्षी का नाम, पिता / संबंधी और पता'
      : PairviAiRegistry.fields[key] ??
          PairviAiRegistry.extraFields[key] ?? AppFieldRegistry.label(key);

  static bool _missing(String? value) =>
      value == null || PairviAiRegistry.missing(value);

  static String _brief(String value) {
    final singleLine = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    return singleLine.length <= 160
        ? singleLine
        : '${singleLine.substring(0, 159)}…';
  }
}
