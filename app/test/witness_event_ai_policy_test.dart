import 'package:court_pairvi_register/models/witness_event.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_form_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'generic completion without event kind cannot fill a witness status',
    () {
      const proposal = PairviAiCase([
        PairviAiValue('event_status', 'complete', 'पूर्ण', 0),
      ], []);
      expect(
        () => PairviAiFormPolicy.validate(
          original: proposal,
          selected: proposal,
          form: PairviAiForm.witnessEvent,
          eventKind: 'chief',
          allowedEventStatuses: WitnessEvent.options['chief']!.toSet(),
        ),
        throwsA(isA<PairviAiException>()),
      );
    },
  );

  test('cross examination completion cannot fill chief examination', () {
    const proposal = PairviAiCase([
      PairviAiValue('event_kind', 'cross', 'जिरह पूर्ण', 0),
      PairviAiValue('event_status', 'complete', 'जिरह पूर्ण', 0),
    ], []);
    expect(
      () => PairviAiFormPolicy.validate(
        original: proposal,
        selected: PairviAiCase([proposal.fields[1]], const []),
        form: PairviAiForm.witnessEvent,
        eventKind: 'chief',
        allowedEventStatuses: WitnessEvent.options['chief']!.toSet(),
      ),
      throwsA(isA<PairviAiException>()),
    );
  });

  test('hearing-bound AI review keeps date and database links manual', () {
    const proposal = PairviAiCase([
      PairviAiValue('event_kind', 'chief', 'मुख्य परीक्षा आंशिक', 0),
      PairviAiValue('event_status', 'partial', 'मुख्य परीक्षा आंशिक', 0),
      PairviAiValue(
        'event_reason',
        'अगली सुनवाई पर जारी',
        'अगली सुनवाई पर जारी',
        0,
      ),
      PairviAiValue('event_date', '2026-12-09', '2026-12-09', 0),
      PairviAiValue('hearing_id', '7', '7', 0),
      PairviAiValue('document_id', '9', '9', 0),
    ], []);
    final reviewed = PairviAiFormPolicy.validate(
      original: proposal,
      selected: PairviAiCase(proposal.fields.skip(1).toList(), const []),
      form: PairviAiForm.witnessEvent,
      eventKind: 'chief',
      allowedFields: const {'event_status', 'event_reason'},
      allowedEventStatuses: WitnessEvent.options['chief']!.toSet(),
    );
    expect(reviewed.fields.map((field) => field.key).toSet(), {
      'event_status',
      'event_reason',
    });
    expect(reviewed.value('event_status'), 'partial');
    expect(reviewed.value('event_date'), isEmpty);
    expect(reviewed.value('hearing_id'), isEmpty);
    expect(reviewed.value('document_id'), isEmpty);
  });

  test('AI cannot skip the initial summons-issued event', () {
    const proposal = PairviAiCase([
      PairviAiValue('event_kind', 'summons', 'समन तामील', 0),
      PairviAiValue('event_status', 'served', 'समन तामील', 0),
    ], []);
    final initialChoices = WitnessEvent.options['summons']!
        .where((status) => WitnessEvent.canTransitionSummons(null, status))
        .toSet();
    expect(
      () => PairviAiFormPolicy.validate(
        original: proposal,
        selected: PairviAiCase([proposal.fields[1]], const []),
        form: PairviAiForm.witnessEvent,
        eventKind: 'summons',
        allowedEventStatuses: initialChoices,
      ),
      throwsA(isA<PairviAiException>()),
    );
  });
}
