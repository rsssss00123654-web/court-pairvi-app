import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('context takes immutable snapshots of mutable form state', () {
    final fields = {'task_title': '', 'task_priority': 'normal'};
    final identity = {'case_no': '77/2026'};
    final allowed = {'task_title', 'task_due_date'};
    final context = PairviAiContext(
      form: PairviAiForm.task,
      currentValues: fields,
      caseIdentity: identity,
      allowedFields: allowed,
    );

    fields['task_title'] = 'बदला हुआ काम';
    identity['case_no'] = '88/2026';
    allowed.clear();

    expect(context.currentValues['task_title'], '');
    expect(context.caseIdentity['case_no'], '77/2026');
    expect(context.allowedFields, {'task_title', 'task_due_date'});
    expect(context.suggestions.map((s) => s.label), [
      'काम का विवरण',
      'काम की अंतिम तारीख',
    ]);
    expect(
      () => context.currentValues['task_title'] = 'नया',
      throwsUnsupportedError,
    );
    expect(() => context.caseIdentity.clear(), throwsUnsupportedError);
    expect(() => context.allowedFields!.clear(), throwsUnsupportedError);
    expect(() => context.summaryLines.clear(), throwsUnsupportedError);
    expect(() => context.missingLabels.clear(), throwsUnsupportedError);
    expect(() => context.suggestions.clear(), throwsUnsupportedError);
  });

  test('case suggestions identify empty information without inventing it', () {
    final context = PairviAiContext(
      form: PairviAiForm.caseDraft,
      currentValues: {
        'case_no': '77/2026',
        'crime_no': '19/2026',
        'year': '2026',
        'thana': 'थाना परीक्षण',
        'sections': '—',
        'court': 'न्यायालय परीक्षण',
        'next_date': ' ',
      },
    );

    expect(context.title, 'केस फॉर्म');
    expect(context.summaryLines, contains('मुकदमा संख्या: 77/2026'));
    expect(context.missingLabels, ['अधिनियम और धाराएँ', 'अगली पेशी की तारीख']);
    expect(context.suggestions.map((s) => s.label), [
      'धाराएँ जोड़ें',
      'अगली पेशी भरें',
    ]);
    expect(
      context.suggestions.every((s) => !s.instruction.contains('77/2026')),
      isTrue,
    );
  });

  test(
    'suggestions never copy local case, witness or current field values',
    () {
      for (final form in PairviAiForm.values) {
        final context = PairviAiContext(
          form: form,
          currentValues: {
            'remarks': 'LOCAL-PRIVATE-NOTE-ONLY',
            'role': 'LOCAL-PRIVATE-ROLE-ONLY',
            'event_status': 'absent',
          },
          caseIdentity: {'case_no': 'LOCAL-PRIVATE-CASE-ONLY'},
          witnessName: 'LOCAL-PRIVATE-WITNESS-ONLY',
          eventKind: 'attendance',
        );
        final prompts = context.suggestions
            .map(
              (suggestion) => '${suggestion.label} ${suggestion.instruction}',
            )
            .join('\n');
        expect(prompts, isNot(contains('LOCAL-PRIVATE')));
        expect(
          context.summaryLines,
          contains('मुकदमा संख्या: LOCAL-PRIVATE-CASE-ONLY'),
        );
        expect(
          context.summaryLines,
          contains('साक्षी: LOCAL-PRIVATE-WITNESS-ONLY'),
        );
      }
    },
  );

  test(
    'combined witness identity does not falsely imply a missing address',
    () {
      final context = PairviAiContext(
        form: PairviAiForm.witness,
        currentValues: {
          'name': 'राम पुत्र श्याम निवासी परीक्षण गाँव',
          'phone': '',
          'role': 'PW1',
        },
        allowedFields: const {},
      );

      expect(context.missingLabels, ['मोबाइल नंबर']);
      expect(context.suggestions.map((s) => s.label), ['साक्षी का मोबाइल']);
      expect(context.summaryLines.single, contains('राम पुत्र श्याम'));
    },
  );

  test('separate witness identity controls are assessed when supplied', () {
    final context = PairviAiContext(
      form: PairviAiForm.witness,
      currentValues: {
        'name': 'राम',
        'relative_name': '',
        'residence': 'अज्ञात',
        'phone': '9999999999',
        'role': 'PW1',
      },
    );

    expect(context.missingLabels, ['पिता / संबंधी का नाम', 'पूरा पता']);
    expect(context.suggestions.map((s) => s.label), ['साक्षी का पूरा विवरण']);
  });

  test('hearing suggestions distinguish recorded and next hearing dates', () {
    final context = PairviAiContext(
      form: PairviAiForm.hearing,
      currentValues: {
        'hearing_date': '2026-12-12',
        'next_date': '',
        'stage': 'साक्ष्य',
        'order_note': '',
      },
    );

    expect(context.missingLabels, ['अगली पेशी की तारीख', 'कार्यवाही का विवरण']);
    expect(context.suggestions.map((s) => s.label), [
      'कार्यवाही का विवरण',
      'अगली पेशी भरें',
    ]);
    expect(context.suggestions.last.instruction, contains('अगली तय पेशी'));
  });

  test(
    'witness event context respects field restrictions and explicit kind',
    () {
      final context = PairviAiContext(
        form: PairviAiForm.witnessEvent,
        currentValues: {'event_status': 'absent', 'event_reason': ''},
        eventKind: 'attendance',
        allowedFields: {'event_status', 'event_reason'},
      );

      expect(context.title, 'साक्षी इतिहास फॉर्म');
      expect(context.summaryLines, contains('कार्यवाही: उपस्थिति'));
      expect(context.missingLabels, ['कारण / टिप्पणी']);
      expect(context.suggestions.map((s) => s.label), ['कारण / टिप्पणी']);
      expect(
        context.suggestions.any((s) => s.label.contains('तारीख')),
        isFalse,
      );
    },
  );

  test('unknown kinds and optional empty reasons are not invented', () {
    final context = PairviAiContext(
      form: PairviAiForm.witnessEvent,
      currentValues: {
        'event_status': 'present',
        'event_date': '2026-12-12',
        'event_reason': '',
      },
      eventKind: 'unrecognized-local-value',
    );

    expect(context.summaryLines, isEmpty);
    expect(context.missingLabels, isEmpty);
    expect(context.suggestions, isEmpty);
  });

  test('all-complete task has no needless fill prompts', () {
    final context = PairviAiContext(
      form: PairviAiForm.task,
      currentValues: {
        'task_title': 'पत्र तैयार करें',
        'task_priority': 'normal',
        'task_due_date': '2026-12-15',
      },
    );

    expect(context.missingLabels, isEmpty);
    expect(context.suggestions, isEmpty);
  });

  test('visible summaries stay bounded and do not mutate original values', () {
    final longName = List.filled(200, 'राम').join('\n');
    final context = PairviAiContext(
      form: PairviAiForm.witness,
      witnessName: longName,
    );

    expect(context.summaryLines.single.length, lessThan(180));
    expect(context.summaryLines.single, isNot(contains('\n')));
    expect(context.summaryLines.single, endsWith('…'));
    expect(context.witnessName, longName);
  });
}
