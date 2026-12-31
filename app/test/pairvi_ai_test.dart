import 'dart:convert';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_form_policy.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> value(
  String key,
  String text, {
  String? evidence,
  int page = 0,
}) => {'key': key, 'value': text, 'evidence': evidence ?? text, 'page': page};

String response(
  List<Map<String, Object>> fields, {
  List<Map<String, Object>> people = const [],
  String action = 'caseDraft',
}) => jsonEncode({
  'action': action,
  'query': '',
  'cases': [
    {'fields': fields, 'people': people},
  ],
});

PairviAiPlan decode(
  String payload,
  String instruction, {
  PairviAiForm form = PairviAiForm.caseDraft,
  bool document = false,
}) => PairviAiDecoder.decode(
  payload,
  instruction: instruction,
  hasDocument: document,
  documentPages: document ? 2 : 0,
  caseOnly: true,
  form: form,
);

void main() {
  test('AI field evidence strength is assigned only after source validation', () {
    final accepted = decode(response([
      value('case_no', '12/2026', evidence: 'मुकदमा संख्या 12/2026'),
    ]), 'मुकदमा संख्या 12/2026');
    expect(accepted.cases.single.fields.single.confidence, inInclusiveRange(50, 95));
    final rejected = decode(response([
      value('case_no', '13/2026', evidence: 'मुकदमा संख्या 12/2026'),
    ]), 'मुकदमा संख्या 12/2026');
    expect(rejected.cases.single.fields, isEmpty);
  });

  test('local navigation tolerates speech sentence punctuation without changing search text', () {
    expect(
      PairviLocalCommands.interpret('Open register.')!.action,
      PairviAiAction.register,
    );
    expect(
      PairviLocalCommands.interpret('रजिस्टर खोलें।')!.action,
      PairviAiAction.register,
    );
    expect(
      PairviLocalCommands.interpret('search: R.S. 12/2026')!.query,
      'R.S. 12/2026',
    );
    expect(PairviLocalCommands.interpret('delete all records'), isNull);
  });

  test('task instructions use their own fields and strict full dates', () {
    final plan = PairviLocalCommands.interpret(
      'कार्य: पत्र तैयार करें\nप्राथमिकता: उच्च\nनियत तारीख: १५/१२/२०२६',
      caseOnly: true,
      form: PairviAiForm.task,
    )!;
    expect(plan.cases.single.value('task_title'), 'पत्र तैयार करें');
    expect(plan.cases.single.value('task_priority'), 'high');
    expect(plan.cases.single.value('task_due_date'), '2026-12-15');
    expect(plan.cases.single.people, isEmpty);
    expect(
      PairviAiRegistry.normalize(
        'task_due_date',
        '1999-12-31',
        form: PairviAiForm.task,
      ),
      isNull,
    );
    expect(
      PairviAiRegistry.normalize(
        'task_due_date',
        '2026-02-30',
        form: PairviAiForm.task,
      ),
      isNull,
    );
    expect(
      PairviAiRegistry.normalize(
        'task_title',
        List.filled(121, 'a').join(),
        form: PairviAiForm.task,
      ),
      isNull,
    );
  });

  test('conflicting local task values are omitted, not last-write-wins', () {
    final plan = PairviLocalCommands.interpret(
      'कार्य: पत्र तैयार करें\nप्राथमिकता: उच्च\nप्राथमिकता: निम्न',
      caseOnly: true,
      form: PairviAiForm.task,
    )!;
    expect(plan.cases.single.value('task_priority'), isEmpty);
    expect(plan.cases.single.value('task_title'), 'पत्र तैयार करें');
  });

  test(
    'task model response cannot change case state, IDs, reminder or SQL',
    () {
      final result = decode(
        response([
          value('task_title', 'Prepare list'),
          value('stage', 'साक्ष्य'),
          value('case_no', '77'),
          value('reminder_at_utc', '2026-12-13T03:30:00Z'),
          value('sql', 'DELETE FROM cases'),
        ]),
        'Prepare list साक्ष्य 77 2026-12-13T03:30:00Z DELETE FROM cases',
        form: PairviAiForm.task,
      );
      expect(result.cases.single.fields.map((v) => v.key), ['task_title']);
    },
  );

  test(
    'navigation and unknown actions cannot be decoded as a form proposal',
    () {
      expect(
        () => decode(response([], action: 'backup'), ''),
        throwsA(isA<PairviAiException>()),
      );
      expect(
        () => decode(response([], action: 'delete'), ''),
        throwsA(isA<PairviAiException>()),
      );
      expect(() => decode('[]', ''), throwsA(isA<PairviAiException>()));
    },
  );

  test('operator evidence must be present and values must occur in their own quote', () {
    final result = decode(
      response([
        value('task_title', 'Invented task', evidence: 'Actual task'),
        value('task_due_date', '2026-12-15', evidence: '2026-12-15', page: 1),
      ]),
      'Actual task',
      form: PairviAiForm.task,
    );
    expect(result.cases, isEmpty);
  });

  test('option is not accepted from an unrelated source phrase', () {
    final result = decode(
      response([
        value('task_title', 'Prepare list'),
        value('task_priority', 'high', evidence: 'Prepare list'),
      ]),
      'Prepare list',
      form: PairviAiForm.task,
    );
    expect(result.cases.single.value('task_priority'), isEmpty);
    expect(
      PairviAiRegistry.optionInEvidence('event_status', 'active', 'inactive'),
      isFalse,
    );
    expect(
      PairviAiRegistry.optionInEvidence(
        'task_priority',
        'high',
        'प्राथमिकता: उच्च',
      ),
      isTrue,
    );
  });

  test('ambiguous dates and out-of-range source pages are not imported', () {
    final result = decode(
      response([
        value(
          'next_date',
          '2026-12-15',
          evidence: '15/12/2026 और 16/12/2026',
          page: 1,
        ),
        value('court', 'CJM', page: 3),
      ]),
      '',
      document: true,
    );
    expect(result.cases, isEmpty);
  });

  test(
    'conflicting identity in a record is rejected even when hidden from review',
    () {
      expect(
        () => decode(
          response([
            value('crime_no', '12'),
            value('crime_no', '99'),
            value('order_note', 'Order noted'),
          ]),
          '12 99 Order noted',
          form: PairviAiForm.hearing,
        ),
        throwsA(isA<PairviAiException>()),
      );
    },
  );

  test(
    'witness proposal preserves explicit father, address, mobile and PNO',
    () {
      const evidence =
          'राम पिता मोहन निवासी रामनगर मोबाइल 9876543210 PNO 123456789';
      final plan = decode(
        response(
          [],
          people: [
            {
              'kind': 'witness',
              'name': value('name', 'राम', evidence: evidence),
              'details': [
                value('relationship', 'पिता', evidence: evidence),
                value('relative_name', 'मोहन', evidence: evidence),
                value('residence', 'रामनगर', evidence: evidence),
                value('phone', '9876543210', evidence: evidence),
                value('pno', '123456789', evidence: evidence),
              ],
            },
          ],
        ),
        evidence,
        form: PairviAiForm.witness,
      );
      final person = plan.cases.single.people.single;
      expect(person.value('relative_name'), 'मोहन');
      expect(person.value('residence'), 'रामनगर');
      expect(person.value('phone'), '9876543210');
      expect(person.value('pno'), '123456789');
    },
  );

  test(
    'husband evidence does not become father and police initials remain valid',
    () {
      final plan = decode(
        response(
          [],
          people: [
            {
              'kind': 'witness',
              'name': value(
                'name',
                'उ०नि० राम',
                evidence: 'उ०नि० राम पति मोहन',
              ),
              'details': [value('relationship', 'पिता', evidence: 'पति मोहन')],
            },
          ],
        ),
        'उ०नि० राम पति मोहन',
        form: PairviAiForm.witness,
      );
      expect(plan.cases.single.people.single.name.value, 'उ०नि० राम');
      expect(plan.cases.single.people.single.value('relationship'), isEmpty);
    },
  );

  test('task and hearing forms reject people and unrelated fields', () {
    final plan = decode(
      response(
        [value('order_note', 'Order noted')],
        people: [
          {
            'kind': 'witness',
            'name': value('name', 'राम'),
            'details': <Object>[],
          },
        ],
      ),
      'Order noted राम',
      form: PairviAiForm.hearing,
    );
    expect(plan.cases.single.people, isEmpty);
    expect(plan.cases.single.value('order_note'), 'Order noted');
  });

  test(
    'full original proposal prevents applying hidden wrong-case identity',
    () {
      const identity = PairviAiValue('crime_no', '99', '99', 0);
      const note = PairviAiValue('order_note', 'Order noted', 'Order noted', 0);
      expect(
        () => PairviAiFormPolicy.validate(
          original: const PairviAiCase([identity, note], []),
          selected: const PairviAiCase([note], []),
          form: PairviAiForm.hearing,
          caseIdentity: const {'crime_no': '12'},
        ),
        throwsA(isA<PairviAiException>()),
      );
    },
  );

  test(
    'same name with different explicit father or PNO is a different witness',
    () {
      for (final names in [
        ('राम पिता मोहन', 'राम पिता सोहन'),
        ('राम PNO 123456', 'राम PNO 987654'),
      ]) {
        final identity = PairviAiValue(
          'event_witness_name',
          names.$1,
          names.$1,
          0,
        );
        const note = PairviAiValue(
          'event_reason',
          'रिकॉर्ड जाँचें',
          'रिकॉर्ड जाँचें',
          0,
        );
        expect(
          () => PairviAiFormPolicy.validate(
            original: PairviAiCase([identity, note], const []),
            selected: const PairviAiCase([note], []),
            form: PairviAiForm.witnessEvent,
            witnessName: names.$2,
          ),
          throwsA(isA<PairviAiException>()),
        );
      }
    },
  );

  test('request schema is scoped and includes only explicitly supplied user content', () {
    final body = PairviAiClient.requestBody(
      'कार्य: Prepare list',
      caseOnly: true,
      form: PairviAiForm.task,
    );
    final user = (body['contents'] as List).single as Map;
    expect(user['parts'], [
      {'text': 'कार्य: Prepare list'},
    ]);
    expect(body.containsKey('tools'), isFalse);
    expect(PairviAiRegistry.fieldsFor(PairviAiForm.task).keys.toSet(), {
      'task_title',
      'task_priority',
      'task_due_date',
    });
    expect(
      () => PairviAiClient.requestBody(
        'test',
        caseOnly: true,
        form: PairviAiForm.task,
        eventKind: 'chief',
      ),
      throwsA(isA<PairviAiException>()),
    );
  });
}
