import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = 'test-only-chat-key';
const _keyName = 'pairvi_gemini_personal_key_v1';
const _modelName = 'pairvi_gemini_selected_model_v1';
const _usageName = 'pairvi_ai_daily_count_v1';

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{
    _keyName: _key,
    _modelName: 'gemini-3.8-flash',
  };

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _WaitingStore extends _Store {
  final reached = Completer<void>();
  final release = Completer<void>();
  bool _paused = false;

  @override
  Future<String?> read(String key) async {
    if (!_paused) {
      _paused = true;
      reached.complete();
      await release.future;
    }
    return super.read(key);
  }
}

class _Transport implements PairviAiTransport {
  _Transport({this.response});
  final PairviAiHttpResponse? response;
  final pending = Completer<PairviAiHttpResponse>();
  final reached = Completer<void>();
  final calls = <Map<String, dynamic>>[];

  @override
  Future<PairviAiHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    calls.add(jsonDecode(utf8.decode(body!)) as Map<String, dynamic>);
    if (!reached.isCompleted) reached.complete();
    return response ?? await pending.future;
  }
}

class _HoldingHttpClient implements HttpClient {
  final opened = Completer<void>();
  final request = Completer<HttpClientRequest>();
  int closeCount = 0;
  bool forced = false;
  Uri? uri;
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    uri = url;
    opened.complete();
    return request.future;
  }

  @override
  void close({bool force = false}) {
    closeCount++;
    forced = force;
    if (!request.isCompleted) {
      request.completeError(const SocketException('closed test connection'));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PairviAiAttachment _attachment({
  String name = 'source.png',
  int size = 3,
  String mime = 'image/png',
  int pages = 1,
}) => PairviAiAttachment(
  name: name,
  bytes: Uint8List(size),
  mimeType: mime,
  pages: pages,
);

Map<String, Object> _value(
  String key,
  String value, {
  String? quote,
  int page = 0,
}) => {'key': key, 'value': value, 'evidence': quote ?? value, 'page': page};

PairviAiHttpResponse _reply(List<Map<String, Object>> fields) =>
    PairviAiHttpResponse(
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
                        {'fields': fields, 'people': []},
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

Matcher get _cancelled => isA<PairviAiException>().having(
  (e) => e.code,
  'cancelled category',
  PairviAiErrorCode.cancelled,
);

void main() {
  group('bounded attachment snapshots', () {
    test('owns immutable bytes and history proposal lists', () {
      final source = Uint8List.fromList([1, 2, 3]);
      final attachment = PairviAiAttachment(
        name: 'a.png',
        bytes: source,
        mimeType: 'image/png',
        pages: 1,
      );
      source[0] = 9;
      expect(attachment.bytes, [1, 2, 3]);
      expect(() => attachment.bytes[0] = 8, throwsUnsupportedError);
      final fields = [const PairviAiValue('court', 'CJM', 'CJM', 0)];
      final people = <PairviAiPerson>[];
      final cases = [PairviAiCase(fields, people)];
      final turn = PairviAiHistoryTurn(
        instruction: 'CJM',
        plan: PairviAiPlan(PairviAiAction.caseDraft, cases: cases),
      );
      fields.clear();
      cases.clear();
      expect(turn.plan.cases.single.value('court'), 'CJM');
      expect(() => turn.plan.cases.clear(), throwsUnsupportedError);
      expect(
        () => turn.plan.cases.single.fields.clear(),
        throwsUnsupportedError,
      );
    });

    test(
      'sends ordered inline parts with global PDF and image page ranges',
      () {
        final body = PairviAiClient.requestBody(
          'दोनों दस्तावेज पढ़ें',
          caseOnly: true,
          attachments: [
            _attachment(name: 'first.pdf', mime: 'application/pdf', pages: 2),
            _attachment(name: 'second.png'),
          ],
        );
        final contents = body['contents'] as List;
        final parts = (contents.single as Map)['parts'] as List;
        expect(
          parts.where((p) => (p as Map).containsKey('inlineData')).length,
          2,
        );
        expect(parts[1]['text'], contains('pages 1 through 2'));
        expect(parts[3]['text'], contains('pages 3 through 3'));
        expect(parts[2]['inlineData']['mimeType'], 'application/pdf');
        expect(parts[4]['inlineData']['mimeType'], 'image/png');
        // Local file names cannot become extra operator instructions.
        expect(jsonEncode(body), isNot(contains('first.pdf')));
      },
    );

    test('enforces combined bytes/pages/count and single-page images', () {
      expect(
        () => PairviAiClient.validateAttachments([
          _attachment(size: 3500000),
          _attachment(size: 3500000),
        ]),
        returnsNormally,
      );
      for (final attachments in [
        [_attachment(size: 3500001), _attachment(size: 3500000)],
        [_attachment(mime: 'application/pdf', pages: 20), _attachment()],
        List.generate(7, (_) => _attachment()),
        [_attachment(pages: 2)],
        [_attachment(mime: 'application/pdf', pages: 0)],
        [_attachment(mime: 'text/html')],
        [_attachment(size: 0)],
      ]) {
        expect(
          () => PairviAiClient.validateAttachments(attachments),
          throwsA(isA<PairviAiException>()),
        );
      }
      expect(
        () => PairviAiClient.requestBody(
          'read',
          caseOnly: true,
          file: Uint8List(3),
          mimeType: 'image/png',
          attachments: [_attachment()],
        ),
        throwsA(isA<PairviAiException>()),
      );
    });

    test('legacy one-file API retains explicit PDF page count', () async {
      final transport = _Transport(
        response: _reply([_value('court', 'CJM', page: 2)]),
      );
      final plan = await PairviAiClient.propose(
        apiKey: _key,
        instruction: 'read',
        caseOnly: true,
        file: Uint8List(3),
        mimeType: 'application/pdf',
        documentPages: 2,
        store: _Store(),
        transport: transport,
      );
      expect(plan.cases.single.fields.single.page, 2);
    });

    test(
      'decoder rejects source pages beyond the combined attachment set',
      () async {
        final transport = _Transport(
          response: _reply([
            _value('court', 'CJM', page: 3),
            _value('thana', 'Kotwali', page: 4),
          ]),
        );
        final plan = await PairviAiClient.propose(
          apiKey: _key,
          instruction: 'read',
          caseOnly: true,
          attachments: [
            _attachment(mime: 'application/pdf', pages: 2),
            _attachment(),
          ],
          store: _Store(),
          transport: transport,
        );
        expect(plan.cases.single.value('court'), 'CJM');
        expect(plan.cases.single.value('thana'), isEmpty);
      },
    );
  });

  group('operator-only conversation evidence', () {
    test(
      'alternates user/model turns and excludes historical document claims',
      () {
        final body = PairviAiClient.requestBody(
          'नया पता जोड़ें',
          caseOnly: true,
          history: [
            PairviAiHistoryTurn(
              instruction: 'मुकदमा नंबर: 12',
              plan: const PairviAiPlan(
                PairviAiAction.caseDraft,
                cases: [
                  PairviAiCase([
                    PairviAiValue('case_no', '12', 'मुकदमा नंबर: 12', 0),
                    PairviAiValue(
                      'court',
                      'OLD DOCUMENT COURT',
                      'OLD DOCUMENT COURT',
                      1,
                    ),
                    PairviAiValue(
                      'thana',
                      'MODEL ONLY FACT',
                      'MODEL ONLY FACT',
                      0,
                    ),
                  ], []),
                ],
              ),
            ),
          ],
        );
        final contents = body['contents'] as List;
        expect(contents.map((c) => c['role']), ['user', 'model', 'user']);
        final previousModel = contents[1]['parts'][0]['text'] as String;
        expect(previousModel, contains('मुकदमा नंबर: 12'));
        expect(previousModel, isNot(contains('OLD DOCUMENT COURT')));
        expect(previousModel, isNot(contains('MODEL ONLY FACT')));
      },
    );

    test('accumulated proposals retain quotes from any earlier user turn', () {
      final history = [
        PairviAiHistoryTurn(
          instruction: 'court: CJM',
          plan: const PairviAiPlan(
            PairviAiAction.caseDraft,
            cases: [
              PairviAiCase([
                PairviAiValue('court', 'CJM', 'court: CJM', 0),
              ], []),
            ],
          ),
        ),
        PairviAiHistoryTurn(
          instruction: 'थाना: कोतवाली',
          plan: const PairviAiPlan(
            PairviAiAction.caseDraft,
            cases: [
              PairviAiCase([
                PairviAiValue('court', 'CJM', 'court: CJM', 0),
                PairviAiValue('thana', 'कोतवाली', 'थाना: कोतवाली', 0),
              ], []),
            ],
          ),
        ),
      ];
      final body = PairviAiClient.requestBody(
        'आगे पढ़ें',
        caseOnly: true,
        history: history,
      );
      final model = (body['contents'] as List)[3]['parts'][0]['text'] as String;
      expect(model, contains('court: CJM'));
      expect(model, contains('थाना: कोतवाली'));
    });

    test(
      'accepts prior operator quotes but neither model facts nor joined quotes',
      () async {
        final plan = await PairviAiClient.propose(
          apiKey: _key,
          instruction: 'नया निर्देश',
          caseOnly: true,
          history: [
            PairviAiHistoryTurn(
              instruction: 'court: CJM',
              plan: const PairviAiPlan(
                PairviAiAction.caseDraft,
                cases: [
                  PairviAiCase([
                    PairviAiValue(
                      'thana',
                      'MODEL ONLY FACT',
                      'MODEL ONLY FACT',
                      0,
                    ),
                  ], []),
                ],
              ),
            ),
          ],
          store: _Store(),
          transport: _Transport(
            response: _reply([
              _value('court', 'CJM', quote: 'court: CJM'),
              _value('thana', 'MODEL ONLY FACT'),
              _value('remarks', 'CJM नया', quote: 'CJM नया'),
            ]),
          ),
        );
        expect(plan.cases.single.value('court'), 'CJM');
        expect(plan.cases.single.value('thana'), isEmpty);
        expect(plan.cases.single.value('remarks'), isEmpty);
      },
    );

    test(
      'rejects oversized history before storage/network and never truncates',
      () async {
        final transport = _Transport();
        final store = _Store();
        final turns = List.generate(
          7,
          (_) => PairviAiHistoryTurn(
            instruction: 'read',
            plan: const PairviAiPlan(PairviAiAction.caseDraft),
          ),
        );
        await expectLater(
          PairviAiClient.propose(
            apiKey: _key,
            instruction: 'read',
            caseOnly: true,
            history: turns,
            store: store,
            transport: transport,
          ),
          throwsA(isA<PairviAiException>()),
        );
        expect(transport.calls, isEmpty);
        expect(store.values.containsKey(_usageName), isFalse);
        expect(
          () => PairviAiClient.requestBody(
            'x' * 7000,
            caseOnly: true,
            history: [
              PairviAiHistoryTurn(
                instruction: 'y' * 6000,
                plan: const PairviAiPlan(PairviAiAction.caseDraft),
              ),
            ],
          ),
          throwsA(isA<PairviAiException>()),
        );
      },
    );
  });

  group('request cancellation', () {
    test(
      'pre-cancelled requests do not read quota or contact transport',
      () async {
        final cancellation = PairviAiCancellation()..cancel();
        final transport = _Transport();
        final store = _Store();
        await expectLater(
          PairviAiClient.propose(
            apiKey: _key,
            instruction: 'court: CJM',
            caseOnly: true,
            cancellation: cancellation,
            store: store,
            transport: transport,
          ),
          throwsA(_cancelled),
        );
        expect(transport.calls, isEmpty);
        expect(store.values.containsKey(_usageName), isFalse);
        cancellation.cancel();
        expect(cancellation.isCancelled, isTrue);
      },
    );

    test(
      'cancels during settings lookup without sending after it completes',
      () async {
        final store = _WaitingStore();
        final transport = _Transport();
        final cancellation = PairviAiCancellation();
        final result = PairviAiClient.propose(
          apiKey: _key,
          instruction: 'court: CJM',
          caseOnly: true,
          cancellation: cancellation,
          store: store,
          transport: transport,
        );
        final assertion = expectLater(result, throwsA(_cancelled));
        await store.reached.future;
        cancellation.cancel();
        await assertion;
        store.release.complete();
        await Future<void>.delayed(Duration.zero);
        expect(transport.calls, isEmpty);
        expect(store.values.containsKey(_usageName), isFalse);
      },
    );

    for (final lateError in [false, true]) {
      test(
        'promptly cancels and consumes late ${lateError ? 'error' : 'success'}',
        () async {
          final transport = _Transport();
          final cancellation = PairviAiCancellation();
          final store = _Store();
          final result = PairviAiClient.propose(
            apiKey: _key,
            instruction: 'court: CJM',
            caseOnly: true,
            cancellation: cancellation,
            store: store,
            transport: transport,
          );
          final assertion = expectLater(result, throwsA(_cancelled));
          await transport.reached.future;
          cancellation.cancel();
          await assertion;
          expect(
            transport.pending.isCompleted,
            isFalse,
            reason: 'Stop must not wait for an uncooperative transport',
          );
          if (lateError) {
            transport.pending.completeError(
              const SocketException('late test error'),
            );
          } else {
            transport.pending.complete(_reply([_value('court', 'CJM')]));
          }
          await Future<void>.delayed(Duration.zero);
          expect(transport.calls.length, 1);
          expect(store.values.containsKey(_usageName), isTrue);
        },
      );
    }

    test(
      'built-in transport force-closes active HTTP client on Stop',
      () async {
        final client = _HoldingHttpClient();
        await HttpOverrides.runZoned(() async {
          final cancellation = PairviAiCancellation();
          final result = PairviAiClient.propose(
            apiKey: _key,
            instruction: 'court: CJM',
            caseOnly: true,
            cancellation: cancellation,
            store: _Store(),
          );
          final assertion = expectLater(result, throwsA(_cancelled));
          await client.opened.future;
          expect(client.uri!.host, 'generativelanguage.googleapis.com');
          cancellation.cancel();
          await assertion;
          await Future<void>.delayed(Duration.zero);
          expect(client.closeCount, greaterThanOrEqualTo(1));
          expect(client.forced, isTrue);
        }, createHttpClient: (_) => client);
      },
    );
  });
}
