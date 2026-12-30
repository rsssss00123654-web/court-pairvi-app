import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/ui/confirm_delete.dart';

void main() {
  testWidgets('CP-012 shared dialog preserves confirm, cancel and dismissal', (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
      TextButton(onPressed: () async {
        result = await confirmDelete(context, title: 'Synthetic delete', message: 'Synthetic item');
      }, child: const Text('Open')))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('रद्द करें'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('हटाएँ'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
