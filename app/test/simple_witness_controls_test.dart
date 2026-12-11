import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/person_details.dart';
import 'package:court_pairvi_register/models/witness_event.dart';
import 'package:court_pairvi_register/screens/case_detail_screen.dart';
import 'package:court_pairvi_register/screens/witness_history_screen.dart';
import 'package:court_pairvi_register/ui/app_actions.dart';
import 'package:court_pairvi_register/utils/constants.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _witness = WitnessItem(
  id: 7,
  caseId: 1,
  name: 'नमूना साक्षी',
  role: 'PW-2',
  phone: '9000000000',
  details: PersonDetails(
    relationship: 'पिता',
    relativeName: 'काल्पनिक अभिभावक',
    residence: 'ग्राम उदाहरण, वार्ड नंबर एक',
    policeStation: 'नमूना थाना',
    district: 'नमूना जनपद',
  ),
);

Future<void> _show(
  WidgetTester tester,
  Widget child, {
  bool narrow = false,
}) async {
  await tester.binding.setSurfaceSize(
    narrow ? const Size(360, 800) : const Size(800, 1200),
  );
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(narrow ? 1.8 : 1)),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('four groups retain all seven direct event entry kinds', (
    tester,
  ) async {
    final opened = <String>[];
    await _show(
      tester,
      WitnessHistoryActions(events: const [], enabled: true, onAdd: opened.add),
    );
    for (final label in ['उपस्थिति', 'गवाही', 'समन', 'साक्षी विवरण']) {
      expect(find.text(label), findsOneWidget);
    }
    await _tap(tester, 'witness.attendance');
    expect(opened, ['attendance']);

    await _tap(tester, 'witness.testimony');
    expect(opened, [
      'attendance',
    ], reason: 'Opening a group must not create an examination');
    for (final kind in ['chief', 'cross', 'reexam']) {
      await _tap(tester, 'witness.event.$kind');
    }
    await _tap(tester, 'witness.summons');
    await _tap(tester, 'witness.edit');
    expect(opened, ['attendance', 'chief', 'cross', 'reexam', 'summons']);
    await _tap(tester, 'witness.event.disposition');
    await _tap(tester, 'witness.event.category');
    expect(opened.toSet(), WitnessEvent.options.keys.toSet());
    expect(opened.length, 7);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only groups allow viewing but disable every entry action', (
    tester,
  ) async {
    final opened = <String>[];
    await _show(
      tester,
      WitnessHistoryActions(
        events: const [],
        enabled: false,
        onAdd: opened.add,
      ),
    );
    await _tap(tester, 'witness.testimony');
    await _tap(tester, 'witness.edit');
    for (final id in [
      'witness.attendance',
      'witness.summons',
      'witness.event.chief',
      'witness.event.cross',
      'witness.event.reexam',
      'witness.event.disposition',
      'witness.event.category',
    ]) {
      expect(
        tester.widget<OutlinedButton>(find.byKey(ValueKey(id))).onPressed,
        isNull,
      );
    }
    expect(opened, isEmpty);
  });

  testWidgets(
    'examination choices start blank and retain mutually exclusive states',
    (tester) async {
      String? value;
      await _show(
        tester,
        StatefulBuilder(
          builder: (context, update) => WitnessEventStatusChoices(
            kind: 'chief',
            choices: WitnessEvent.options['chief']!,
            value: value,
            onChanged: (next) => update(() => value = next),
          ),
        ),
        narrow: true,
      );
      for (final status in WitnessEvent.options['chief']!) {
        final choice = tester.widget<Semantics>(
          find.byKey(ValueKey('witness.event.status.chief.option.$status')),
        );
        expect(choice.properties.checked, isFalse);
        expect(choice.properties.inMutuallyExclusiveGroup, isTrue);
      }
      await _tap(tester, 'witness.event.status.chief.option.partial');
      expect(value, 'partial');
      await _tap(tester, 'witness.event.status.chief.option.complete');
      expect(value, 'complete');
      expect(
        tester
            .widget<Semantics>(
              find.byKey(
                const ValueKey('witness.event.status.chief.option.partial'),
              ),
            )
            .properties
            .checked,
        isFalse,
      );
      expect(
        tester
            .widget<Semantics>(
              find.byKey(
                const ValueKey('witness.event.status.chief.option.complete'),
              ),
            )
            .properties
            .checked,
        isTrue,
      );
      expect(find.text('लागू नहीं'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'identity stays complete and partial evidence cannot imply all testimony complete',
    (tester) async {
      const events = [
        WitnessEvent(
          kind: 'chief',
          status: 'complete',
          date: '2026-12-11',
          hearingId: 11,
        ),
        WitnessEvent(
          kind: 'attendance',
          status: 'present',
          date: '2026-12-11',
          hearingId: 11,
        ),
        WitnessEvent(
          kind: 'attendance',
          status: 'absent',
          date: '2026-12-11',
          hearingId: 11,
          reason: 'पहले विवरण में सुधार',
        ),
      ];
      await _show(
        tester,
        const WitnessIdentityCard(witness: _witness, events: events),
        narrow: true,
      );
      final identity = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .data!;
      expect(identity, contains('नमूना साक्षी पिता काल्पनिक अभिभावक'));
      expect(identity, contains('ग्राम उदाहरण, वार्ड नंबर एक'));
      expect(identity, contains('थाना नमूना थाना जनपद नमूना जनपद'));
      expect(find.textContaining('समग्र स्थिति: अज्ञात'), findsOneWidget);
      expect(
        find.textContaining('उपस्थित 0 सुनवाई · अनुपस्थित 1 सुनवाई'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('history uses the actual linked hearing and document labels', (
    tester,
  ) async {
    const event = WitnessEvent(
      kind: 'summons',
      status: 'returned',
      date: '2026-12-11',
      documentId: 9,
      reason: 'काल्पनिक वापसी का कारण',
    );
    const unlinkedHearing = HearingHistoryItem(
      caseId: 1,
      hearingDate: '2026-12-11',
      stage: 'साक्ष्य',
      orderNote: 'यह विवरण असंबंधित है',
      nextDate: '2026-12-18',
    );
    const document = AttachmentItem(
      id: 9,
      caseId: 1,
      fileName: 'नमूना समन.pdf',
      filePath: '/synthetic/sample.pdf',
      fileType: 'pdf',
    );
    await _show(
      tester,
      const WitnessHistoryEntryCard(
        event: event,
        hearings: [unlinkedHearing],
        attachments: [document],
      ),
      narrow: true,
    );
    expect(find.text('समन · वापस'), findsOneWidget);
    expect(find.text('दस्तावेज़: नमूना समन.pdf'), findsOneWidget);
    expect(find.textContaining('यह विवरण असंबंधित है'), findsNothing);
    expect(tester.takeException(), isNull);

    await _show(
      tester,
      const WitnessHistoryEntryCard(
        event: WitnessEvent(
          kind: 'cross',
          status: 'partial',
          date: '2026-12-11',
          hearingId: 5,
        ),
        hearings: [
          HearingHistoryItem(
            id: 5,
            caseId: 1,
            hearingDate: '2026-12-11',
            stage: 'साक्ष्य',
            orderNote: 'जिरह का कुछ भाग हुआ',
            nextDate: '2026-12-18',
          ),
        ],
        attachments: [],
      ),
    );
    expect(find.text('संबंधित सुनवाई: 11-12-2026 · साक्ष्य'), findsOneWidget);
    expect(find.text('कार्यवाही: जिरह का कुछ भाग हुआ'), findsOneWidget);
  });

  testWidgets(
    'legacy summary selection returns only after explicit Save; Cancel discards',
    (tester) async {
      String? saved;
      var closed = false;
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  saved = await showDialog<String>(
                    context: context,
                    builder: (_) => const WitnessSummaryStatusDialog(
                      witness: _witness,
                      readOnly: false,
                    ),
                  );
                  closed = true;
                },
                child: const Text('Open summary'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open summary'));
      await tester.pumpAndSettle();
      expect(
        find.text(AppActionRegistry.label('witness.summary')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('witness.summary.save')),
            )
            .onPressed,
        isNull,
      );
      for (final status in AppConstants.summonStatuses) {
        expect(
          find.byKey(ValueKey('witness.summary.status.option.$status')),
          findsOneWidget,
        );
      }
      await _tap(tester, 'witness.summary.status.option.समन जारी');
      expect(closed, isFalse);
      expect(saved, isNull);
      await tester.tap(find.text('रद्द करें'));
      await tester.pumpAndSettle();
      expect(saved, isNull);

      closed = false;
      await tester.tap(find.text('Open summary'));
      await tester.pumpAndSettle();
      await _tap(tester, 'witness.summary.status.option.समन जारी');
      expect(closed, isFalse);
      await _tap(tester, 'witness.summary.save');
      expect(saved, 'समन जारी');
      expect(closed, isTrue);
      expect(_witness.summonStatus, 'लंबित');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy summary cannot be changed for read-only or archived witness',
    (tester) async {
      await _show(
        tester,
        const WitnessSummaryStatusDialog(witness: _witness, readOnly: true),
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('witness.summary.save')),
            )
            .onPressed,
        isNull,
      );
      for (final status in AppConstants.summonStatuses) {
        expect(
          tester
              .widget<Semantics>(
                find.byKey(ValueKey('witness.summary.status.option.$status')),
              )
              .properties
              .enabled,
          isFalse,
        );
      }
    },
  );
}
