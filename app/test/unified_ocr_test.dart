import 'dart:async';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/cloud_vision_ocr.dart';
import 'package:court_pairvi_register/services/unified_ocr.dart';
import 'package:court_pairvi_register/services/ocr_ai_evidence.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fusion.dart';
import 'package:court_pairvi_register/utils/ocr_page_layout.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter_test/flutter_test.dart';

CloudVisionResult reading(String text) =>
    CloudVisionResult(text, OcrPageLayout(text, const {}), 100, 100);

class FakeEngine implements OcrRecognitionSession {
  FakeEngine(this.run, {this.isLocal = true});
  final Future<CloudVisionResult> Function() run;
  @override
  final bool isLocal;
  int calls = 0;
  @override
  Future<CloudVisionResult> recognize(Uint8List bytes) {
    calls++;
    return run();
  }
}

class MemoryStore implements PairviAiSettingsStore {
  final values = <String,String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async { values[key] = value; }
  @override
  Future<void> delete(String key) async { values.remove(key); }
}

void main() {
  final image = Uint8List.fromList([1,2,3]);
  test('one saved mode, invalid or absent value remains offline', () async {
    final store = MemoryStore();
    expect(await UnifiedOcrSettings.read(store: store), UnifiedOcrMode.offline);
    for (final mode in UnifiedOcrMode.values) {
      await UnifiedOcrSettings.save(mode, store: store);
      expect(await UnifiedOcrSettings.read(store: store), mode);
    }
    await store.write(UnifiedOcrSettings.key, 'invalid');
    expect(await UnifiedOcrSettings.read(store: store), UnifiedOcrMode.offline);
  });

  test('offline never even asks for cloud authorization', () async {
    final local = FakeEngine(() async => reading('FIR No: 344/2025'));
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.offline,
      local: local, authorizeCloud: () async => throw StateError('must not authorize'),
      cancelled: () => false);
    expect((await session.recognize(image)).rawText, 'FIR No: 344/2025');
    expect(local.calls, 1);
  });

  test('offline cancellation after recognition discards the late result', () async {
    var cancelled = false;
    final engine = FakeEngine(() async {
      cancelled = true;
      return reading('late result');
    });
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.offline,
      local: engine, authorizeCloud: () async => throw StateError('must not authorize'),
      cancelled: () => cancelled);
    await expectLater(session.recognize(image), throwsA(isA<OcrScanCancelled>()));
  });

  test('rasterized selected PDF pages keep their original page numbers', () {
    final draft = OcrDraft(const [], '', pageCount: 2, sourcePageNumbers: const [8, 14],
      aiImages: {1: OcrPageImage(image, 'image/png'), 2: OcrPageImage(image, 'image/png')});
    final attachments = OcrAiEvidence.images(draft);
    expect(attachments.map((item) => item.originalPage(1)), [8, 14]);
    expect(OcrAiEvidence.images(draft, page: 2).single.originalPage(1), 14);
  });

  test('combined preserves distinct readings and refuses conflicting FIR selection', () async {
    final local = FakeEngine(() async => reading('FIR No: 344/2025'));
    final cloud = FakeEngine(() async => reading('FIR No: 344/2026'), isLocal: false);
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.combined,
      local: local, authorizeCloud: () async => cloud, cancelled: () => false);
    final result = await session.recognize(image);
    expect(local.calls, 1);
    expect(cloud.calls, 1);
    final draft = PrintedOcrParser.parseAlternatives([UnifiedOcrSession.readings(result)]);
    expect(draft.hasConflict('year'), isTrue);
    expect(draft.suggestedScalarSelections(canFill: (_) => true, isEmpty: (_) => true)
        .map((i) => draft.candidates[i].key), isNot(contains('year')));
    expect(result.engineNotes, hasLength(2));
  });

  test('parallel starts both readers without waiting for the first to finish', () async {
    final localDone = Completer<CloudVisionResult>();
    final cloudDone = Completer<CloudVisionResult>();
    final localStarted = Completer<void>();
    final cloudStarted = Completer<void>();
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.parallel,
      local: FakeEngine(() { localStarted.complete(); return localDone.future; }),
      authorizeCloud: () async => FakeEngine(() { cloudStarted.complete(); return cloudDone.future; }),
      cancelled: () => false);
    final result = session.recognize(image);
    await Future.wait([localStarted.future, cloudStarted.future]);
    localDone.complete(reading('थाना: उदाहरण'));
    cloudDone.complete(reading('थाना: उदाहरण'));
    expect(UnifiedOcrSession.readings(await result), ['थाना: उदाहरण']);
  });

  test('smart mode consults cloud for incomplete source; refusal preserves local', () async {
    var authorized = 0;
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.smart,
      local: FakeEngine(() async => reading('थाना: उदाहरण')),
      authorizeCloud: () async { authorized++; return null; }, cancelled: () => false);
    expect((await session.recognize(image)).rawText, 'थाना: उदाहरण');
    expect(authorized, 1);
  });

  test('cloud failure retains local; later pages do not repeat failed request', () async {
    final cloud = FakeEngine(() async => throw const CloudOcrException('failed'), isLocal: false);
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.combined,
      local: FakeEngine(() async => reading('FIR No: 344/2025')),
      authorizeCloud: () async => cloud, cancelled: () => false);
    expect((await session.recognize(image)).rawText, 'FIR No: 344/2025');
    expect((await session.recognize(image)).rawText, 'FIR No: 344/2025');
    expect(cloud.calls, 1);
  });

  test('cancelled session never calls either engine', () async {
    final local = FakeEngine(() async => reading('थाना: उदाहरण'));
    final session = UnifiedOcrSession(mode: UnifiedOcrMode.parallel,
      local: local, authorizeCloud: () async => throw StateError('not allowed'),
      cancelled: () => true);
    await expectLater(session.recognize(image), throwsA(isA<OcrScanCancelled>()));
    expect(local.calls, 0);
  });

  test('OCR mode respects explicitly selected AI providers', () {
    const saved = PairviAiPolicy(combined: [PairviAiProvider.gemini, PairviAiProvider.chatgpt]);
    final policy = UnifiedOcrMode.parallel.aiPolicy(saved);
    expect(policy.mode, PairviAiMode.combined);
    expect(policy.parallel, isTrue);
    expect(policy.providers, saved.combined);
    expect(UnifiedOcrMode.combined.aiPolicy(saved).parallel, isFalse);
    final smart = UnifiedOcrMode.smart.aiPolicy(saved);
    expect(smart.mode, PairviAiMode.fallback);
    expect(smart.providers, [PairviAiProvider.gemini, PairviAiProvider.chatgpt]);
  });

  test('blank OCR and malformed source page markers are not evidence', () {
    final blank = OcrAiEvidence.fromDraft(const OcrDraft([], '  \n '),
        form: PairviAiForm.caseDraft);
    expect(blank.hasText, isFalse);
    final malformed = OcrDraft(const [],
        '--- पृष्ठ ${'9' * 40} ---\nथाना: गलत\n--- पृष्ठ 2 ---\nथाना: उदाहरण',
        pageCount: 2);
    expect(OcrAiEvidence.readings(malformed), {2: ['थाना: उदाहरण']});
  });

  test('OCR/AI disagree on a case identity even when AI omits the year', () {
    final draft = PrintedOcrParser.parseAlternatives([
      ['FIR No: 344/2025\nथाना: उदाहरण', 'FIR No: 344/2026\nथाना: उदाहरण'],
    ]);
    final evidence = OcrAiEvidence.fromDraft(draft, form: PairviAiForm.caseDraft);
    const ai = PairviAiPlan(PairviAiAction.caseDraft, cases: [
      PairviAiCase([PairviAiValue('thana','उदाहरण','थाना: उदाहरण',1)], []),
    ]);
    final guarded = evidence.constrain(ai, withAttachments: true);
    expect(guarded.cases, isEmpty);
    expect(guarded.recognitionWarnings, isNotEmpty);
  });

  test('same-page date disagreement withheld, different pages not combined', () {
    final draft = PrintedOcrParser.parseAlternatives([
      ['अग्रिम तिथि: 11/12/2026'], ['अग्रिम तिथि: 12/12/2026'],
    ]);
    final evidence = OcrAiEvidence.fromDraft(draft, form: PairviAiForm.caseDraft);
    const ai = PairviAiPlan(PairviAiAction.caseDraft, cases: [
      PairviAiCase([PairviAiValue('next_date','2026-12-13','अग्रिम तिथि: 13/12/2026',1)], []),
      PairviAiCase([PairviAiValue('next_date','2026-12-12','अग्रिम तिथि: 12/12/2026',2)], []),
    ]);
    final guarded = evidence.constrain(ai, withAttachments: true);
    expect(guarded.cases, hasLength(1));
    expect(guarded.cases.single.fields.single.page, 2);
  });

  test('text-only review maps unique source quotes to the original page', () {
    final draft = PrintedOcrParser.parseAlternatives([
      ['थाना: प्रथम'], ['थाना: द्वितीय'],
    ]);
    final evidence = OcrAiEvidence.fromDraft(draft, form: PairviAiForm.caseDraft);
    const review = PairviAiPlan(PairviAiAction.caseDraft, cases: [
      PairviAiCase([PairviAiValue('thana','द्वितीय','थाना: द्वितीय',0)], []),
    ]);
    final mapped = evidence.mapTextReview(review, withAttachments: true);
    expect(mapped.cases.single.fields.single.page, 2);
  });

  test('text reviewer cannot attach an identical quote to an arbitrary page', () {
    final evidence = OcrAiEvidence.fromDraft(PrintedOcrParser.parseAlternatives([
      ['थाना: उदाहरण'], ['थाना: उदाहरण'],
    ]), form: PairviAiForm.caseDraft);
    const review = PairviAiPlan(PairviAiAction.caseDraft, cases: [
      PairviAiCase([PairviAiValue('thana','उदाहरण','थाना: उदाहरण',0)], []),
    ]);
    final mapped = evidence.mapTextReview(review, withAttachments: true);
    expect(mapped.cases, isEmpty);
    expect(mapped.recognitionWarnings, isNotEmpty);
  });

  test('OCR fields survive an empty AI proposal', () {
    final evidence = OcrAiEvidence.fromDraft(PrintedOcrParser.parseAlternatives([
      ['थाना: उदाहरण\nअग्रिम तिथि: 11/12/2026'],
    ]), form: PairviAiForm.caseDraft);
    final result = evidence.constrain(
      const PairviAiPlan(PairviAiAction.caseDraft), withAttachments: true);
    expect(result.cases.single.value('thana'), 'उदाहरण');
    expect(result.cases.single.value('next_date'), '2026-12-11');
  });

  test('compatible same-page case keeps a local date omitted by AI', () {
    final evidence = OcrAiEvidence.fromDraft(PrintedOcrParser.parseAlternatives([
      ['CNR: UPAB012345672026\nअग्रिम तिथि: 11/12/2026'],
    ]), form: PairviAiForm.caseDraft);
    const review = PairviAiPlan(PairviAiAction.caseDraft, cases: [
      PairviAiCase([PairviAiValue('cnr','UPAB012345672026','CNR: UPAB012345672026',1)], []),
    ]);
    final result = evidence.constrain(review, withAttachments: true);
    expect(result.cases.single.value('next_date'), '2026-12-11');
  });

  test('text reviewer cannot join quotes across separate letters', () {
    final evidence = OcrAiEvidence.fromDraft(PrintedOcrParser.parseAlternatives([
      ['थाना: प्रथम'], ['अग्रिम तिथि: 12/12/2026'],
    ]), form: PairviAiForm.caseDraft);
    const review = PairviAiPlan(PairviAiAction.caseDraft, cases: [
      PairviAiCase([
        PairviAiValue('thana','प्रथम','थाना: प्रथम',0),
        PairviAiValue('next_date','2026-12-12','अग्रिम तिथि: 12/12/2026',0),
      ], []),
    ]);
    expect(evidence.mapTextReview(review, withAttachments: true).cases, isEmpty);
  });

}
