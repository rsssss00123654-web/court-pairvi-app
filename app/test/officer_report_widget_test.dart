import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/officer_report_columns.dart';
import 'package:court_pairvi_register/screens/officer_report_screen.dart';
import 'package:court_pairvi_register/screens/officer_report_column_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'officer_report_columns_test.dart' show MemoryStore, item;

Finder key(String value) => find.byKey(ValueKey(value));

Future<void> reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    // Lazy lists may have disposed a target ABOVE the current viewport.
    // Start from the top before searching downwards, rather than assuming
    // every missing target is below the current scroll offset.
    final picker = key('report-column-list');
    final root = picker.evaluate().isNotEmpty ? picker : key('screen-report');
    final scrollable = find.descendant(
      of: root,
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(finder, 240,
          scrollable: scrollable, maxScrolls: 60);
    }
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('picker supports all, none, individual selection and cancel', (tester) async {
    Set<OfficerReportColumn>? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
      Scaffold(body: TextButton(onPressed: () async {
        result = await Navigator.of(context).push<Set<OfficerReportColumn>>(
          MaterialPageRoute(builder: (_) => const OfficerReportColumnPicker(selected: {})));
      }, child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(key('report-columns-all'));
    await tester.pumpAndSettle();
    await reveal(tester, key('report-column-caseNo'));
    expect(tester.widget<CheckboxListTile>(key('report-column-caseNo')).value, isTrue);
    // Check a distant field too, then return to the top of the lazy list.
    await reveal(tester, key('report-column-nextAction'));
    expect(tester.widget<CheckboxListTile>(key('report-column-nextAction')).value, isTrue);
    await reveal(tester, key('report-columns-none'));
    await tester.tap(key('report-columns-none'));
    await tester.pumpAndSettle();
    await reveal(tester, key('report-column-nextAction'));
    expect(tester.widget<CheckboxListTile>(key('report-column-nextAction')).value, isFalse);
    await reveal(tester, key('report-column-caseNo'));
    expect(tester.widget<CheckboxListTile>(key('report-column-caseNo')).value, isFalse);
    await tester.tap(key('report-column-caseNo'));
    await tester.pumpAndSettle();
    await tester.tap(key('report-columns-apply'));
    await tester.pumpAndSettle();
    expect(result, {OfficerReportColumn.caseNo});
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(key('report-columns-all'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('dashboard remembers columns and disables PDF when none selected', (tester) async {
    final store = MemoryStore();
    await OfficerReportColumns.save(store, {});
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: OfficerReportScreen(
        columnStore: store, loadCases: () async => <CaseModel>[item]))));
      await tester.pumpAndSettle();
    }
    await open();
    await reveal(tester, key('report-preview-pdf'));
    expect(tester.widget<OutlinedButton>(key('report-preview-pdf')).onPressed, isNull);
    await reveal(tester, key('report-choose-columns'));
    await tester.tap(key('report-choose-columns'));
    await tester.pumpAndSettle();
    await reveal(tester, key('report-column-caseNo'));
    await tester.tap(key('report-column-caseNo'));
    await tester.pumpAndSettle();
    await tester.tap(key('report-columns-apply'));
    await tester.pumpAndSettle();
    expect(await OfficerReportColumns.load(store), {OfficerReportColumn.caseNo});
    await reveal(tester, key('report-preview-pdf'));
    expect(tester.widget<OutlinedButton>(key('report-preview-pdf')).onPressed, isNotNull);
    await reveal(tester, key('report-case-1'));
    await tester.tap(key('report-case-1'));
    await tester.pumpAndSettle();
    await reveal(tester, key('report-preview-pdf'));
    expect(tester.widget<OutlinedButton>(key('report-preview-pdf')).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    await reveal(tester, key('report-choose-columns'));
    await tester.tap(key('report-choose-columns'));
    await tester.pumpAndSettle();
    await reveal(tester, key('report-column-caseNo'));
    expect(tester.widget<CheckboxListTile>(key('report-column-caseNo')).value, isTrue);
    expect(tester.takeException(), isNull);
  });
}
