import 'package:court_pairvi_register/screens/case_text_entry_dialog.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/dak_learning_store.dart';

void main() {
  testWidgets('an all-unrecognized paste can explicitly learn before filling', (tester) async {
    final store = TestDakLearningStore();
    CaseTextResult? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
      Scaffold(body: TextButton(onPressed: () async {
        result = await showDialog<CaseTextResult>(context:context,
          builder: (_) => CaseTextEntryDialog(learningStore:store));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('case-text-input')),
        'सुनवाई दिवस: 25/01/2027');
    await tester.tap(find.byKey(const ValueKey('case-text-parse')));
    await tester.pumpAndSettle();
    final teach = find.byKey(const ValueKey('case-text-teach-सुनवाई दिवस'));
    await tester.ensureVisible(teach);
    await tester.pumpAndSettle();
    expect(result,isNull);
    expect(store.values,isEmpty);
    await tester.tap(teach);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('case-text-teach-field-next_date')));
    await tester.pumpAndSettle();
    expect(result,isNull);
    await tester.tap(find.byKey(const ValueKey('case-text-review-learned')));
    await tester.pumpAndSettle();
    expect(result!.proposal.value('next_date'),'2027-01-25');
    expect(store.values.values.join(),isNot(contains('25/01/2027')));
  });
}
