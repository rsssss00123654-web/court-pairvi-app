import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/screens/dak_form_screen.dart';
import 'package:court_pairvi_register/screens/dak_widgets.dart';

Future<void> _pumpPhone(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(1.6)),
        child: child!,
      ),
      home: child,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      250,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('dak-form')),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 40,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _waitForReview(WidgetTester tester) async {
  // The receiving form stays busy until the operator accepts/cancels review.
  // Its indeterminate progress indicator is intentionally still animating;
  // readiness is the visible review dialog, not global animation quiescence.
  final title = find.text('पहचानी जानकारी जाँचें').hitTestable();
  await tester.pump();
  for (var attempt = 0; attempt < 30 && title.evaluate().isEmpty; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(
    title,
    findsOneWidget,
    reason: 'Local OCR review did not become ready',
  );
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  test(
    'PDF page choices are bounded and preserve explicit original page numbers',
    () {
      expect(parseDakPages('1-2, 21', pageCount: 21), [1, 2, 21]);
      expect(parseDakPages('9-12', pageCount: 15), [9, 10, 11, 12]);
      expect(parseDakPages('3,1', pageCount: 3), [1, 3]);
      for (final invalid in [
        '',
        '0',
        '22',
        '1-21',
        '2-1',
        '1,1',
        '1-2,2',
        '-1',
        '1,',
        '1;x',
      ]) {
        expect(
          () => parseDakPages(invalid, pageCount: 21),
          throwsFormatException,
          reason: invalid,
        );
      }
      expect(
        () => parseDakPages('1-1000000000', pageCount: 1000000000),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'surrender form keeps crime and section optional on a narrow large-text phone',
    (tester) async {
      await _pumpPhone(
        tester,
        DakFormScreen(
          record: const DakRecord(
            receivedDate: '2026-12-12',
            category: DakCategory.surrenderApplication,
          ),
          onDataChanged: () {},
        ),
      );
      for (final key in [
        'crime_no',
        'sections',
        'applicant_name',
        'court_name',
        'next_date',
      ]) {
        final field = find.byKey(ValueKey('dak-field-$key'));
        await _reveal(tester, field);
        final widget = tester.widget<TextFormField>(field);
        expect(widget.validator?.call(''), isNull);
        expect(tester.takeException(), isNull);
      }
      await _reveal(tester, find.byKey(const ValueKey('dak-save')));
      expect(
        find.byKey(const ValueKey('dak-save')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local OCR review preserves an existing name until explicitly selected',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DakFormScreen(
            record: const DakRecord(
              receivedDate: '2026-12-12',
              category: DakCategory.surrenderApplication,
              fields: {'applicant_name': 'पहले से दर्ज नाम'},
            ),
            onDataChanged: () {},
          ),
        ),
      );
      final paste = find.byKey(const ValueKey('dak-paste-text'));
      await _reveal(tester, paste);
      await tester.tap(paste);
      await tester.pumpAndSettle();
      final input = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(
        input,
        'प्रार्थना पत्र आत्मसमर्पण\nआवेदक का नाम: राम प्रसाद\nन्यायालय का नाम: CJM-18',
      );
      await tester.tap(find.text('जानकारी पढ़ें'));
      await _waitForReview(tester);
      expect(find.text('पहचानी जानकारी जाँचें'), findsOneWidget);
      final nameCheckbox = find.widgetWithText(
        CheckboxListTile,
        'आवेदक का नाम: राम प्रसाद',
      );
      expect(nameCheckbox, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(nameCheckbox).value, isFalse);
      await tester.tap(find.text('फॉर्म में भरें'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('dak-field-applicant_name'));
      // The form was scrolled down to the import action; return to the top first.
      await tester.drag(
        find.byKey(const ValueKey('dak-form')),
        const Offset(0, 2500),
      );
      await tester.pumpAndSettle();
      await _reveal(tester, field);
      expect(
        tester.widget<TextFormField>(field).controller!.text,
        'पहले से दर्ज नाम',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
