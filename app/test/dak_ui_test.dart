import 'dart:async';
import 'dart:typed_data';
import 'support/dak_learning_store.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/screens/dak_form_screen.dart';
import 'package:court_pairvi_register/screens/dak_widgets.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_form.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';

DakFormPersistence _persistence(Future<int> Function(DakRecord) save) =>
    DakFormPersistence(
      attachments: (_) async => [],
      findDuplicates: (_) async => [],
      save: (record, _) => save(record),
      reconcileReminders: () async {},
    );

Future<void> _openForm(
  WidgetTester tester,
  DakFormScreen form,
  void Function(bool?) closed,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () async {
              closed(
                await Navigator.of(context)
                    .push<bool>(MaterialPageRoute(builder: (_) => form)),
              );
            },
            child: const Text('Open DAK form'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open DAK form'));
  await tester.pumpAndSettle();
}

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
  testWidgets('High Court Dak has an editable and persisted receiving court', (tester) async {
    DakRecord? saved;
    await _openForm(tester, DakFormScreen(
      learningStore: TestDakLearningStore(),
      record: const DakRecord(
        id: 9, receivedDate: '2026-12-12', category: DakCategory.highCourt,
        fields: {'appeal_no': '11/2026'},
      ),
      persistence: _persistence((record) async { saved = record; return 9; }),
      onDataChanged: () {},
    ), (_) {});
    final court = find.byKey(const ValueKey('dak-field-court_name'));
    await _reveal(tester, court);
    expect(tester.widget<TextFormField>(court).controller!.text, isEmpty);
    await tester.enterText(court, 'ACJM-12');
    final save = find.byKey(const ValueKey('dak-save'));
    await _reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved!.value('court_name'), 'ACJM-12');
    expect(saved!.value('appeal_no'), '11/2026');
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing generic Other preserves previously stored hidden values', (tester) async {
    DakRecord? saved;
    await _openForm(tester, DakFormScreen(
      learningStore: TestDakLearningStore(),
      record: const DakRecord(
        id: 9, receivedDate: '2026-12-12', category: DakCategory.other,
        fields: {'subject': 'सामान्य पत्र', 'applicant_name': 'पुराना परीक्षण'},
      ),
      persistence: _persistence((record) async { saved = record; return 9; }),
      onDataChanged: () {},
    ), (_) {});
    final save = find.byKey(const ValueKey('dak-save'));
    await _reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved!.fields['applicant_name'], 'पुराना परीक्षण');
    expect(saved!.value('applicant_name'), isEmpty);
    expect(tester.takeException(), isNull);
  });


  testWidgets('legacy witness identity is one box; unchanged fields and separate mobile survive save', (tester) async {
    DakRecord? saved;
    await _openForm(tester, DakFormScreen(
      learningStore: TestDakLearningStore(),
      record: const DakRecord(
        receivedDate: '2026-12-12',
        category: DakCategory.witnessSummons,
        fields: {
          'recipient_name': 'उदाहरण साक्षी',
          'father_name': 'उदाहरण पिता',
          'address': 'उदाहरण गांव',
        },
      ),
      persistence: _persistence((record) async { saved = record; return 1; }),
      onDataChanged: () {},
    ), (_) {});
    final identity = find.byKey(const ValueKey('dak-field-recipient_name'));
    await _reveal(tester, identity);
    final field = tester.widget<TextFormField>(identity);
    expect(field.controller!.text, contains('उदाहरण साक्षी'));
    expect(field.controller!.text, contains('उदाहरण पिता'));
    expect(field.controller!.text, contains('उदाहरण गांव'));
    expect(find.byKey(const ValueKey('dak-field-father_name')), findsNothing);
    expect(find.byKey(const ValueKey('dak-field-address')), findsNothing);
    final phone = find.byKey(const ValueKey('dak-field-witness_phone'));
    await _reveal(tester, phone);
    await tester.enterText(phone, '9876543210');
    final save = find.byKey(const ValueKey('dak-save'));
    await _reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved!.fields['recipient_name'], 'उदाहरण साक्षी');
    expect(saved!.fields['father_name'], 'उदाहरण पिता');
    expect(saved!.fields['address'], 'उदाहरण गांव');
    expect(saved!.fields['witness_phone'], '9876543210');
    expect(tester.takeException(), isNull);
  });

  testWidgets('173(4) form omits crime, case and section inputs', (tester) async {
    await _pumpPhone(tester, DakFormScreen(
      learningStore: TestDakLearningStore(),
      record: const DakRecord(
        receivedDate: '2026-12-12',
        category: DakCategory.application1734,
      ),
      onDataChanged: () {},
    ));
    await _reveal(tester, find.byKey(const ValueKey('dak-field-court_name')));
    await _reveal(tester, find.byKey(const ValueKey('dak-field-applicant_name')));
    await _reveal(tester, find.byKey(const ValueKey('dak-field-opponent_name')));
    expect(find.byKey(const ValueKey('dak-field-father_name')), findsNothing);
    expect(find.byKey(const ValueKey('dak-field-address')), findsNothing);
    expect(find.byKey(const ValueKey('dak-field-opponent_address')), findsNothing);
    for (final key in DakRecord.retired1734Fields) {
      expect(find.byKey(ValueKey('dak-field-$key')), findsNothing);
    }
    await _reveal(tester, find.byKey(const ValueKey('dak-field-next_date')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cleared hearing date stays cleared after a category change or ordinary edit',
    (tester) async {
      for (final changeCategory in [false, true]) {
        DakRecord? saved;
        await _openForm(
          tester,
          DakFormScreen(learningStore: TestDakLearningStore(), 
            record: const DakRecord(
              id: 9,
              receivedDate: '2026-12-12',
              category: DakCategory.surrenderApplication,
              fields: {'next_date': '2027-01-02'},
              dueDate: '2027-01-02',
            ),
            persistence: _persistence((record) async {
              saved = record;
              return 9;
            }),
            onDataChanged: () {},
          ),
          (_) {},
        );
        if (changeCategory) {
          final category = tester.widget<DropdownButtonFormField<DakCategory>>(
            find.byType(DropdownButtonFormField<DakCategory>),
          );
          category.onChanged!(DakCategory.vehicleRelease);
          await tester.pumpAndSettle();
        }
        final date = find.byKey(const ValueKey('dak-field-next_date'));
        await _reveal(tester, date);
        expect(
          tester.widget<TextFormField>(date).controller!.text,
          '2027-01-02',
        );
        await tester.tap(
          find.descendant(of: date, matching: find.byTooltip('तारीख हटाएँ')),
        );
        await tester.pumpAndSettle();
        final save = find.byKey(const ValueKey('dak-save'));
        await _reveal(tester, save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(saved!.dueDate, isEmpty);
        expect(saved!.value('next_date'), isEmpty);
        expect(
          saved!.category,
          changeCategory
              ? DakCategory.vehicleRelease
              : DakCategory.surrenderApplication,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'manual GD information keeps exact text after field edits and cancelled regeneration',
    (tester) async {
      const information =
          '  पूरी सूचना, यथावत।\nअतिरिक्त व्यक्ति और पूरा पता।  ';
      DakRecord? saved;
      await _openForm(
        tester,
        DakFormScreen(learningStore: TestDakLearningStore(), 
          record: const DakRecord(
            receivedDate: '2026-12-12',
            category: DakCategory.application1734,
            fields: {'applicant_name': 'उदाहरण आवेदक'},
            informationText: information,
          ),
          persistence: _persistence((record) async {
            saved = record;
            return 1;
          }),
          onDataChanged: () {},
        ),
        (_) {},
      );
      final name = find.byKey(const ValueKey('dak-field-applicant_name'));
      await _reveal(tester, name);
      await tester.enterText(name, 'बदला हुआ उदाहरण नाम');
      final info = find.byKey(const ValueKey('dak-information'));
      await _reveal(tester, info);
      expect(tester.widget<TextFormField>(info).controller!.text, information);
      final prepare = find.byKey(const ValueKey('dak-information-prepare'));
      await _reveal(tester, prepare);
      await tester.tap(prepare);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('सूचना का पाठ बदलें?'), findsOneWidget);
      await tester.tap(find.text('रद्द'));
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('dak-save'));
      await _reveal(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved!.informationText, information);
      expect(saved!.value('applicant_name'), 'बदला हुआ उदाहरण नाम');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy common deadline is not silently promoted into a new hearing-date field',
    (tester) async {
      DakRecord? saved;
      await _openForm(
        tester,
        DakFormScreen(learningStore: TestDakLearningStore(), 
          record: const DakRecord(
            id: 9,
            receivedDate: '2026-12-12',
            category: DakCategory.application1734,
            dueDate: '2027-01-02',
          ),
          persistence: _persistence((record) async {
            saved = record;
            return 9;
          }),
          onDataChanged: () {},
        ),
        (_) {},
      );
      final hearing = find.byKey(const ValueKey('dak-field-next_date'));
      await _reveal(tester, hearing);
      expect(tester.widget<TextFormField>(hearing).controller!.text, isEmpty);
      final deadline = find.byKey(const ValueKey('dak-field-deadline'));
      await _reveal(tester, deadline);
      expect(
        tester.widget<TextFormField>(deadline).controller!.text,
        '2027-01-02',
      );
      final save = find.byKey(const ValueKey('dak-save'));
      await _reveal(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved!.dueDate, '2027-01-02');
      expect(saved!.value('next_date'), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'repeated save callbacks commit once and a refresh failure cannot reopen saving',
    (tester) async {
      final pending = Completer<int>();
      var saves = 0;
      DakRecord? saved;
      bool? result;
      await _openForm(
        tester,
        DakFormScreen(learningStore: TestDakLearningStore(), 
          initialCaseId: 17,
          persistence: _persistence((record) {
            saves++;
            saved = record;
            return pending.future;
          }),
          onDataChanged: () => throw StateError('View has closed'),
        ),
        (value) => result = value,
      );
      final button = find.byKey(const ValueKey('dak-save'));
      await _reveal(tester, button);
      // A disabled button is rebuilt on the next frame. Both invocations here
      // represent taps received before that frame, not separate operator saves.
      final save = tester.widget<FilledButton>(button).onPressed!;
      save();
      save();
      await tester.pump();
      expect(saves, 1);
      expect(saved!.caseId, 17);
      pending.complete(42);
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(result, isTrue);
      expect(find.byType(DakFormScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy vehicle deadline remains distinct after optional hearing field is added',
    (tester) async {
      DakRecord? saved;
      const original = DakRecord(
        id: 9,
        receivedDate: '2026-12-12',
        category: DakCategory.vehicleRelease,
        dueDate: '2027-01-02',
        fields: {'vehicle_no': 'XX01AA1234'},
      );
      await _openForm(
        tester,
        DakFormScreen(learningStore: TestDakLearningStore(), 
          record: original,
          persistence: _persistence((record) async {
            saved = record;
            return 9;
          }),
          onDataChanged: () {},
        ),
        (_) {},
      );
      final hearing = find.byKey(const ValueKey('dak-field-next_date'));
      await _reveal(tester, hearing);
      expect(tester.widget<TextFormField>(hearing).controller!.text, isEmpty);
      final deadline = find.byKey(const ValueKey('dak-field-deadline'));
      await _reveal(tester, deadline);
      expect(
        tester.widget<TextFormField>(deadline).controller!.text,
        original.dueDate,
      );
      final save = find.byKey(const ValueKey('dak-save'));
      await _reveal(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved!.dueDate, original.dueDate);
      expect(
        saved!.fields.containsKey('next_date'),
        isFalse,
        reason: 'A common deadline must not alter the category-specific source schema',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed document lookup can be retried in the same draft', (
    tester,
  ) async {
    var attempts = 0;
    await _openForm(
      tester,
      DakFormScreen(learningStore: TestDakLearningStore(), 
        record: const DakRecord(id: 9, receivedDate: '2026-12-12'),
        persistence: DakFormPersistence(
          attachments: (_) async {
            if (++attempts == 1) throw StateError('temporary read failure');
            return [];
          },
          findDuplicates: (_) async => [],
          save: (_, files) async => 9,
          reconcileReminders: () async {},
        ),
        onDataChanged: () {},
      ),
      (_) {},
    );
    final retry = find.byKey(const ValueKey('dak-retry-files'));
    await _reveal(tester, retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(retry, findsNothing);
    final attach = find.byKey(const ValueKey('dak-attach'));
    await _reveal(tester, attach);
    expect(tester.widget<OutlinedButton>(attach).onPressed, isNotNull);
  });

  testWidgets('rapid text-import actions open only one input dialog', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: DakFormScreen(learningStore: TestDakLearningStore(), onDataChanged: () {})),
    );
    final paste = find.byKey(const ValueKey('dak-paste-text'));
    await _reveal(tester, paste);
    final action = tester.widget<OutlinedButton>(paste).onPressed!;
    action();
    action();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget);
    await tester.tap(find.text('रद्द'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the form bridge snapshots prepared selected documents without sending them',
    (tester) async {
      // The bridge only forwards this local descriptor; no renderer or request
      // uses the synthetic PDF bytes in this test.
      final file = PairviAiAttachment(
        name: 'selected-pages.pdf',
        bytes: Uint8List.fromList('%PDF-synthetic'.codeUnits),
        mimeType: 'application/pdf',
        pages: 1,
        sourcePages: [21],
      );
      final files = [file];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  final request = requestPairviFormDraft(
                    context,
                    form: PairviAiForm.dak,
                    currentValues: const {},
                    initialAttachments: files,
                  );
                  files.clear();
                  await request;
                },
                child: const Text('Open selected source'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open selected source'));
      await tester.pumpAndSettle();
      final screen = tester.widget<PairviAiScreen>(find.byType(PairviAiScreen));
      expect(screen.initialAttachments, [file]);
      expect(screen.initialAttachments.single.sourcePages, [21]);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      Navigator.of(tester.element(find.byType(PairviAiScreen))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'existing DAK edit review shows original source page from the submitted snapshot',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DakFormScreen(learningStore: TestDakLearningStore(), 
            record: const DakRecord(id: 9, receivedDate: '2026-12-12'),
            persistence: _persistence((_) async => 9),
            onDataChanged: () {},
          ),
        ),
      );
      final ai = find.byKey(const ValueKey('dak-ai'));
      await _reveal(tester, ai);
      await tester.tap(ai);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      const source = PairviAiCase([
        PairviAiValue(
          'dak_category',
          'surrenderApplication',
          'प्रार्थना पत्र आत्मसमर्पण',
          1,
        ),
        PairviAiValue(
          'applicant_name',
          'राम प्रसाद',
          'आवेदक का नाम: राम प्रसाद',
          1,
        ),
      ], []);
      Navigator.of(tester.element(find.byType(PairviAiScreen))).pop(
        PairviAiScreenResult(
          const PairviAiPlan(PairviAiAction.caseDraft, cases: [source]),
          selection: const PairviAiSelection(
            source,
            source,
            cloud: true,
            sourceLabels: {1: 'चुना पत्र • मूल पृष्ठ 21'},
          ),
        ),
      );
      final confirm = find.byKey(const ValueKey('pairvi-ai-form-confirm'));
      await tester.pump();
      for (var count = 0; count < 30 && confirm.evaluate().isEmpty; count++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(confirm, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(confirm);
      await _waitForReview(tester);
      expect(find.text('स्रोत: चुना पत्र • मूल पृष्ठ 21'), findsOneWidget);
      await tester.tap(find.text('रद्द'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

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
        DakFormScreen(learningStore: TestDakLearningStore(), 
          record: const DakRecord(
            receivedDate: '2026-12-12',
            category: DakCategory.surrenderApplication,
          ),
          onDataChanged: () {},
        ),
      );
      // The compact form now places the court first and the person fields
      // together. Follow visual order in the lazy ListView.
      for (final key in [
        'court_name',
        'crime_no',
        'sections',
        'applicant_name',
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
          home: DakFormScreen(learningStore: TestDakLearningStore(), 
            record: const DakRecord(
              receivedDate: '2026-12-12',
              category: DakCategory.surrenderApplication,
              dueDate: '2027-02-01',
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
        'प्रार्थना पत्र आत्मसमर्पण\nआवेदक का नाम: राम प्रसाद\nतारीख पेशी: 15/02/2027\nन्यायालय का नाम: CJM-18',
      );
      await tester.tap(find.text('जानकारी पढ़ें'));
      await _waitForReview(tester);
      expect(find.text('पहचानी जानकारी जाँचें'), findsOneWidget);
      final nameCheckbox = find.widgetWithText(
        CheckboxListTile,
        'आवेदक का नाम: राम प्रसाद',
      );
      final dateCheckbox = find.widgetWithText(
        CheckboxListTile,
        'तारीख पेशी / अग्रिम तिथि: 2027-02-15',
      );
      expect(tester.widget<CheckboxListTile>(dateCheckbox).value, isFalse);
      expect(find.textContaining('पहले: 2027-02-01'), findsOneWidget);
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

  testWidgets(
    'existing offline OCR uses Other for unknown text and still requires manual save',
    (tester) async {
      for (final hasFields in [false, true]) {
        DakRecord? saved;
        await _openForm(
          tester,
          DakFormScreen(learningStore: TestDakLearningStore(), 
            record: const DakRecord(
              id: 9,
              receivedDate: '2026-12-12',
              category: DakCategory.surrenderApplication,
            ),
            persistence: _persistence((record) async {
              saved = record;
              return 9;
            }),
            onDataChanged: () {},
          ),
          (_) {},
        );
        final paste = find.byKey(const ValueKey('dak-paste-text'));
        await _reveal(tester, paste);
        await tester.tap(paste);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          hasFields
              ? 'अपरिचित पत्र\nन्यायालय: CJM-18\nतारीख पेशी: 17/12/2026'
              : 'अस्पष्ट हस्तलेख',
        );
        await tester.tap(find.text('जानकारी पढ़ें'));
        await _waitForReview(tester);
        expect(find.text('डाक की श्रेणी चुनें'), findsNothing);
        expect(find.text('श्रेणी: अन्य डाक'), findsOneWidget);
        expect(saved, isNull);
        await tester.tap(find.text('फॉर्म में भरें'));
        await tester.pumpAndSettle();
        expect(saved, isNull);
        final save = find.byKey(const ValueKey('dak-save'));
        await _reveal(tester, save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(saved!.category, DakCategory.other);
        expect(
          saved!.fields,
          hasFields
              ? {'court_name': 'CJM-18', 'next_date': '2026-12-17'}
              : isEmpty,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
}
