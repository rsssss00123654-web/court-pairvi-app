import 'dart:async';
import 'dart:convert';

import 'package:court_pairvi_register/screens/pairvi_ai_screen.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_context.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _fakeKey = 'AQ.synthetic-chat-widget-key_123';
const _instruction = 'कृपया यह शब्द समझें: नमूना';

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{
    'pairvi_gemini_personal_key_v1': _fakeKey,
    'pairvi_gemini_selected_model_v1': 'gemini-chat-test',
  };
  int reads = 0;

  @override
  Future<String?> read(String key) async {
    reads++;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _Transport implements PairviAiTransport {
  final requests = <Map<String, dynamic>>[];
  Future<PairviAiHttpResponse> Function(int count)? respond;

  @override
  Future<PairviAiHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    expect(method, 'POST');
    expect(uri.host, 'generativelanguage.googleapis.com');
    expect(headers['x-goog-api-key'], _fakeKey);
    requests.add(jsonDecode(utf8.decode(body!)) as Map<String, dynamic>);
    return respond == null ? _response() : respond!(requests.length);
  }
}

PairviAiHttpResponse _response({int page = 0, String fieldKey = 'court'}) => PairviAiHttpResponse(
  200,
  utf8.encode(
    jsonEncode({
      'candidates': [
        {
          'finishReason': 'STOP',
          'content': {
            'parts': [
              {
                'text': jsonEncode({
                  'action': 'caseDraft',
                  'query': '',
                  'cases': [
                    {
                      'fields': [
                        {
                          'key': fieldKey,
                          'value': 'नमूना',
                          'evidence': 'नमूना',
                          'page': page,
                        },
                      ],
                      'people': [],
                    },
                  ],
                }),
              },
            ],
          },
        },
      ],
    }),
  ),
);

Future<void> _until(WidgetTester tester, Finder finder) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsWidgets);
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.pump();
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find
          .descendant(
            of: find.byType(PairviAiScreen),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 30,
    );
  }
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 350));
  expect(finder.hitTestable(), findsOneWidget);
}

Future<void> _open(
  WidgetTester tester, {
  _Store? store,
  _Transport? transport,
  List<PairviAiAttachment> attachments = const [],
  PairviAiForm form = PairviAiForm.caseDraft,
  PairviAiContext? aiContext,
  Future<bool> Function(PairviAiSelection)? onOpenCase,
  Size size = const Size(600, 1000),
  double textScale = 1,
  EdgeInsets keyboard = EdgeInsets.zero,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          viewInsets: keyboard,
        ),
        child: child!,
      ),
      home: PairviAiScreen(
        settingsStore: store,
        transport: transport,
        initialAttachments: attachments,
        form: form,
        aiContext: aiContext,
        onOpenCase: onOpenCase,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _send(WidgetTester tester, String instruction) async {
  await tester.enterText(
    find.byKey(const ValueKey('pairvi-ai-input')),
    instruction,
  );
  final send = find.byKey(const ValueKey('pairvi-ai-send'));
  await _reveal(tester, send);
  await tester.tap(send);
  await tester.pump();
}

Future<void> _consent(WidgetTester tester) async {
  final dialog = find.byKey(const ValueKey('pairvi-ai-upload-consent'));
  final confirm = find.byKey(const ValueKey('pairvi-ai-upload-confirm'));
  await _until(tester, dialog);
  expect(find.descendant(of: dialog, matching: find.byType(CheckboxListTile)), findsNothing);
  expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
  await tester.tap(confirm);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('one Send resolves local navigation without key or network', (
    tester,
  ) async {
    final store = _Store();
    final transport = _Transport();
    await _open(tester, store: store, transport: transport);
    await _send(tester, 'रजिस्टर खोलें');
    final confirm = find.byKey(const ValueKey('pairvi-ai-confirm-action'));
    await _until(tester, confirm);
    expect(transport.requests, isEmpty);
    expect(store.reads, 0);
    expect(
      find.byKey(const ValueKey('pairvi-ai-upload-consent')),
      findsNothing,
    );
    expect(find.byType(PairviAiScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'local navigation leaves pending attachments in composer without upload',
    (tester) async {
      final store = _Store();
      final transport = _Transport();
      await _open(
        tester,
        store: store,
        transport: transport,
        attachments: [
          PairviAiAttachment(
            name: 'लंबित फोटो',
            bytes: base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==',
            ),
            mimeType: 'image/png',
            pages: 1,
          ),
        ],
      );
      await _send(tester, 'रजिस्टर खोलें');
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-confirm-action')),
      );
      expect(store.reads, 0);
      expect(transport.requests, isEmpty);
      expect(
        find.byKey(const ValueKey('pairvi-ai-upload-consent')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('pairvi-ai-remove-attachment-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('pairvi-ai-turn-1-attachment-0')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cloud routing waits for consent and retains multi-turn context',
    (tester) async {
      final store = _Store();
      final transport = _Transport();
      await _open(tester, store: store, transport: transport);
      await _send(tester, _instruction);
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-upload-consent')),
      );
      expect(transport.requests, isEmpty);
      await _consent(tester);
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-proposal-1-0')),
      );

      const followUp = 'इसे फिर समझें: नमूना';
      await _send(tester, followUp);
      await _consent(tester);
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-proposal-2-0')),
      );
      expect(transport.requests, hasLength(2));
      final contents = transport.requests.last['contents'] as List;
      expect(contents.map((entry) => entry['role']), ['user', 'model', 'user']);
      final serialized = jsonEncode(contents);
      expect(serialized, contains(_instruction));
      expect(serialized, contains(followUp));
      expect(find.byKey(const ValueKey('pairvi-ai-turn-1')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancelling the one send dialog sends no cloud data', (tester) async {
    final store = _Store();
    final transport = _Transport();
    await _open(tester, store: store, transport: transport);
    await _send(tester, _instruction);
    final dialog = find.byKey(const ValueKey('pairvi-ai-upload-consent'));
    await _until(tester, dialog);
    expect(transport.requests, isEmpty);
    await tester.tap(find.descendant(of: dialog, matching: find.text('रद्द')));
    await tester.pumpAndSettle();
    expect(transport.requests, isEmpty);
    expect(find.byKey(const ValueKey('pairvi-ai-proposal-1-0')), findsNothing);
    expect(find.byKey(const ValueKey('pairvi-ai-retry-1')), findsOneWidget);
  });

  testWidgets('Stop cancels the request and ignores a late provider result', (
    tester,
  ) async {
    final response = Completer<PairviAiHttpResponse>();
    final store = _Store();
    final transport = _Transport()..respond = (_) => response.future;
    await _open(tester, store: store, transport: transport);
    await _send(tester, _instruction);
    await _consent(tester);
    expect(transport.requests, hasLength(1));
    final stop = find.byKey(const ValueKey('pairvi-ai-stop'));
    await _reveal(tester, stop);
    await tester.tap(stop);
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('pairvi-ai-input')))
          .enabled,
      isTrue,
    );
    response.complete(_response());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('pairvi-ai-proposal-1-0')), findsNothing);
    expect(transport.requests, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Retry replays its failed snapshot after composer edits', (
    tester,
  ) async {
    final store = _Store();
    final transport = _Transport()
      ..respond = (count) async => count == 1
          ? PairviAiHttpResponse(503, utf8.encode('{"error":{}}'))
          : _response();
    await _open(tester, store: store, transport: transport);
    await _send(tester, _instruction);
    await _consent(tester);
    final retry = find.byKey(const ValueKey('pairvi-ai-retry-1'));
    await _until(tester, retry);
    await tester.enterText(
      find.byKey(const ValueKey('pairvi-ai-input')),
      'अलग नया मसौदा अभी मत भेजें',
    );
    await _reveal(tester, retry);
    await tester.tap(retry);
    await tester.pump();
    expect(transport.requests, hasLength(1));
    await _consent(tester);
    await _until(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    expect(transport.requests, hasLength(2));
    expect(transport.requests.last, equals(transport.requests.first));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('pairvi-ai-input')))
          .controller!
          .text,
      'अलग नया मसौदा अभी मत भेजें',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('context is visible locally and absent from cloud payload', (
    tester,
  ) async {
    final store = _Store();
    final transport = _Transport();
    final context = PairviAiContext(
      form: PairviAiForm.caseDraft,
      currentValues: const {'remarks': 'LOCAL PRIVATE NOTE 88'},
      caseIdentity: const {'crime_no': '98537/2026'},
    );
    await _open(tester, store: store, transport: transport, aiContext: context);
    expect(find.textContaining('98537/2026'), findsWidgets);
    await _send(tester, _instruction);
    await _consent(tester);
    await _until(tester, find.byKey(const ValueKey('pairvi-ai-proposal-1-0')));
    final payload = jsonEncode(transport.requests.single);
    expect(payload, isNot(contains('LOCAL PRIVATE NOTE 88')));
    expect(payload, isNot(contains('98537/2026')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('review requires checked fields and explicit form confirmation', (
    tester,
  ) async {
    final store = _Store();
    final transport = _Transport();
    final applied = <PairviAiSelection>[];
    await _open(
      tester,
      store: store,
      transport: transport,
      onOpenCase: (selection) async {
        applied.add(selection);
        return false;
      },
    );
    await _send(tester, _instruction);
    await _consent(tester);
    final proposal = find.byKey(const ValueKey('pairvi-ai-proposal-1-0'));
    await _until(tester, proposal);
    expect(applied, isEmpty);
    await _reveal(tester, proposal);
    await tester.tap(proposal);
    final field = find.byKey(const ValueKey('pairvi-ai-review-field-0'));
    final confirm = find.byKey(const ValueKey('pairvi-ai-review-confirm'));
    await _until(tester, field);
    expect(tester.widget<CheckboxListTile>(field).value, isFalse);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(field);
    await tester.pump();
    expect(applied, isEmpty);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(applied, hasLength(1));
    expect(applied.single.selected.value('court'), 'नमूना');
    expect(applied.single.cloud, isTrue);
    expect(tester.widget<ListTile>(proposal).enabled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'multiple attachments retain order and removable composer chips',
    (tester) async {
      final store = _Store();
      final transport = _Transport()..respond = (_) async => _response(page: 2);
      final pixel = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==',
      );
      await _open(
        tester,
        store: store,
        transport: transport,
        attachments: [
          PairviAiAttachment(
            name: 'पहला.png',
            bytes: pixel,
            mimeType: 'image/png',
            pages: 1,
          ),
          PairviAiAttachment(
            name: 'दूसरा.png',
            bytes: pixel,
            mimeType: 'image/png',
            pages: 1,
          ),
        ],
      );
      expect(
        find.byKey(const ValueKey('pairvi-ai-remove-attachment-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('pairvi-ai-remove-attachment-1')),
        findsOneWidget,
      );
      await _send(tester, _instruction);
      await _consent(tester);
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-proposal-1-0')),
      );
      final contents = transport.requests.single['contents'] as List;
      final parts = (contents.last as Map)['parts'] as List;
      expect(
        parts.where((part) => (part as Map).containsKey('inlineData')),
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DAK review returns original page from its request after composer removal',
    (tester) async {
      final applied = <PairviAiSelection>[];
      final transport = _Transport()
        ..respond = (_) async => _response(page: 2, fieldKey: 'court_name');
      final pixel = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==',
      );
      await _open(tester, store: _Store(), transport: transport,
        form: PairviAiForm.dak, attachments: [
          PairviAiAttachment(name: 'पहला', bytes: pixel, mimeType: 'image/png', pages: 1),
          PairviAiAttachment(name: 'चुना पत्र', bytes: pixel, mimeType: 'image/png',
            pages: 1, sourcePages: [21]),
        ], onOpenCase: (selection) async {
          applied.add(selection);
          return false;
        });
      await _send(tester, 'डाक दस्तावेज़ की उपलब्ध जानकारी पढ़ें');
      await _until(tester, find.byKey(const ValueKey('pairvi-ai-upload-consent')));
      expect(find.textContaining('मूल पृष्ठ 21'), findsWidgets);
      expect(transport.requests, isEmpty);
      await _consent(tester);
      final proposal = find.byKey(const ValueKey('pairvi-ai-proposal-1-0'));
      await _until(tester, proposal);
      final remove = find.byKey(const ValueKey('pairvi-ai-remove-attachment-0'));
      await _reveal(tester, remove);
      await tester.tap(remove);
      await tester.pump();
      await _reveal(tester, proposal);
      await tester.tap(proposal);
      final field = find.byKey(const ValueKey('pairvi-ai-review-field-0'));
      await _until(tester, field);
      expect(find.text('चुना पत्र · मूल पृष्ठ 21'), findsOneWidget);
      await tester.tap(field);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pairvi-ai-review-confirm')));
      await tester.pumpAndSettle();
      expect(applied, hasLength(1));
      expect(applied.single.selected.fields.single.page, 2);
      expect(applied.single.sourceLabels, {2: 'चुना पत्र · मूल पृष्ठ 21'});
      expect(() => applied.single.sourceLabels[2] = 'changed', throwsUnsupportedError);
      expect(jsonEncode(transport.requests.single), isNot(contains('मूल पृष्ठ 21')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'older result previews its original page after attachment removal',
    (tester) async {
      final first = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==',
      );
      final second = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGNkYPjPwMDAxMDAwMDAAAALHwEDmIWXfgAAAABJRU5ErkJggg==',
      );
      await _open(
        tester,
        store: _Store(),
        transport: _Transport()..respond = (_) async => _response(page: 2),
        attachments: [
          PairviAiAttachment(
            name: 'पहला.png',
            bytes: first,
            mimeType: 'image/png',
            pages: 1,
          ),
          PairviAiAttachment(
            name: 'दूसरा.png',
            bytes: second,
            mimeType: 'image/png',
            pages: 1,
          ),
        ],
      );
      await _send(tester, _instruction);
      await _consent(tester);
      final proposal = find.byKey(const ValueKey('pairvi-ai-proposal-1-0'));
      await _until(tester, proposal);
      final remove = find.byKey(
        const ValueKey('pairvi-ai-remove-attachment-0'),
      );
      await _reveal(tester, remove);
      await tester.tap(remove);
      await tester.pump();
      await _reveal(tester, proposal);
      await tester.tap(proposal);
      final source = find.byKey(const ValueKey('pairvi-ai-source-field-0'));
      await _until(tester, source);
      await tester.tap(source);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final preview = find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(Image),
      );
      expect(preview, findsOneWidget);
      final image = tester.widget<Image>(preview).image as MemoryImage;
      expect(image.bytes, orderedEquals(second));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'new case command separates later follow-ups from the earlier case',
    (tester) async {
      final store = _Store();
      final transport = _Transport();
      await _open(tester, store: store, transport: transport);
      await _send(tester, 'मुकदमा संख्या: 11/2026');
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-proposal-1-0')),
      );
      await _send(tester, 'नया केस जोड़ें');
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-proposal-2-0')),
      );
      expect(transport.requests, isEmpty);
      await _send(tester, _instruction);
      await _consent(tester);
      await _until(
        tester,
        find.byKey(const ValueKey('pairvi-ai-proposal-3-0')),
      );
      expect(transport.requests, hasLength(1));
      expect(jsonEncode(transport.requests.single), isNot(contains('11/2026')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'composer remains reachable on a narrow enlarged keyboard layout',
    (tester) async {
      await _open(
        tester,
        store: _Store(),
        transport: _Transport(),
        size: const Size(320, 640),
        textScale: 1.8,
        keyboard: const EdgeInsets.only(bottom: 260),
      );
      final input = find.byKey(const ValueKey('pairvi-ai-input'));
      final send = find.byKey(const ValueKey('pairvi-ai-send'));
      expect(input.hitTestable(), findsOneWidget);
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.getSize(send).height, greaterThanOrEqualTo(48));
      expect(tester.getRect(send).bottom, lessThanOrEqualTo(380));
      expect(tester.takeException(), isNull);
    },
  );
}
