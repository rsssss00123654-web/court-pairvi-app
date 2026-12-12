import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/models/gd_report.dart';
import 'package:court_pairvi_register/screens/gd_editor_screen.dart';
import 'package:court_pairvi_register/screens/gd_screen.dart';
import 'package:court_pairvi_register/screens/gd_source_picker.dart';
import 'package:court_pairvi_register/screens/gd_ui.dart';
import 'package:court_pairvi_register/utils/gd_text_builder.dart';

const _date = '2026-12-12';
const _stamp = '2026-12-12T06:00:00.000Z';
const _firstText = '  पहली सूचना।\nनाम और पूरा पता यथावत।  ';
const _secondText = 'दूसरी सूचना, मूल विराम चिह्न सहित।';

DakRecord _dak(int id, String information, {String updatedAt = _stamp}) =>
    DakRecord(
      id: id,
      serialNumber: 'DAK/2026/${id.toString().padLeft(6, '0')}',
      receivedDate: _date,
      informationText: information,
      updatedAt: updatedAt,
    );

GdReportItem _item(int id, String information) => GdReportItem.fromDak(
  _dak(id, information),
  informationText: information,
  position: id - 1,
);

GdReport _draft({int? id, List<GdReportItem>? items, String? body}) {
  final sources = items ?? [_item(1, _firstText), _item(2, _secondText)];
  return GdReport(
    id: id,
    reportDate: _date,
    rangeFrom: _date,
    rangeTo: _date,
    bodyText:
        body ??
        GdTextBuilder.combine(sources.map((item) => item.informationText)),
    items: sources,
    updatedAt: id == null ? '' : _stamp,
    createdAt: id == null ? '' : _stamp,
    revision: id == null ? 0 : 1,
  );
}

class _MemoryGd {
  final reports = <int, GdReport>{};
  List<GdSourceCandidate> candidates = [];
  final sourceFilters = <GdSourceFilter>[];
  List<int> conflicts = [];
  List<String> changed = [];
  List<int>? racedConflicts;
  final acknowledgements = <List<int>>[];
  final copied = <String>[], shared = <String>[], printed = <String>[];
  int saves = 0, entries = 0, voids = 0;
  Completer<void>? saveGate;
  bool failRead = false;
  String? markedNumber;
  DateTime? markedTime;

  late final actions = GdUiActions(
    list:
        ({
          status,
          reportFrom,
          reportTo,
          required query,
          required limit,
          required offset,
        }) async => reports.values
            .where((report) => status == null || report.status == status)
            .skip(offset)
            .take(limit)
            .toList(),
    get: (id) async {
      if (failRead) throw StateError('Read unavailable');
      return reports[id];
    },
    sources:
        ({
          required receivedFrom,
          required receivedTo,
          required filter,
          required query,
          caseId,
          required limit,
          required offset,
        }) async {
          sourceFilters.add(filter);
          return candidates
              .where(
                (row) =>
                    filter == GdSourceFilter.all ||
                    (filter == GdSourceFilter.entered
                        ? row.isEntered
                        : !row.isEntered),
              )
              .skip(offset)
              .take(limit)
              .toList();
        },
    saveDraft: (report) async {
      saves++;
      await saveGate?.future;
      final id = report.id ?? (reports.length + 10);
      reports[id] = report.copyWith(
        id: id,
        createdAt: _stamp,
        updatedAt: DateTime.utc(2026, 12, 12, 6, saves).toIso8601String(),
        revision: report.revision + 1,
        items: [
          for (var i = 0; i < report.items.length; i++)
            report.items[i].copyWith(id: i + 1, reportId: id),
        ],
      );
      return id;
    },
    deleteDraft: (id, {required expectedUpdatedAt}) async {
      reports.remove(id);
    },
    conflictsForReport: (_) async => conflicts,
    changedSourceSerials: (_) async => changed,
    markEntered:
        (
          id, {
          required expectedUpdatedAt,
          required gdNumber,
          enteredAtUtc,
          required acknowledgedConflictingReportIds,
        }) async {
          acknowledgements.add(List.of(acknowledgedConflictingReportIds));
          if (racedConflicts != null) {
            final ids = racedConflicts!;
            racedConflicts = null;
            throw GdReportException(
              'duplicate_sources',
              'दोहराव बदल गया।',
              conflictingReportIds: ids,
            );
          }
          entries++;
          markedNumber = gdNumber;
          markedTime = enteredAtUtc;
          reports[id] = reports[id]!.copyWith(
            status: GdReportStatus.entered,
            gdNumber: gdNumber,
            enteredAtUtc: enteredAtUtc,
            markedAtUtc: _stamp,
            acknowledgedConflictingReportIds: acknowledgedConflictingReportIds,
          );
        },
    voidEntered: (id, {required expectedUpdatedAt, required reason}) async {
      voids++;
      reports[id] = reports[id]!.copyWith(
        status: GdReportStatus.voided,
        voidReason: reason,
        voidedAtUtc: _stamp,
      );
    },
    copyText: (text) async {
      copied.add(text);
    },
    pdf: (_) async => Uint8List(0),
    sharePdf: (text) async {
      shared.add(text);
    },
    printPdf: (text) async {
      printed.add(text);
    },
  );
}

Future<void> _reveal(
  WidgetTester tester,
  Finder target, {
  String list = 'gd-editor',
}) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(ValueKey(list)),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 80,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _dialog(WidgetTester tester, String title) async {
  await tester.pump();
  for (
    var attempt = 0;
    attempt < 30 && find.text(title).hitTestable().evaluate().isEmpty;
    attempt++
  ) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.text(title).hitTestable(), findsOneWidget);
  // The receiving editor deliberately stays busy while confirmation is open.
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _tapDialog(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _openEditor(WidgetTester tester, GdEditorScreen editor) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () =>
                Navigator.of(context)
                    .push<bool>(MaterialPageRoute(builder: (_) => editor)),
            child: const Text('Open report'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open report'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'GD history source filters and entry review fit a narrow phone with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final memory = _MemoryGd()..reports[9] = _draft(id: 9);
      Widget shell(Widget child) => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.6)),
          child: child!,
        ),
        home: child,
      );
      await tester.pumpWidget(
        shell(GdScreen(actions: memory.actions, onDataChanged: () {})),
      );
      await tester.pumpAndSettle();
      final history = find.byKey(const ValueKey('gd-history-status'));
      await _reveal(tester, history, list: 'screen-gd');
      await tester.tap(history);
      await tester.pumpAndSettle();
      await tester.tap(find.text(GdReportStatus.entered.label).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        shell(
          GdSourcePicker(
            actions: memory.actions,
            initialItems: const [],
            from: _date,
            to: _date,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sources = find.byKey(const ValueKey('gd-source-filter'));
      await _reveal(tester, sources, list: 'gd-source-list');
      await tester.tap(sources);
      await tester.pumpAndSettle();
      await tester.tap(find.text('GD में पहले दर्ज').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        shell(
          GdEditorScreen(
            reportId: 9,
            actions: memory.actions,
            onDataChanged: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mark = find.byKey(const ValueKey('gd-mark-entered'));
      await _reveal(tester, mark);
      await tester.tap(mark);
      await _dialog(tester, 'वास्तविक GD में दर्ज होने की पुष्टि');
      await tester.ensureVisible(
        find.byKey(const ValueKey('gd-entry-confirm-check')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('रद्द'));
      await tester.pumpAndSettle();
      expect(memory.entries, 0);
    },
  );

  testWidgets(
    'copy share and print preserve exact paragraphs without saving or marking GD',
    (tester) async {
      final memory = _MemoryGd();
      final draft = _draft();
      await tester.pumpWidget(
        MaterialApp(
          home: GdEditorScreen(
            initialDraft: draft,
            actions: memory.actions,
            onDataChanged: () {},
          ),
        ),
      );
      final preview = find.byKey(const ValueKey('gd-plain-preview'));
      await _reveal(tester, preview);
      expect(
        tester
            .widget<SelectableText>(
              find.descendant(
                of: preview,
                matching: find.byType(SelectableText),
              ),
            )
            .data,
        '$_firstText\n\n$_secondText',
      );
      for (final key in ['gd-copy', 'gd-share', 'gd-print']) {
        final button = find.byKey(ValueKey(key));
        await _reveal(tester, button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      expect(memory.copied, [draft.bodyText]);
      expect(memory.shared, [draft.bodyText]);
      expect(memory.printed, [draft.bodyText]);
      expect(memory.saves, 0);
      expect(memory.entries, 0);
      expect(memory.reports, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'same-frame save commits once and failed post-commit read locks writes until reload',
    (tester) async {
      final memory = _MemoryGd()
        ..saveGate = Completer<void>()
        ..failRead = true;
      await tester.pumpWidget(
        MaterialApp(
          home: GdEditorScreen(
            initialDraft: _draft(),
            actions: memory.actions,
            onDataChanged: () => throw StateError('Host route closed'),
          ),
        ),
      );
      final save = find.byKey(const ValueKey('gd-save'));
      await _reveal(tester, save);
      final action = tester.widget<FilledButton>(save).onPressed!;
      action();
      action();
      await tester.pump();
      expect(memory.saves, 1);
      memory.saveGate!.complete();
      await tester.pumpAndSettle();
      expect(memory.reports.length, 1);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(memory.entries, 0);
      memory.failRead = false;
      final reload = find.text('दोबारा खोलें');
      // The failure message is above the editor, so return toward the top.
      await tester.drag(
        find.byKey(const ValueKey('gd-editor')),
        const Offset(0, 2500),
      );
      await tester.pumpAndSettle();
      await _reveal(tester, reload);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await _reveal(tester, save);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(memory.saves, 1);
      expect(memory.reports.values.single.bodyText, _draft().bodyText);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'entered marking requires actual-GD confirmation and reconfirms racing duplicate sources',
    (tester) async {
      final report = _draft(id: 9);
      final memory = _MemoryGd()
        ..reports[9] = report
        ..conflicts = [7]
        ..changed = ['DAK/2026/000001']
        ..racedConflicts = [7, 8];
      await tester.pumpWidget(
        MaterialApp(
          home: GdEditorScreen(
            reportId: 9,
            actions: memory.actions,
            onDataChanged: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mark = find.byKey(const ValueKey('gd-mark-entered'));
      await _reveal(tester, mark);
      await tester.tap(mark);
      await _dialog(tester, 'वास्तविक GD में दर्ज होने की पुष्टि');
      expect(memory.entries, 0);
      expect(memory.saves, 0);
      expect(
        find.textContaining('चयन के बाद बदली या हटाई गई डाक:'),
        findsOneWidget,
      );
      final confirm = find.byKey(const ValueKey('gd-entry-confirm'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      final number = find.byKey(const ValueKey('gd-entry-number'));
      await tester.ensureVisible(number);
      await tester.enterText(number, 'GD-123');
      await _tapDialog(
        tester,
        find.byKey(const ValueKey('gd-entry-confirm-check')),
      );
      await _tapDialog(tester, confirm);
      await _dialog(tester, 'इसी डाक की दूसरी रिपोर्ट दर्ज है');
      expect(memory.entries, 0);
      expect(memory.acknowledgements, [
        [7],
      ]);
      await _tapDialog(tester, find.text('दोहराव जाँच लिया, आगे बढ़ें'));
      await tester.pumpAndSettle();
      expect(memory.acknowledgements, [
        [7],
        [7, 8],
      ]);
      expect(memory.entries, 1);
      expect(memory.markedNumber, 'GD-123');
      expect(
        memory.markedTime,
        isNull,
        reason: 'App marking must not invent an actual GD entry time',
      );
      expect(memory.reports[9]!.status, GdReportStatus.entered);
      expect(memory.reports[9]!.bodyText, report.bodyText);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dirty report back navigation keeps text on cancel and discards only explicitly',
    (tester) async {
      final memory = _MemoryGd();
      await _openEditor(
        tester,
        GdEditorScreen(actions: memory.actions, onDataChanged: () {}),
      );
      final body = find.byKey(const ValueKey('gd-body'));
      await _reveal(tester, body);
      await tester.enterText(body, '  संपादित सूचना\nदूसरी पंक्ति  ');
      await tester.pageBack();
      await _dialog(tester, 'बिना ड्राफ्ट सुरक्षित किए लौटें?');
      await tester.tap(find.text('रद्द'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(body).controller!.text,
        '  संपादित सूचना\nदूसरी पंक्ति  ',
      );
      await tester.pageBack();
      await _dialog(tester, 'बिना ड्राफ्ट सुरक्षित किए लौटें?');
      await tester.tap(find.text('बदलाव छोड़ें'));
      await tester.pumpAndSettle();
      expect(find.byType(GdEditorScreen), findsNothing);
      expect(memory.saves, 0);
      expect(memory.entries, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'source filters keep existing frozen information while newly selected rows copy exact text',
    (tester) async {
      final memory = _MemoryGd()
        ..candidates = [
          GdSourceCandidate(
            record: _dak(
              1,
              'मूल डाक का नया पाठ',
              updatedAt: '2026-12-12T07:00:00.000Z',
            ),
          ),
          GdSourceCandidate(
            record: _dak(2, _secondText),
            enteredReportIds: [7],
          ),
        ];
      GdSourceChoice? choice;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  choice = await Navigator.of(context).push<GdSourceChoice>(
                    MaterialPageRoute(
                      builder: (_) => GdSourcePicker(
                        actions: memory.actions,
                        initialItems: [_item(1, _firstText)],
                        from: _date,
                        to: _date,
                      ),
                    ),
                  );
                },
                child: const Text('Choose sources'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Choose sources'));
      await tester.pumpAndSettle();
      expect(memory.sourceFilters, [GdSourceFilter.pending]);
      expect(find.byKey(const ValueKey('gd-source-2')), findsNothing);
      final filter = tester.widget<DropdownButtonFormField<GdSourceFilter>>(
        find.byKey(const ValueKey('gd-source-filter')),
      );
      filter.onChanged!(GdSourceFilter.all);
      await tester.pumpAndSettle();
      final second = find.byKey(const ValueKey('gd-source-2'));
      await _reveal(tester, second, list: 'gd-source-list');
      await tester.tap(second);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('gd-sources-confirm')));
      await tester.pumpAndSettle();
      expect(choice!.items.map((item) => item.informationText), [
        _firstText,
        _secondText,
      ]);
      expect(choice!.items.map((item) => item.position), [0, 1]);
      expect(choice!.from, _date);
      expect(choice!.to, _date);
      expect(memory.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'entered correction creates a separate draft and void requires a reason while retaining history',
    (tester) async {
      final original = _draft(id: 9).copyWith(
        status: GdReportStatus.entered,
        gdNumber: 'GD-9',
        markedAtUtc: _stamp,
      );
      final memory = _MemoryGd()..reports[9] = original;
      await _openEditor(
        tester,
        GdEditorScreen(
          reportId: 9,
          actions: memory.actions,
          onDataChanged: () {},
        ),
      );
      final correction = find.byKey(const ValueKey('gd-correction'));
      await _reveal(tester, correction);
      await tester.tap(correction);
      await tester.pumpAndSettle();
      final active = tester.widget<GdEditorScreen>(find.byType(GdEditorScreen));
      expect(active.initialDraft!.id, isNull);
      expect(active.initialDraft!.bodyText, original.bodyText);
      expect(active.initialDraft!.status, GdReportStatus.draft);
      expect(memory.reports[9]!.status, GdReportStatus.entered);
      await tester.pageBack();
      await _dialog(tester, 'बिना ड्राफ्ट सुरक्षित किए लौटें?');
      await tester.tap(find.text('बदलाव छोड़ें'));
      await tester.pumpAndSettle();
      final voidButton = find.byKey(const ValueKey('gd-void'));
      await _reveal(tester, voidButton);
      await tester.tap(voidButton);
      await _dialog(tester, 'ऐप में दर्ज चिह्न निरस्त करें?');
      await _tapDialog(tester, find.byKey(const ValueKey('gd-void-confirm')));
      expect(memory.voids, 0);
      expect(find.text('कारण लिखना आवश्यक है।'), findsOneWidget);
      final reason = find.byKey(const ValueKey('gd-void-reason'));
      await tester.ensureVisible(reason);
      await tester.enterText(reason, 'गलत रिपोर्ट चुनी गई थी।');
      await _tapDialog(tester, find.byKey(const ValueKey('gd-void-confirm')));
      await tester.pumpAndSettle();
      expect(memory.voids, 1);
      expect(memory.reports[9]!.status, GdReportStatus.voided);
      expect(memory.reports[9]!.bodyText, original.bodyText);
      expect(
        memory.reports[9]!.items.map((item) => item.informationText),
        original.items.map((item) => item.informationText),
      );
      expect(memory.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'history status filter distinguishes drafts from entered reports',
    (tester) async {
      final memory = _MemoryGd()
        ..reports[1] = _draft(id: 1)
        ..reports[2] = _draft(id: 2)
            .copyWith(status: GdReportStatus.entered, markedAtUtc: _stamp);
      await tester.pumpWidget(
        MaterialApp(
          home: GdScreen(actions: memory.actions, onDataChanged: () {}),
        ),
      );
      await tester.pumpAndSettle();
      final status = tester.widget<DropdownButtonFormField<GdReportStatus?>>(
        find.byKey(const ValueKey('gd-history-status')),
      );
      status.onChanged!(GdReportStatus.entered);
      await tester.pumpAndSettle();
      final entered = find.byKey(const ValueKey('gd-report-2'));
      await _reveal(tester, entered, list: 'screen-gd');
      expect(entered, findsOneWidget);
      expect(find.byKey(const ValueKey('gd-report-1')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
