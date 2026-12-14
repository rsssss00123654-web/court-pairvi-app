import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/screens/bulk_case_delete_screen.dart';

CaseModel item(int id, {String? archived, String? deleted}) => CaseModel.fromMap({
  'id':id,'mukadma_no':'$id/2026','crime_no':'$id','year':2025,
  'parties':'Synthetic $id','thana':'Test','court_name':'CJM',
  'next_date':'2027-01-15','archived_at_utc':archived,'deleted_at_utc':deleted,
});

void main() {
  testWidgets('choose only selected active cases; cancel and select all', (tester) async {
    List<CaseModel>? result;
    final cases = [item(1),item(2),item(3,archived:'2026-12-01'),item(4,deleted:'2026-12-01')];
    await tester.pumpWidget(MaterialApp(home: Builder(builder:(context) => Scaffold(
      body: TextButton(onPressed: () async {
        result = await Navigator.of(context).push<List<CaseModel>>(
          MaterialPageRoute(builder: (_) => BulkCaseDeleteScreen(cases:cases)));
      }, child: const Text('Open')),
    ))));
    await tester.tap(find.text('Open')); await tester.pumpAndSettle();
    final next = find.byKey(const ValueKey('bulk-delete-next'));
    expect(tester.widget<FilledButton>(next).onPressed,isNull);
    expect(find.byKey(const ValueKey('bulk-delete-case-3')),findsNothing);
    expect(find.byKey(const ValueKey('bulk-delete-case-4')),findsNothing);
    await tester.tap(find.byKey(const ValueKey('bulk-delete-case-1')));
    await tester.pumpAndSettle();
    expect(find.text('चयनित: 1 / 2'),findsOneWidget);
    await tester.tap(find.text('रद्द करें')); await tester.pumpAndSettle();
    expect(result,isNull);
    await tester.tap(find.text('Open')); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bulk-delete-all'))); await tester.pumpAndSettle();
    expect(find.text('चयनित: 2 / 2'),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bulk-delete-case-1'))); await tester.pumpAndSettle();
    await tester.tap(next); await tester.pumpAndSettle();
    expect(result!.map((c) => c.id).toList(),[2]);
  });

  testWidgets('oversized list cannot select all automatically', (tester) async {
    await tester.pumpWidget(MaterialApp(home:BulkCaseDeleteScreen(
      cases:List.generate(201,(i)=>item(i+1)))));
    expect(tester.widget<TextButton>(find.byKey(const ValueKey('bulk-delete-all'))).onPressed,isNull);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('bulk-delete-next'))).onPressed,isNull);
    expect(find.text('चयनित: 0 / 201'),findsOneWidget);
  });
}
