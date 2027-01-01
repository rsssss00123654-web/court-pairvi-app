import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/utils/google_api_key.dart';
import 'package:flutter_test/flutter_test.dart';

const _keyName = 'pairvi_gemini_personal_key_v1';
const _modelName = 'pairvi_gemini_selected_model_v1';
const _usageName = 'pairvi_ai_daily_count_v1';
const _secret = 'opaque.auth.key-with_new-format.123456789';
const _selected = PairviAiModel(
  id: 'gemini-3.8-flash',
  displayName: 'Gemini 3.8 Flash',
);

class _MemoryStore implements PairviAiSettingsStore {
  final values = <String, String>{};
  String? failWrite, failDelete;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (key == failWrite) throw StateError('storage $_secret');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (key == failDelete) throw StateError('storage $_secret');
    values.remove(key);
  }
}

/// Pause one storage boundary so concurrency tests do not depend on timing.
class _PausingStore extends _MemoryStore {
  String? _pauseAt;
  late Completer<void> reached;
  late Completer<void> release;

  void pauseNext(String operation, String key) {
    _pauseAt = '$operation:$key';
    reached = Completer<void>();
    release = Completer<void>();
  }

  Future<void> _pause(String operation, String key) async {
    if (_pauseAt != '$operation:$key') return;
    _pauseAt = null;
    reached.complete();
    await release.future;
  }

  @override
  Future<String?> read(String key) async {
    final value = await super.read(key);
    await _pause('read', key);
    return value;
  }

  @override
  Future<void> write(String key, String value) async {
    await _pause('write', key);
    await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    await _pause('delete', key);
    await super.delete(key);
  }
}

class _Call {
  _Call(
    this.method,
    this.uri,
    this.headers,
    this.body,
    this.timeout,
    this.limit,
  );
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final List<int>? body;
  final Duration timeout;
  final int limit;
}

class _FakeTransport implements PairviAiTransport {
  _FakeTransport(this.responses);
  final List<Object> responses;
  final calls = <_Call>[];

  @override
  Future<PairviAiHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    calls.add(_Call(method, uri, headers, body, timeout, maxResponseBytes));
    if (responses.isEmpty) throw StateError('Unexpected retry');
    final response = responses.removeAt(0);
    if (response is PairviAiHttpResponse) return response;
    throw response;
  }
}

PairviAiHttpResponse _json(Object value, {int status = 200}) =>
    PairviAiHttpResponse(status, utf8.encode(jsonEncode(value)));

Map<String, Object> _model(
  String name, {
  List<String> methods = const ['generateContent'],
  String? display,
}) => {
  'name': name,
  'displayName': display ?? name,
  'supportedGenerationMethods': methods,
};

PairviAiHttpResponse _generation({Object? output, String finish = 'STOP'}) =>
    _json({
      'candidates': [
        {
          'finishReason': finish,
          'content': {
            'parts': [
              {'thought': true, 'text': 'Internal thought is ignored.'},
              {
                'text': jsonEncode(
                  output ?? {'action': 'register', 'query': '', 'cases': []},
                ),
              },
            ],
          },
        },
      ],
    });

Matcher _error(PairviAiErrorCode code) => isA<PairviAiException>()
    .having((e) => e.code, 'safe category', code)
    .having((e) => e.message, 'redacted message', isNot(contains(_secret)))
    .having(
      (e) => e.toString(),
      'redacted exception',
      isNot(contains(_secret)),
    );

Future<_MemoryStore> _configured({
  String model = 'gemini-3.8-flash',
  _MemoryStore? existingStore,
}) async {
  final store = existingStore ?? _MemoryStore();
  await PairviAiSettings.saveKey(_secret, store: store);
  await PairviAiSettings.saveModel(
    model,
    expectedKey: _secret,
    availableModels: [PairviAiModel(id: model, displayName: model)],
    store: store,
  );
  return store;
}

void main() {
  test('daily AI budget defaults to 100 and persists without resetting usage', () async {
    final store = await _configured();
    final day = DateTime.utc(2026, 12, 12);
    expect(await PairviAiSettings.readDailyLimit(store: store), 100);
    for (var i = 0; i < 10; i++) {
      await PairviAiSettings.reserveRequest(store: store, now: day);
    }
    await PairviAiSettings.saveDailyLimit(10, store: store);
    expect(await PairviAiSettings.readDailyLimit(store: store), 10);
    await expectLater(
      PairviAiSettings.reserveRequest(store: store, now: day),
      throwsA(_error(PairviAiErrorCode.localLimit)),
    );
    await PairviAiSettings.saveDailyLimit(500, store: store);
    await PairviAiSettings.reserveRequest(store: store, now: day);
    expect(store.values[_usageName], '2026-12-12:11');
    await expectLater(
      PairviAiSettings.saveDailyLimit(501, store: store),
      throwsA(_error(PairviAiErrorCode.localLimit)),
    );
    expect(await PairviAiSettings.readDailyLimit(store: store), 500);
    await PairviAiSettings.reserveRequest(
      store: store, now: day.add(const Duration(days: 1)),
    );
    expect(store.values[_usageName], '2026-12-13:1');
  });

  test('daily request counter rejects corrupted data and clock rollback', () async {
    final store = _MemoryStore();
    final day = DateTime.utc(2026, 12, 12);
    for (final value in ['broken', '2026-02-30:1', '2026-12-12:no',
      '2026-12-12:-1', '2026-12-13:1']) {
      store.values[_usageName] = value;
      await expectLater(PairviAiSettings.reserveRequest(store: store, now: day),
        throwsA(_error(PairviAiErrorCode.storage)));
      expect(store.values[_usageName], value);
    }
    store.values[_usageName] = '2026-12-11:99';
    await PairviAiSettings.reserveRequest(store: store, now: day);
    expect(store.values[_usageName], '2026-12-12:1');
  });

  test('concurrent requests cannot exceed the daily reservation limit', () async {
    final store = _MemoryStore();
    final day = DateTime.utc(2026, 12, 12);
    await PairviAiSettings.saveDailyLimit(10, store: store);
    final results = await Future.wait(List.generate(20, (_) async {
      try {
        await PairviAiSettings.reserveRequest(store: store, now: day);
        return true;
      } on PairviAiException catch (error) {
        expect(error.code, PairviAiErrorCode.localLimit);
        return false;
      }
    }));
    expect(results.where((result) => result), hasLength(10));
    expect(store.values[_usageName], '2026-12-12:10');
  });

  group('opaque header-safe Google keys', () {
    test(
      'accepts legacy and dotted auth keys without prefix or fixed length',
      () {
        for (final key in [
          'AIzaLegacy_0123456789-abcdefghijklmnop',
          _secret,
          'a.b+c/d=e~!@#%&*()[]{}:;,?',
          'x',
          'x' * GoogleApiKey.maxLength,
        ]) {
          expect(
            GoogleApiKey.valid(key),
            isTrue,
            reason: 'opaque printable value',
          );
          expect(PairviAiSettings.validKey(key), isTrue);
        }
      },
    );

    test('trims exterior copy marks without repairing internal characters', () {
      const copied = '\u200b \t\n$_secret\r\n\uFEFF\u2060';
      expect(GoogleApiKey.normalize(copied), _secret);
      expect(GoogleApiKey.valid(copied), isTrue);
      for (final bad in [
        '',
        '   ',
        'x' * (GoogleApiKey.maxLength + 1),
        'before after',
        'before\tafter',
        'before\nafter',
        'before\r\nafter',
        'before\x00after',
        'before\x7Fafter',
        'before\u200bafter',
        'before\uFEFFafter',
        'beforeहिन्दीafter',
      ]) {
        expect(GoogleApiKey.valid(bad), isFalse);
      }
    });
  });

  group('secure key and model persistence', () {
    test(
      'reads legacy storage unchanged and saves a new key without networking',
      () async {
        final store = _MemoryStore()
          ..values[_keyName] = 'AIzaLegacy_0123456789-abcdefghijklmnop';
        expect(
          await PairviAiSettings.readKey(store: store),
          store.values[_keyName],
        );
        await PairviAiSettings.saveKey(' \n$_secret\u200b', store: store);
        expect(store.values[_keyName], _secret);
        expect(await PairviAiSettings.readModel(store: store), isNull);
        expect(store.values.containsKey(_usageName), isFalse);
      },
    );

    test(
      'invalid replacement preserves the saved key and explicit model',
      () async {
        final store = await _configured();
        await expectLater(
          PairviAiSettings.saveKey('split key', store: store),
          throwsA(_error(PairviAiErrorCode.invalidKeyFormat)),
        );
        expect(await PairviAiSettings.readKey(store: store), _secret);
        expect(await PairviAiSettings.readModel(store: store), _selected.id);
        await PairviAiSettings.saveKey(' \n$_secret ', store: store);
        expect(await PairviAiSettings.readModel(store: store), _selected.id);
      },
    );

    test(
      'changed key clears model before a failing write can leave a mismatch',
      () async {
        final store = await _configured();
        store.failWrite = _keyName;
        await expectLater(
          PairviAiSettings.saveKey('different.auth.key', store: store),
          throwsA(_error(PairviAiErrorCode.storage)),
        );
        expect(await PairviAiSettings.readKey(store: store), _secret);
        expect(await PairviAiSettings.readModel(store: store), isNull);
      },
    );

    test('a failed model clear cannot replace the existing key', () async {
      final store = await _configured();
      store.failDelete = _modelName;
      await expectLater(
        PairviAiSettings.saveKey('different.auth.key', store: store),
        throwsA(_error(PairviAiErrorCode.storage)),
      );
      expect(await PairviAiSettings.readKey(store: store), _secret);
      expect(await PairviAiSettings.readModel(store: store), _selected.id);
    });

    test(
      'only a listed model may be saved and none is silently chosen',
      () async {
        final store = _MemoryStore();
        await PairviAiSettings.saveKey(_secret, store: store);
        expect(await PairviAiSettings.readModel(store: store), isNull);
        await expectLater(
          PairviAiSettings.saveModel(
            'gemini-unknown-pro',
            expectedKey: _secret,
            availableModels: [_selected],
            store: store,
          ),
          throwsA(_error(PairviAiErrorCode.modelNotSelected)),
        );
        await PairviAiSettings.saveModel(
          _selected.id,
          expectedKey: ' \n$_secret ',
          availableModels: [_selected],
          store: store,
        );
        expect(await PairviAiSettings.readModel(store: store), _selected.id);
        store.values[_modelName] = 'https://untrusted.invalid/model';
        expect(await PairviAiSettings.readModel(store: store), isNull);
      },
    );

    test(
      'removing key clears selection but preserves the daily usage count',
      () async {
        final store = await _configured();
        await PairviAiSettings.reserveRequest(store: store);
        final usage = store.values[_usageName];
        await PairviAiSettings.removeKey(store: store);
        expect(await PairviAiSettings.readKey(store: store), isNull);
        expect(await PairviAiSettings.readModel(store: store), isNull);
        expect(store.values[_usageName], usage);
      },
    );
  });

  group('configuration interleaving', () {
    const replacementKey = 'different.opaque.auth.key';

    test('idle configuration queue does not retain a closed async context', () {
      final store = _MemoryStore()..values[_keyName] = _secret;
      for (var context = 0; context < 2; context++) {
        final pending = <void Function()>[];
        Object? failure;
        var completed = false;
        runZonedGuarded(
          () {
            PairviAiSettings.readKey(store: store).then(
              (value) {
                expect(value, _secret);
                completed = true;
              },
              onError: (Object error, StackTrace stack) {
                failure = error;
              },
            );
          },
          (error, stack) => failure = error,
          zoneSpecification: ZoneSpecification(
            scheduleMicrotask: (self, parent, zone, callback) {
              pending.add(() => zone.runGuarded(callback));
            },
          ),
        );
        // Finish only this context's work. Previous contexts are closed and
        // must not be needed for a new, otherwise idle configuration read.
        for (var step = 0; pending.isNotEmpty && step < 100; step++) {
          pending.removeAt(0)();
        }
        expect(failure, isNull);
        expect(completed, isTrue, reason: 'fresh async context $context');
        expect(pending, isEmpty);
      }
    });

    test(
      'a list verified with an old key cannot select a model for a new key',
      () async {
        final store = await _configured();
        await PairviAiSettings.saveKey(replacementKey, store: store);
        await expectLater(
          PairviAiSettings.saveModel(
            _selected.id,
            expectedKey: _secret,
            availableModels: [_selected],
            store: store,
          ),
          throwsA(_error(PairviAiErrorCode.settingsChanged)),
        );
        expect(await PairviAiSettings.readKey(store: store), replacementKey);
        expect(await PairviAiSettings.readModel(store: store), isNull);
      },
    );

    test(
      'key replacement cannot interleave between model key-check and write',
      () async {
        final store = _PausingStore();
        await _configured(existingStore: store);
        store.pauseNext('write', _modelName);
        final selecting = PairviAiSettings.saveModel(
          _selected.id,
          expectedKey: _secret,
          availableModels: [_selected],
          store: store,
        );
        await store.reached.future;
        final replacing = PairviAiSettings.saveKey(
          replacementKey,
          store: store,
        );
        try {
          await Future<void>.delayed(Duration.zero);
          expect(store.values[_keyName], _secret);
        } finally {
          store.release.complete();
        }
        await selecting;
        await replacing;
        expect(await PairviAiSettings.readKey(store: store), replacementKey);
        expect(await PairviAiSettings.readModel(store: store), isNull);
      },
    );

    test('failed key change clears selection and releases queued configuration work', () async {
      final store = _PausingStore();
      await _configured(existingStore: store);
      store.failWrite = _keyName;
      store.pauseNext('write', _keyName);
      final changing = expectLater(
        PairviAiSettings.saveKey(replacementKey, store: store),
        throwsA(_error(PairviAiErrorCode.storage)),
      );
      await store.reached.future;
      final selecting = expectLater(
        PairviAiSettings.saveModel(
          _selected.id,
          expectedKey: replacementKey,
          availableModels: [_selected],
          store: store,
        ),
        throwsA(_error(PairviAiErrorCode.settingsChanged)),
      );
      store.release.complete();
      await changing;
      await selecting;
      expect(await PairviAiSettings.readKey(store: store), _secret);
      expect(await PairviAiSettings.readModel(store: store), isNull);
      store.failWrite = null;
      await PairviAiSettings.saveModel(
        _selected.id,
        expectedKey: _secret,
        availableModels: [_selected],
        store: store,
      );
      expect(await PairviAiSettings.readModel(store: store), _selected.id);
    });

    test('independent key removal prevents a queued stale model from being restored', () async {
      final store = _PausingStore();
      await _configured(existingStore: store);
      store.pauseNext('delete', _keyName);
      final removing = PairviAiSettings.removeKey(store: store);
      await store.reached.future;
      final selecting = expectLater(
        PairviAiSettings.saveModel(
          _selected.id,
          expectedKey: _secret,
          availableModels: [_selected],
          store: store,
        ),
        throwsA(_error(PairviAiErrorCode.missingKey)),
      );
      store.release.complete();
      await removing;
      await selecting;
      expect(await PairviAiSettings.readKey(store: store), isNull);
      expect(await PairviAiSettings.readModel(store: store), isNull);
    });

    test(
      'proposal takes a consistent key/model snapshot before queued changes',
      () async {
        final store = _PausingStore();
        await _configured(existingStore: store, model: 'gemini-chosen-flash');
        final transport = _FakeTransport([_generation()]);
        store.pauseNext('read', _keyName);
        final proposing = PairviAiClient.propose(
          apiKey: _secret,
          instruction: 'Open register.',
          caseOnly: false,
          store: store,
          transport: transport,
        );
        await store.reached.future;
        final replacing = PairviAiSettings.saveKey(
          replacementKey,
          store: store,
        );
        try {
          await Future<void>.delayed(Duration.zero);
          expect(store.values[_keyName], _secret);
          expect(store.values[_modelName], 'gemini-chosen-flash');
        } finally {
          store.release.complete();
        }
        expect((await proposing).action, PairviAiAction.register);
        await replacing;
        expect(transport.calls.single.headers['x-goog-api-key'], _secret);
        expect(
          transport.calls.single.uri.path,
          '/v1beta/models/gemini-chosen-flash:generateContent',
        );
        expect(await PairviAiSettings.readKey(store: store), replacementKey);
        expect(await PairviAiSettings.readModel(store: store), isNull);
      },
    );

    test('stale callers cannot combine their key with the saved model of another key', () async {
      final store = await _configured();
      await PairviAiSettings.saveKey(replacementKey, store: store);
      await PairviAiSettings.saveModel(
        _selected.id,
        expectedKey: replacementKey,
        availableModels: [_selected],
        store: store,
      );
      final transport = _FakeTransport([]);
      await expectLater(
        PairviAiClient.propose(
          apiKey: _secret,
          instruction: 'Open register.',
          caseOnly: false,
          store: store,
          transport: transport,
        ),
        throwsA(_error(PairviAiErrorCode.settingsChanged)),
      );
      await expectLater(
        PairviAiClient.testConnection(
          _secret,
          store: store,
          transport: transport,
        ),
        throwsA(_error(PairviAiErrorCode.settingsChanged)),
      );
      expect(transport.calls, isEmpty);
      expect(store.values.containsKey(_usageName), isFalse);
      final snapshot = await PairviAiSettings.readSelection(
        expectedKey: replacementKey,
        store: store,
      );
      expect(snapshot.apiKey, replacementKey);
      expect(snapshot.model, _selected.id);
      expect(snapshot.toString(), isNot(contains(replacementKey)));
    });
  });

  group('available model discovery', () {
    test('filters methods and specialized models, deduplicates, and bounds pagination', () async {
      const token = 'https://untrusted.invalid/path?key=not-a-url-to-fetch';
      final transport = _FakeTransport([
        _json({
          'models': [
            _model('models/gemini-3.8-flash'),
            _model('models/gemini-3.8-pro'),
            _model('models/gemini-embedding-001', methods: ['embedContent']),
            _model('models/gemini-2.5-flash-preview-tts'),
            _model('models/gemini-2.5-flash-image'),
            _model('models/gemini-2.5-flash-native-audio-preview'),
            _model('models/gemini-3.1-flash-live-preview'),
            _model('models/gemini-decision-1'),
            _model('models/imagen-4.0-generate-001'),
            _model('https://untrusted.invalid/gemini-pro'),
            _model('models/gemini-../private'),
            _model('models/gemini-$_secret'),
            _model('models/gemini-no-content', methods: ['countTokens']),
          ],
          'nextPageToken': token,
        }),
        _json({
          'models': [
            _model('models/gemini-3.8-flash'),
            _model(
              'models/gemini-2.5-flash',
              display: 'provider echoed $_secret',
            ),
          ],
        }),
      ]);
      final models = await PairviAiClient.listModels(
        ' \n$_secret ',
        transport: transport,
      );
      expect(models.map((m) => m.id), [
        'gemini-2.5-flash',
        'gemini-3.8-flash',
        'gemini-3.8-pro',
      ]);
      expect(models.first.displayName, 'gemini-2.5-flash');
      expect(PairviAiClient.preferredModel(models), 'gemini-3.8-flash');
      expect(transport.calls, hasLength(2));
      for (final call in transport.calls) {
        expect(call.method, 'GET');
        expect(call.uri.scheme, 'https');
        expect(call.uri.host, 'generativelanguage.googleapis.com');
        expect(call.uri.path, '/v1beta/models');
        expect(call.uri.toString(), isNot(contains(_secret)));
        expect(call.uri.queryParameters['pageSize'], '100');
        expect(call.headers, {'x-goog-api-key': _secret});
        expect(call.body, isNull);
        expect(call.limit, 256000);
        expect(call.timeout <= const Duration(seconds: 20), isTrue);
      }
      expect(transport.calls.last.uri.queryParameters['pageToken'], token);
    });

    test('does not replace absent preferred flash with another model', () {
      expect(
        PairviAiClient.preferredModel(const [
          PairviAiModel(id: 'gemini-3.8-pro', displayName: 'Pro'),
        ]),
        isNull,
      );
    });

    test(
      'stops repeated page tokens without returning a misleading partial list',
      () async {
        final transport = _FakeTransport([
          _json({'models': [], 'nextPageToken': 'same'}),
          _json({'models': [], 'nextPageToken': 'same'}),
        ]);
        await expectLater(
          PairviAiClient.listModels(_secret, transport: transport),
          throwsA(_error(PairviAiErrorCode.invalidResponse)),
        );
        expect(transport.calls, hasLength(2));
      },
    );

    test(
      'stops after five pages without following arbitrary provider URLs',
      () async {
        final transport = _FakeTransport([
          for (var page = 0; page < 5; page++)
            _json({'models': [], 'nextPageToken': 'page-$page'}),
        ]);
        await expectLater(
          PairviAiClient.listModels(_secret, transport: transport),
          throwsA(_error(PairviAiErrorCode.invalidResponse)),
        );
        expect(transport.calls, hasLength(5));
      },
    );

    test('rejects oversized, malformed, and unbounded model pages', () async {
      for (final response in [
        PairviAiHttpResponse(200, List<int>.filled(256001, 32)),
        PairviAiHttpResponse(200, utf8.encode('malformed $_secret')),
        _json({'models': List.filled(101, _model('models/gemini-3.8-flash'))}),
        _json({'models': [], 'nextPageToken': 'x' * 2049}),
        _json({'models': [], 'nextPageToken': 'bad\ntoken'}),
      ]) {
        final transport = _FakeTransport([response]);
        await expectLater(
          PairviAiClient.listModels(_secret, transport: transport),
          throwsA(_error(PairviAiErrorCode.invalidResponse)),
        );
        expect(transport.calls, hasLength(1));
      }
    });
  });

  group('safe provider errors without retry', () {
    test(
      'keeps key, restrictions, quota, model, timeout, and service distinct',
      () async {
        for (final item in [
          (400, 'API_KEY_INVALID', PairviAiErrorCode.invalidKey),
          (401, '', PairviAiErrorCode.invalidKey),
          (403, 'API_KEY_REVOKED', PairviAiErrorCode.invalidKey),
          (403, 'API_KEY_ANDROID_APP_BLOCKED', PairviAiErrorCode.keyRestricted),
          (402, '', PairviAiErrorCode.projectPrerequisite),
          (400, 'FAILED_PRECONDITION', PairviAiErrorCode.projectPrerequisite),
          (400, 'failed_precondition', PairviAiErrorCode.projectPrerequisite),
          (
            400,
            'UNRELATED_PRECONDITION_TEXT',
            PairviAiErrorCode.requestRejected,
          ),
          (429, '', PairviAiErrorCode.quotaExceeded),
          (404, '', PairviAiErrorCode.modelUnavailable),
          (400, 'INVALID_ARGUMENT', PairviAiErrorCode.requestRejected),
          (408, '', PairviAiErrorCode.timeout),
          (504, '', PairviAiErrorCode.timeout),
          (500, '', PairviAiErrorCode.serviceUnavailable),
          (503, '', PairviAiErrorCode.serviceUnavailable),
          (302, '', PairviAiErrorCode.serviceUnavailable),
        ]) {
          final transport = _FakeTransport([
            _json({
              'error': {
                'message': 'raw server echoed $_secret',
                'details': [
                  {'reason': item.$2, 'metadata': _secret},
                ],
              },
            }, status: item.$1),
          ]);
          await expectLater(
            PairviAiClient.listModels(_secret, transport: transport),
            throwsA(_error(item.$3)),
          );
          expect(transport.calls, hasLength(1));
        }
      },
    );

    test(
      'recognizes legacy invalid-key response without exposing its message',
      () async {
        final transport = _FakeTransport([
          _json({
            'error': {'message': 'API key not valid. Key: $_secret'},
          }, status: 400),
        ]);
        await expectLater(
          PairviAiClient.listModels(_secret, transport: transport),
          throwsA(_error(PairviAiErrorCode.invalidKey)),
        );
      },
    );

    test(
      'redacts transport exceptions and separates timeouts from networking',
      () async {
        for (final item in [
          (TimeoutException(_secret), PairviAiErrorCode.timeout),
          (const SocketException(_secret), PairviAiErrorCode.network),
          (const HandshakeException(_secret), PairviAiErrorCode.network),
          (HttpException(_secret), PairviAiErrorCode.network),
        ]) {
          final transport = _FakeTransport([item.$1]);
          await expectLater(
            PairviAiClient.listModels(_secret, transport: transport),
            throwsA(_error(item.$2)),
          );
          expect(transport.calls, hasLength(1));
        }
      },
    );
  });

  group('generation and actual schema verification', () {
    test(
      'proposal uses saved model and key header with original request schema',
      () async {
        final store = await _configured(model: 'gemini-user-chosen-flash');
        final transport = _FakeTransport([_generation()]);
        final result = await PairviAiClient.propose(
          apiKey: _secret,
          instruction: 'Open register.',
          caseOnly: false,
          store: store,
          transport: transport,
        );
        expect(result.action, PairviAiAction.register);
        final call = transport.calls.single;
        expect(call.method, 'POST');
        expect(
          call.uri.path,
          '/v1beta/models/gemini-user-chosen-flash:generateContent',
        );
        expect(call.uri.query, isEmpty);
        expect(call.headers, {'x-goog-api-key': _secret});
        expect(utf8.decode(call.body!), isNot(contains(_secret)));
        final body = jsonDecode(utf8.decode(call.body!)) as Map;
        expect(
          (body['generationConfig'] as Map)['responseJsonSchema'],
          PairviAiClient.responseSchema,
        );
        expect(store.values[_usageName], endsWith(':1'));
      },
    );

    test(
      'missing model does not call a hard-coded default or consume quota',
      () async {
        final store = _MemoryStore()..values[_keyName] = _secret;
        final transport = _FakeTransport([]);
        await expectLater(
          PairviAiClient.propose(
            apiKey: _secret,
            instruction: 'Open register.',
            caseOnly: false,
            store: store,
            transport: transport,
          ),
          throwsA(_error(PairviAiErrorCode.modelNotSelected)),
        );
        expect(transport.calls, isEmpty);
        expect(store.values.containsKey(_usageName), isFalse);
      },
    );

    test(
      'invalid key or model fails before any request or quota reservation',
      () async {
        final store = _MemoryStore();
        final transport = _FakeTransport([]);
        await expectLater(
          PairviAiClient.testConnection(
            'bad\nkey',
            model: _selected.id,
            store: store,
            transport: transport,
          ),
          throwsA(_error(PairviAiErrorCode.invalidKeyFormat)),
        );
        await expectLater(
          PairviAiClient.testConnection(
            _secret,
            model: 'https://untrusted.invalid/steal',
            store: store,
            transport: transport,
          ),
          throwsA(_error(PairviAiErrorCode.modelNotSelected)),
        );
        expect(transport.calls, isEmpty);
        expect(store.values, isEmpty);
      },
    );

    test('test sends a small non-sensitive prompt with actual schema, but never saves', () async {
      final store = _MemoryStore();
      final transport = _FakeTransport([_generation()]);
      await PairviAiClient.testConnection(
        _secret,
        model: 'gemini-user-chosen-flash',
        store: store,
        transport: transport,
      );
      final call = transport.calls.single;
      final body = jsonDecode(utf8.decode(call.body!)) as Map;
      final config = body['generationConfig'] as Map;
      expect(config['responseJsonSchema'], PairviAiClient.responseSchema);
      expect(config['responseMimeType'], 'application/json');
      expect(
        config,
        PairviAiClient.requestBody(
          'Open register.',
          caseOnly: false,
        )['generationConfig'],
      );
      expect(body['contents'], [
        {
          'role': 'user',
          'parts': [
            {'text': 'Open register.'},
          ],
        },
      ]);
      expect(body.containsKey('tools'), isFalse);
      expect(utf8.decode(call.body!), isNot(contains('inlineData')));
      expect(
        call.uri.path,
        '/v1beta/models/gemini-user-chosen-flash:generateContent',
      );
      expect(store.values.containsKey(_modelName), isFalse);
      expect(store.values.containsKey(_keyName), isFalse);
      expect(store.values[_usageName], endsWith(':1'));
    });

    test(
      'list success or malformed/blocked/wrong output cannot pass the test',
      () async {
        for (final response in [
          _json({
            'models': [_model('models/gemini-3.8-flash')],
          }),
          _generation(output: {'action': 'register', 'cases': []}),
          _generation(output: {'action': 'today', 'query': '', 'cases': []}),
          _generation(
            output: {'action': 'register', 'query': 'extra', 'cases': []},
          ),
          _generation(
            output: {
              'action': 'register',
              'query': '',
              'cases': [{}],
            },
          ),
          _generation(finish: 'MAX_TOKENS'),
          _json({
            'promptFeedback': {'blockReason': 'SAFETY'},
          }),
        ]) {
          final transport = _FakeTransport([response]);
          await expectLater(
            PairviAiClient.testConnection(
              _secret,
              model: _selected.id,
              store: _MemoryStore(),
              transport: transport,
            ),
            throwsA(_error(PairviAiErrorCode.invalidResponse)),
          );
          expect(transport.calls, hasLength(1));
        }
      },
    );

    test('404 generation never retries or silently switches models', () async {
      final store = await _configured(model: 'gemini-user-chosen-flash');
      final transport = _FakeTransport([
        _json({
          'error': {'message': _secret},
        }, status: 404),
      ]);
      await expectLater(
        PairviAiClient.propose(
          apiKey: _secret,
          instruction: 'Open register.',
          caseOnly: false,
          store: store,
          transport: transport,
        ),
        throwsA(_error(PairviAiErrorCode.modelUnavailable)),
      );
      expect(transport.calls, hasLength(1));
      expect(
        await PairviAiSettings.readModel(store: store),
        'gemini-user-chosen-flash',
      );
      expect(store.values[_usageName], endsWith(':1'));
    });

    test(
      'tests and proposals share the existing ten-request local limit',
      () async {
        final store = await _configured();
        final transport = _FakeTransport([
          for (var i = 0; i < PairviAiSettings.maxRequestsPerDay; i++)
            _generation(),
        ]);
        for (var i = 0; i < PairviAiSettings.maxRequestsPerDay; i++) {
          if (i.isEven) {
            await PairviAiClient.testConnection(
              _secret,
              store: store,
              transport: transport,
            );
          } else {
            await PairviAiClient.propose(
              apiKey: _secret,
              instruction: 'Open register.',
              caseOnly: false,
              store: store,
              transport: transport,
            );
          }
        }
        await expectLater(
          PairviAiClient.testConnection(
            _secret,
            store: store,
            transport: transport,
          ),
          throwsA(_error(PairviAiErrorCode.localLimit)),
        );
        expect(transport.calls, hasLength(PairviAiSettings.maxRequestsPerDay));
        expect(store.values[_usageName], endsWith(':${PairviAiSettings.maxRequestsPerDay}'));
      },
    );
  });
}
