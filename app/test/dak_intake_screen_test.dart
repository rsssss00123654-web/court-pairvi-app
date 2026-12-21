import 'dart:async';
import 'dart:typed_data';
import 'support/dak_learning_store.dart';

import 'package:court_pairvi_register/database/dak_intake_repository.dart';
import 'package:court_pairvi_register/models/dak_intake.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/screens/dak_intake_screen.dart';
import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// This fake models a durable store across route lifetimes. SQL migrations,
// attachment ownership and the atomic commit marker have separate DB tests.
void main() {
  Future<void> open(WidgetTester tester, _MemoryIntakeStore store) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => DakIntakeScreen(
                    store: store,
                    learningStore: TestDakLearningStore(),
                    onDataChanged: () {},
                    findDuplicates: (_) async => [],
                    reconcileReminders: () async {},
                  ),
                ),
              ),
              child: const Text('ड्राफ्ट खोलें'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ड्राफ्ट खोलें'));
    await tester.pumpAndSettle();
  }

  Future<void> reveal(
    WidgetTester tester,
    Finder target, {
    String listKey = 'dak-intake',
  }) async {
    final scrollable = find
        .descendant(
          of: find.byKey(ValueKey(listKey)),
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(
      target,
      300,
      scrollable: scrollable,
      maxScrolls: 80,
    );
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await reveal(tester, target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'typed multi-letter intake creates separate unreviewed drafts without saving records',
    (tester) async {
      final store = _MemoryIntakeStore([]);
      await open(tester, store);
      await tester.enterText(
        find.byKey(const ValueKey('dak-intake-text')),
        'प्रार्थना पत्र आत्मसमर्पण, न्यायालय सीजेएम 18, अपराध संख्या 25/2025, धारा 323,504 ipc, आवेदक रामू, तारीख पेशी 17-12-2026।\n\n'
        'साक्षी सम्मन, न्यायालय सीजेएम 18, मुकदमा संख्या 12/2024, अपराध संख्या 11/2024, धारा 506 ipc, पक्षकार राम सिंह, साक्षी हरिशंकर शर्मा, पिता: रामलाल, पता निवासी शाहपुर थाना जैदपुर बाराबंकी, तारीख पेशी 25-12-2026।',
      );
      await tap(tester, find.byKey(const ValueKey('dak-intake-read')));
      final batch = await store.get(1);
      expect(batch.drafts.length, 2);
      expect(batch.drafts.map((draft) => draft.record.category), [
        DakCategory.surrenderApplication,
        DakCategory.witnessSummons,
      ]);
      expect(batch.drafts.first.record.value('applicant_name'), 'रामू');
      expect(
        batch.drafts.last.record.value('recipient_name'),
        'हरिशंकर शर्मा पिता रामलाल निवासी शाहपुर थाना जैदपुर बाराबंकी',
      );
      expect(batch.drafts.first.record.value('recipient_name'), isEmpty);
      expect(batch.drafts.last.record.value('applicant_name'), isEmpty);
      expect(
        batch.drafts.every((draft) => !draft.saved && !draft.reviewed),
        isTrue,
      );
      expect(store.commitAttempts, isEmpty);
    },
  );

  testWidgets(
    'saving one letter and leaving preserves every other draft on reopening',
    (tester) async {
      final store = _MemoryIntakeStore([
        _draft(1, reviewed: true),
        _draft(2),
        _draft(3),
      ]);
      await open(tester, store);
      await tap(tester, find.byKey(const ValueKey('dak-intake-save-1')));
      expect((await store.get(1)).drafts.map((draft) => draft.saved), [
        true,
        false,
        false,
      ]);
      await reveal(tester, find.byKey(const ValueKey('dak-intake-text')));
      await tester.enterText(
        find.byKey(const ValueKey('dak-intake-text')),
        'बचा हुआ मूल पाठ',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('ड्राफ्ट खोलें'), findsOneWidget);
      expect((await store.get(1)).text, 'बचा हुआ मूल पाठ');
      await tester.tap(find.text('ड्राफ्ट खोलें'));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const ValueKey('dak-intake-draft-2')));
      expect(find.byKey(const ValueKey('dak-intake-draft-2')), findsOneWidget);
      await reveal(tester, find.byKey(const ValueKey('dak-intake-draft-3')));
      expect(find.byKey(const ValueKey('dak-intake-draft-3')), findsOneWidget);
      expect((await store.get(1)).drafts.length, 3);
      expect(store.commitAttempts, {1: 1});
    },
  );

  testWidgets(
    'partial batch failure retains the failed letter and retry skips successful saves',
    (tester) async {
      final store = _MemoryIntakeStore([
        _draft(1, reviewed: true),
        _draft(2, reviewed: true),
        _draft(3, reviewed: true),
      ])..failOnce.add(2);
      await open(tester, store);
      await tap(tester, find.text('सभी बाकी डाक चुनें'));
      await tap(tester, find.byKey(const ValueKey('dak-intake-save-selected')));
      expect((await store.get(1)).drafts.map((draft) => draft.saved), [
        true,
        false,
        true,
      ]);
      expect((await store.get(1)).drafts[1].error, isNotEmpty);
      expect(store.commitAttempts, {1: 1, 2: 1, 3: 1});
      await tap(tester, find.byKey(const ValueKey('dak-intake-save-selected')));
      expect((await store.get(1)).drafts.every((draft) => draft.saved), isTrue);
      expect(store.commitAttempts, {1: 1, 2: 2, 3: 1});
      expect(store.savedIds.length, 3);
    },
  );

  testWidgets('manual review gates both individual and batch saving', (
    tester,
  ) async {
    final store = _MemoryIntakeStore([_draft(1)]);
    await open(tester, store);
    await reveal(tester, find.byKey(const ValueKey('dak-intake-save-1')));
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('dak-intake-save-1')))
          .onPressed,
      isNull,
    );
    await tap(tester, find.text('सभी बाकी डाक चुनें'));
    await tap(tester, find.byKey(const ValueKey('dak-intake-save-selected')));
    expect(store.commitAttempts, isEmpty);
    expect((await store.get(1)).drafts.single.reviewed, isFalse);
    await tap(tester, find.byKey(const ValueKey('dak-intake-reviewed-1')));
    await tap(tester, find.byKey(const ValueKey('dak-intake-save-1')));
    expect((await store.get(1)).drafts.single.saved, isTrue);
    expect(store.commitAttempts, {1: 1});
  });

  testWidgets(
    'draft editor waits for autosave before completing review and keeps back edits',
    (tester) async {
      final pending = Completer<void>();
      final store = _MemoryIntakeStore([_draft(1), _draft(2)])
        ..pauseNextDraftWrite = pending;
      await open(tester, store);
      await tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('dak-intake-draft-1')),
          matching: find.text('कॉलम / श्रेणी सुधारें'),
        ),
      );
      await reveal(
        tester,
        find.byKey(const ValueKey('dak-field-subject')),
        listKey: 'dak-form',
      );
      await tester.enterText(
        find.byKey(const ValueKey('dak-field-subject')),
        'सुधारा हुआ विषय',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await reveal(
        tester,
        find.byKey(const ValueKey('dak-save')),
        listKey: 'dak-form',
      );
      await tester.tap(find.byKey(const ValueKey('dak-save')));
      await tester.pump();
      expect((await store.get(1)).drafts.first.reviewed, isFalse);
      pending.complete();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final reviewed = (await store.get(1)).drafts.first;
      expect(reviewed.record.value('subject'), 'सुधारा हुआ विषय');
      expect(reviewed.reviewed, isTrue);
      expect(reviewed.saved, isFalse);
      expect(store.commitAttempts, isEmpty);

      await tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('dak-intake-draft-1')),
          matching: find.text('कॉलम / श्रेणी सुधारें'),
        ),
      );
      await reveal(
        tester,
        find.byKey(const ValueKey('dak-field-subject')),
        listKey: 'dak-form',
      );
      await tester.enterText(
        find.byKey(const ValueKey('dak-field-subject')),
        'वापसी पर भी सुरक्षित विषय',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final batch = await store.get(1);
      expect(
        batch.drafts.first.record.value('subject'),
        'वापसी पर भी सुरक्षित विषय',
      );
      expect(batch.drafts.first.reviewed, isFalse);
      expect(batch.drafts[1].record.value('subject'), 'डाक 2');
    },
  );

  testWidgets(
    'source choices use original available pages and changing them requires review again',
    (tester) async {
      final candidate = DakIntakeCandidate(
        category: DakCategory.other,
        fields: const {'subject': 'स्रोत वाली डाक'},
        originalText: 'मूल स्रोत',
        requiresSource: true,
        sourcePages: const [
          DakIntakeSourcePage(
            attachmentIndex: 0,
            documentName: 'scan.pdf',
            page: 2,
            uploadedPage: 1,
          ),
        ],
      );
      final store = _MemoryIntakeStore(
        [_draft(1, candidate: candidate)],
        sources: [_source],
      );
      await open(tester, store);
      await tap(tester, find.byKey(const ValueKey('dak-intake-reviewed-1')));
      expect((await store.get(1)).drafts.single.reviewed, isFalse);
      await tap(tester, find.text('स्रोत पृष्ठ चुनें'));
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(field, '3');
      await tester.tap(find.text('पृष्ठ रखें'));
      await tester.pumpAndSettle();
      expect(find.text('केवल उपलब्ध मूल पृष्ठ चुनें।'), findsOneWidget);
      expect((await store.get(1)).drafts.single.sourcePages, isEmpty);
      await tester.enterText(field, '2, 5');
      await tester.tap(find.text('पृष्ठ रखें'));
      await tester.pumpAndSettle();
      expect((await store.get(1)).drafts.single.sourcePages, {
        77: [2, 5],
      });
      await tap(tester, find.byKey(const ValueKey('dak-intake-reviewed-1')));
      expect((await store.get(1)).drafts.single.reviewed, isTrue);
      await tap(tester, find.text('स्रोत पृष्ठ चुनें'));
      await tester.enterText(field, '5');
      await tester.tap(find.text('पृष्ठ रखें'));
      await tester.pumpAndSettle();
      expect((await store.get(1)).drafts.single.sourcePages, {
        77: [5],
      });
      expect((await store.get(1)).drafts.single.reviewed, isFalse);
      await reveal(tester, find.byKey(const ValueKey('dak-intake-save-1')));
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('dak-intake-save-1')),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'a typed letter in a mixed group does not need an unrelated PDF page',
    (tester) async {
      final store = _MemoryIntakeStore([_draft(1)], sources: [_source]);
      await open(tester, store);
      await tap(tester, find.byKey(const ValueKey('dak-intake-reviewed-1')));
      expect((await store.get(1)).drafts.single.reviewed, isTrue);
      await tap(tester, find.byKey(const ValueKey('dak-intake-save-1')));
      expect((await store.get(1)).drafts.single.saved, isTrue);
      expect((await store.get(1)).drafts.single.sourcePages, isEmpty);
    },
  );

  testWidgets(
    'an accumulated seven-source group can reopen with six without deleting drafts or sending automatically',
    (tester) async {
      final sources = [
        for (var id = 1; id <= 7; id++) _retainedSource(id, [id]),
      ];
      final store = _MemoryIntakeStore([
        _draft(1, reviewed: true),
        _draft(2),
      ], sources: sources);
      await open(tester, store);
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      for (final source in sources) {
        final choice = find.byKey(ValueKey('dak-ai-source-${source.id}'));
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
      }
      final proceed = find.byKey(const ValueKey('dak-ai-use-sources'));
      expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('dak-ai-source-7')));
      await tester.pumpAndSettle();
      await tester.tap(proceed);
      await tester.pumpAndSettle();

      expect(store.loadedSourceIds, [
        [1, 2, 3, 4, 5, 6],
      ]);
      final screen = tester.widget<PairviAiScreen>(find.byType(PairviAiScreen));
      expect(screen.initialAttachments.length, 6);
      expect(screen.sendInitialInstruction, isFalse);
      expect(store.retainSourceCalls, 0);
      expect(
        (await store.get(1)).sources.map((source) => source.id),
        sources.map((source) => source.id),
      );
      expect((await store.get(1)).drafts.map((draft) => draft.reviewed), [
        true,
        false,
      ]);
      expect(store.commitAttempts, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('dak-ai-source-7')),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('dak-ai-cancel-sources')));
      await tester.pumpAndSettle();
      expect(store.loadedSourceIds.length, 1);
      expect((await store.get(1)).drafts.length, 2);
      expect((await store.get(1)).sources.length, 7);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a twenty-page original plus a retained retry subset can select only the subset',
    (tester) async {
      final store = _MemoryIntakeStore(
        [_draft(1)],
        sources: [
          _retainedSource(1, List.generate(20, (index) => index + 1)),
          _retainedSource(2, [9]),
        ],
      );
      await open(tester, store);
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      await tester.tap(find.byKey(const ValueKey('dak-ai-source-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-ai-source-2')));
      await tester.pumpAndSettle();
      final proceed = find.byKey(const ValueKey('dak-ai-use-sources'));
      expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('dak-ai-source-1')));
      await tester.pumpAndSettle();
      await tester.tap(proceed);
      await tester.pumpAndSettle();
      expect(store.loadedSourceIds, [
        [2],
      ]);
      final screen = tester.widget<PairviAiScreen>(find.byType(PairviAiScreen));
      expect(screen.initialAttachments.single.sourcePages, [9]);
      expect(screen.sendInitialInstruction, isFalse);
      expect((await store.get(1)).sources.length, 2);
      expect((await store.get(1)).drafts.single.saved, isFalse);
      expect(store.retainSourceCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancelling source choice retains work and an empty choice opens the text composer',
    (tester) async {
      final store = _MemoryIntakeStore([_draft(1)], sources: [_source]);
      final before = await store.get(1);
      await open(tester, store);
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      await tester.tap(find.byKey(const ValueKey('dak-ai-cancel-sources')));
      await tester.pumpAndSettle();
      expect(store.loadedSourceIds, isEmpty);
      expect((await store.get(1)).drafts, before.drafts);
      expect((await store.get(1)).sources, before.sources);
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      await tester.tap(find.byKey(const ValueKey('dak-ai-clear-sources')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-ai-use-sources')));
      await tester.pumpAndSettle();
      final screen = tester.widget<PairviAiScreen>(find.byType(PairviAiScreen));
      expect(screen.initialAttachments, isEmpty);
      expect(screen.initialInstruction, before.text);
      expect(screen.sendInitialInstruction, isFalse);
      expect(store.loadedSourceIds, [[]]);
      expect((await store.get(1)).sources, before.sources);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a source load or byte-limit failure keeps the confirmed choice available for retry',
    (tester) async {
      final store =
          _MemoryIntakeStore(
              [_draft(1)],
              sources: [
                _retainedSource(1, [1]),
                _retainedSource(2, [2]),
              ],
            )
            ..loadFailure = const PairviAiException(
              'परीक्षण: चुनी फ़ाइल का आकार अधिक है।',
            );
      await open(tester, store);
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      await tester.tap(find.byKey(const ValueKey('dak-ai-source-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-ai-use-sources')));
      await tester.pumpAndSettle();
      expect(store.loadedSourceIds, [
        [2],
      ]);
      expect(find.byType(PairviAiScreen), findsNothing);
      await tap(tester, find.text('AI से पहचानें / फिर जाँचें'));
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('dak-ai-source-1')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('dak-ai-source-2')),
            )
            .value,
        isTrue,
      );
      store.loadFailure = null;
      await tester.tap(find.byKey(const ValueKey('dak-ai-use-sources')));
      await tester.pumpAndSettle();
      expect(find.byType(PairviAiScreen), findsOneWidget);
      expect(store.loadedSourceIds, [
        [2],
        [2],
      ]);
      expect((await store.get(1)).sources.length, 2);
      expect((await store.get(1)).drafts.length, 1);
      expect(store.commitAttempts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

DakIntakeSource _retainedSource(int id, List<int> pages) => DakIntakeSource(
  id: id,
  batchId: 1,
  name: 'पत्र $id.pdf',
  filePath: '/unused/source-$id',
  fileType: 'pdf',
  vaultId: 'test-vault-$id',
  mimeType: 'application/pdf',
  originalPages: pages,
  fingerprint: 'test-source-$id',
);

const _source = DakIntakeSource(
  id: 77,
  batchId: 1,
  name: 'scan.pdf',
  filePath: '/unused/test-source',
  fileType: 'pdf',
  vaultId: 'test-vault',
  mimeType: 'application/pdf',
  originalPages: [2, 5],
  fingerprint: 'test-source',
);

DakIntakeDraft _draft(
  int id, {
  bool reviewed = false,
  DakIntakeCandidate? candidate,
}) {
  final value =
      candidate ??
      DakIntakeCandidate(
        category: DakCategory.other,
        fields: {'subject': 'डाक $id'},
        originalText: 'मूल पाठ $id',
      );
  return DakIntakeDraft(
    id: id,
    batchId: 1,
    candidate: value,
    record: DakRecord(
      receivedDate: '2026-12-13',
      category: value.category,
      fields: value.fields,
      informationText: value.originalText,
    ),
    sourcePages: const {},
    reviewed: reviewed,
    updatedAt: 'v0',
  );
}

class _MemoryIntakeStore implements DakIntakeStore {
  _MemoryIntakeStore(
    List<DakIntakeDraft> drafts, {
    List<DakIntakeSource> sources = const [],
  }) {
    batches[1] = DakIntakeBatch(
      id: 1,
      text: 'मूल पाठ',
      error: '',
      drafts: List.of(drafts),
      sources: List.of(sources),
    );
  }
  final batches = <int, DakIntakeBatch>{};
  final commitAttempts = <int, int>{};
  final savedIds = <int>{};
  final failOnce = <int>{};
  final loadedSourceIds = <List<int>>[];
  var retainSourceCalls = 0;
  Object? loadFailure;
  var version = 0;
  Completer<void>? pauseNextDraftWrite;

  @override
  Future<int> createBatch([String text = '']) async {
    final id = batches.length + 1;
    batches[id] = DakIntakeBatch(
      id: id,
      text: text,
      error: '',
      drafts: [],
      sources: [],
    );
    return id;
  }

  @override
  Future<DakIntakeBatch> get(int id) async => batches[id]!;
  @override
  Future<List<DakIntakeBatch>> list() async => batches.values.toList();
  @override
  Future<void> updateInput(int id, String text, {String? error}) async {
    final batch = batches[id]!;
    batches[id] = DakIntakeBatch(
      id: id,
      text: text,
      error: error ?? batch.error,
      drafts: batch.drafts,
      sources: batch.sources,
    );
  }

  void replace(
    DakIntakeDraft previous, {
    DakRecord? record,
    bool? reviewed,
    Map<int, List<int>>? sourcePages,
    int? savedDakId,
    String? error,
  }) {
    final batch = batches[previous.batchId]!;
    final draft = DakIntakeDraft(
      id: previous.id,
      batchId: previous.batchId,
      candidate: previous.candidate,
      record: record ?? previous.record,
      reviewed: reviewed ?? previous.reviewed,
      sourcePages: sourcePages ?? previous.sourcePages,
      savedDakId: savedDakId ?? previous.savedDakId,
      error: error ?? previous.error,
      updatedAt: 'v${++version}',
    );
    batches[batch.id] = DakIntakeBatch(
      id: batch.id,
      text: batch.text,
      error: batch.error,
      sources: batch.sources,
      drafts: [
        for (final item in batch.drafts) item.id == draft.id ? draft : item,
      ],
    );
  }

  @override
  Future<void> updateDraft(
    DakIntakeDraft draft,
    DakRecord record, {
    bool reviewed = false,
    Map<int, List<int>>? sourcePages,
  }) async {
    final pause = pauseNextDraftWrite;
    if (!reviewed && pause != null) {
      pauseNextDraftWrite = null;
      await pause.future;
    }
    replace(
      draft,
      record: record,
      reviewed: reviewed,
      sourcePages: sourcePages,
      error: '',
    );
  }

  @override
  Future<void> setError(int id, String message) async {
    final draft = batches.values
        .expand((batch) => batch.drafts)
        .firstWhere((draft) => draft.id == id);
    replace(draft, error: message);
  }

  @override
  Future<int> commit(DakIntakeDraft draft) async {
    final fresh = batches[draft.batchId]!.drafts.firstWhere(
      (item) => item.id == draft.id,
    );
    if (fresh.saved) return fresh.savedDakId!;
    if (!fresh.reviewed) throw const FormatException('पहले जानकारी जाँचें।');
    commitAttempts.update(draft.id, (count) => count + 1, ifAbsent: () => 1);
    if (failOnce.remove(draft.id)) throw StateError('परीक्षण सेव असफल');
    final id = 1000 + draft.id;
    savedIds.add(id);
    replace(fresh, savedDakId: id, error: '');
    return id;
  }

  @override
  Future<void> deleteBatch(int batchId) async => batches.remove(batchId);
  @override
  Future<List<DakIntakeSource>> retainSources(
    int batchId,
    List<PairviAiAttachment> attachments,
  ) async {
    retainSourceCalls++;
    return batches[batchId]!.sources;
  }

  @override
  Future<List<PairviAiAttachment>> loadSources(
    List<DakIntakeSource> sources, {
    Map<int, List<int>>? sourcePages,
  }) async {
    loadedSourceIds.add(sources.map((source) => source.id).toList());
    if (loadFailure case final failure?) throw failure;
    final attachments = [
      for (final source in sources)
        PairviAiAttachment(
          name: source.name,
          bytes: Uint8List.fromList([37, 80, 68, 70, 45]),
          mimeType: source.mimeType,
          pages: (sourcePages?[source.id] ?? source.originalPages).length,
          sourcePages: sourcePages?[source.id] ?? source.originalPages,
        ),
    ];
    PairviAiClient.validateAttachments(attachments);
    return attachments;
  }

  @override
  Future<void> addCandidates(
    int batchId,
    List<DakIntakeCandidate> candidates, {
    List<DakIntakeSource> requestSources = const [],
    DakIntakeDraft? replacingDraft,
  }) async {
    final batch = batches[batchId]!;
    final existing = [
      for (final draft in batch.drafts)
        if (draft.id != replacingDraft?.id) draft,
    ];
    var nextId = batches.values
        .expand((batch) => batch.drafts)
        .fold<int>(0, (maxId, draft) => draft.id > maxId ? draft.id : maxId);
    batches[batchId] = DakIntakeBatch(
      id: batchId,
      text: batch.text,
      error: '',
      sources: batch.sources,
      drafts: [
        ...existing,
        for (final candidate in candidates)
          DakIntakeDraft(
            id: ++nextId,
            batchId: batchId,
            candidate: candidate,
            record: DakRecord(
              receivedDate: '2026-12-13',
              category: candidate.category,
              fields: candidate.fields,
              sourceText: candidate.originalText,
            ),
            sourcePages: const {},
            updatedAt: 'v${++version}',
          ),
      ],
    );
  }

  @override
  Future<void> merge(List<DakIntakeDraft> drafts) async =>
      throw UnimplementedError();
}
