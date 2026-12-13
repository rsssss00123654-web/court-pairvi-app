import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const letters =
    'प्रार्थना पत्र आत्मसमर्पण, न्यायालय नमूना न्यायालय, '
    'अपराध संख्या 25/2025, धारा 323,504 ipc, आवेदक परीक्षण एक, तारीख पेशी 17-12-2026।\n\n'
    'साक्षी सम्मन, न्यायालय नमूना न्यायालय, मुकदमा संख्या 12/2024, '
    'अपराध संख्या 11/2024, धारा 506 ipc, साक्षी परीक्षण दो, तारीख पेशी 25-12-2026।';

void main() {
  testWidgets('intake retains every proposal before closing AI route', (
    tester,
  ) async {
    PairviAiScreenResult? result;
    final retained = <PairviAiPlan>[];
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                result = await Navigator.of(context).push<PairviAiScreenResult>(
                  MaterialPageRoute(
                    builder: (_) => PairviAiScreen(
                      caseOnly: true,
                      form: PairviAiForm.dak,
                      initialInstruction: letters,
                      sendInitialInstruction: true,
                      onDakRequest: (text, attachments) async {
                        expect(text, letters);
                        events.add('input');
                      },
                      onDakPlan: (plan, text, attachments) async {
                        retained.add(plan);
                        events.add('plan');
                      },
                    ),
                  ),
                );
                events.add('returned');
              },
              child: const Text('Open intake'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open intake'));
    await tester.pumpAndSettle();
    expect(retained.single.cases.length, 2);
    expect(result!.plan.cases.length, 2);
    expect(result!.selection, isNull);
    expect(events, ['input', 'plan', 'returned']);
    expect(tester.takeException(), isNull);
  });

  for (final failBeforePlan in [false, true]) {
    testWidgets(
      'failed ${failBeforePlan ? 'input' : 'draft'} persistence can retry without losing proposals',
      (tester) async {
        var attempts = 0;
        var requestAttempts = 0;
        PairviAiScreenResult? result;
        PairviAiPlan? original;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () async {
                    result = await Navigator.of(context)
                        .push<PairviAiScreenResult>(
                          MaterialPageRoute(
                            builder: (_) => PairviAiScreen(
                              caseOnly: true,
                              form: PairviAiForm.dak,
                              initialInstruction: letters,
                              sendInitialInstruction: true,
                              onDakRequest: (_, __) async {
                                requestAttempts++;
                                if (failBeforePlan && requestAttempts == 1) {
                                  throw StateError('ड्राफ्ट लेखन परीक्षण विफल');
                                }
                              },
                              onDakPlan: (plan, _, __) async {
                                attempts++;
                                if (!failBeforePlan && attempts == 1) {
                                  original = plan;
                                  throw StateError('ड्राफ्ट लेखन परीक्षण विफल');
                                }
                                if (!failBeforePlan) {
                                  expect(identical(plan, original), isTrue);
                                }
                              },
                            ),
                          ),
                        );
                  },
                  child: const Text('Open intake'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open intake'));
        await tester.pumpAndSettle();
        expect(result, isNull);
        expect(
          find.textContaining('ड्राफ्ट लेखन परीक्षण विफल'),
          findsOneWidget,
        );
        final retry = find.byKey(const ValueKey('pairvi-ai-retry-1'));
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(requestAttempts, 2);
        expect(attempts, failBeforePlan ? 1 : 2);
        expect(result!.plan.cases.length, 2);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
