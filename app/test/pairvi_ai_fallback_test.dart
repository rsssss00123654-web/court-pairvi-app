import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fallback.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _Transport implements PairviAiTransport {
  _Transport(this.reply);
  final Future<PairviAiHttpResponse> Function() reply;
  final reached = Completer<void>();
  Uri? endpoint;
  Map<String, dynamic>? payload;
  Map<String, String>? sentHeaders;
  @override
  Future<PairviAiHttpResponse> send({
    required String method, required Uri uri,
    required Map<String, String> headers, List<int>? body,
    required Duration timeout, required int maxResponseBytes,
  }) async {
    endpoint = uri;
    sentHeaders = headers;
    payload = jsonDecode(utf8.decode(body!)) as Map<String, dynamic>;
    reached.complete();
    return reply();
  }
}

const _synthetic = 'test-only-fallback-value';
const _instruction = 'मुकदमा संख्या 123/2026';
PairviAiHttpResponse _reply({String reason = 'stop', int status = 200,
    String evidence = '123/2026'}) => PairviAiHttpResponse(status,
  utf8.encode(jsonEncode({
    'choices': [{
      'finish_reason': reason,
      'message': {'content': jsonEncode({
        'action': 'caseDraft', 'query': '',
        'cases': [{'fields': [{
          'key': 'case_no', 'value': '123/2026',
          'evidence': evidence, 'page': 0,
        }], 'people': []}],
      })},
    }],
  })));

Matcher _error(PairviAiErrorCode code) =>
    isA<PairviAiException>().having((e) => e.code, 'code', code);

Future<PairviAiPlan> _propose(_Store store, _Transport transport, {
  PairviFallbackProvider provider = PairviFallbackProvider.groq,
  PairviAiCancellation? token,
}) => PairviFallbackClient.propose(
  provider: provider, apiKey: _synthetic, instruction: _instruction,
  caseOnly: true, store: store, transport: transport, cancellation: token,
);

void main() {
  test('independent key slots preserve existing Gemini configuration', () async {
    final store = _Store();
    store.values['pairvi_gemini_personal_key_v1'] = 'existing';
    await PairviFallbackSettings.save(PairviFallbackProvider.groq, _synthetic, store: store);
    await PairviFallbackSettings.save(PairviFallbackProvider.openRouter, 'test-other-fallback-value', store: store);
    await PairviFallbackSettings.remove(PairviFallbackProvider.groq, store: store);
    expect(await PairviFallbackSettings.read(PairviFallbackProvider.groq, store: store), isNull);
    expect(await PairviFallbackSettings.read(PairviFallbackProvider.openRouter, store: store), 'test-other-fallback-value');
    expect(store.values['pairvi_gemini_personal_key_v1'], 'existing');
    expect(PairviFallbackSettings.validKey('invalid key with space'), isFalse);
  });

  test('only eligible provider errors allow fallback', () {
    for (final code in [PairviAiErrorCode.quotaExceeded, PairviAiErrorCode.timeout,
      PairviAiErrorCode.serviceUnavailable, PairviAiErrorCode.missingKey]) {
      expect(PairviFallbackSettings.eligible(code), isTrue);
    }
    for (final code in [PairviAiErrorCode.cancelled, PairviAiErrorCode.invalidResponse,
      PairviAiErrorCode.requestRejected, PairviAiErrorCode.localLimit,
      PairviAiErrorCode.storage, PairviAiErrorCode.settingsChanged]) {
      expect(PairviFallbackSettings.eligible(code), isFalse);
    }
  });

  test('text payload uses free model and preserves evidence schema', () {
    final body = PairviFallbackClient.requestBody(PairviFallbackProvider.groq,
      _instruction, caseOnly: true);
    expect(body['model'], 'openai/gpt-oss-120b');
    expect(body['response_format'], {'type': 'json_object'});
    expect((body['messages'] as List).last['content'], _instruction);
  });

  test('photos only on compatible provider; PDF never forwarded', () {
    final photo = PairviAiAttachment(name: 'synthetic.png', bytes: Uint8List(3),
      mimeType: 'image/png', pages: 1);
    final pdf = PairviAiAttachment(name: 'synthetic.pdf', bytes: Uint8List(5),
      mimeType: 'application/pdf', pages: 1);
    expect(PairviFallbackProvider.groq.supports([photo]), isFalse);
    for (final p in PairviFallbackProvider.values) {
      expect(p.supports([pdf]), isFalse);
      expect(() => PairviFallbackClient.requestBody(p, _instruction,
        caseOnly: true, attachments: [pdf]), throwsA(_error(PairviAiErrorCode.requestRejected)));
    }
    final body = PairviFallbackClient.requestBody(PairviFallbackProvider.openRouter,
      _instruction, caseOnly: true, attachments: [photo]);
    expect(body['model'], 'openrouter/free');
    expect(body['provider'], containsPair('zdr', true));
    expect(body['provider'], containsPair('data_collection', 'deny'));
    expect((body['messages'] as List).last['content'], contains(
      containsPair('type', 'image_url')));
  });

  test('valid response uses shared decoder and shared daily quota', () async {
    final store = _Store();
    await PairviFallbackSettings.save(PairviFallbackProvider.groq, _synthetic, store: store);
    final transport = _Transport(() async => _reply());
    final plan = await _propose(store, transport);
    expect(plan.cases.single.value('case_no'), '123/2026');
    expect(transport.endpoint!.host, 'api.groq.com');
    expect(transport.sentHeaders!['Authorization'], 'Bearer $_synthetic');
    expect(store.values['pairvi_ai_daily_count_v1'], endsWith(':1'));
  });

  test('quota failure and blocked responses are distinguished', () async {
    final store = _Store();
    await PairviFallbackSettings.save(PairviFallbackProvider.groq, _synthetic, store: store);
    await expectLater(_propose(store, _Transport(() async => _reply(status: 429))),
      throwsA(_error(PairviAiErrorCode.quotaExceeded)));
    await expectLater(_propose(store, _Transport(() async => _reply(reason: 'content_filter'))),
      throwsA(_error(PairviAiErrorCode.invalidResponse)));
  });

  test('cancellation interrupts pending transport and cannot trigger fallback', () async {
    final store = _Store();
    await PairviFallbackSettings.save(PairviFallbackProvider.groq, _synthetic, store: store);
    final pending = Completer<PairviAiHttpResponse>();
    final transport = _Transport(() => pending.future);
    final token = PairviAiCancellation();
    final future = _propose(store, transport, token: token);
    final assertion = expectLater(future, throwsA(_error(PairviAiErrorCode.cancelled)));
    await transport.reached.future;
    token.cancel();
    await assertion;
    pending.complete(_reply());
  });
}
