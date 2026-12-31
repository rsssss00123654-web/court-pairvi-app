import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fallback.dart';
import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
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

List<dynamic> _actionEnum(Map schema) =>
    ((schema['properties'] as Map)['action'] as Map)['enum'] as List;

Map _compatibleSchema(Map body) {
  final content = (body['messages'] as List).first['content'] as String;
  const marker = '\nJSON schema: ';
  final offset = content.lastIndexOf(marker);
  expect(offset, greaterThanOrEqualTo(0));
  return jsonDecode(content.substring(offset + marker.length)) as Map;
}

void main() {
  test('existing fallback routes resolve through verified gateway providers', () {
    final registry = UniversalAiProviderRegistry();
    expect(PairviFallbackProvider.groq.endpointFor(), registry['groq']!.endpoint(''));
    expect(PairviFallbackProvider.openRouter.endpointFor(), registry['openrouter']!.endpoint(''));
    const account = '0123456789abcdef0123456789abcdef';
    expect(PairviFallbackProvider.cloudflare.endpointFor(accountId: account),
      registry['cloudflare_workers_ai']!.endpoint('', accountId: account));
    expect(() => PairviFallbackProvider.cloudflare.endpointFor(accountId: 'invalid'),
      throwsA(isA<PairviAiException>()));
  });
  test('draft-only schema matches decoder restrictions for every receiving form', () {
    final photo = PairviAiAttachment(name: 'synthetic.png', bytes: Uint8List(3),
      mimeType: 'image/png', pages: 1);
    for (final body in [
      PairviAiClient.requestBody(_instruction, caseOnly: true),
      PairviAiClient.requestBody(_instruction, caseOnly: false,
        attachments: [photo]),
      for (final form in PairviAiForm.values)
        if (form != PairviAiForm.caseDraft)
          PairviAiClient.requestBody(_instruction, caseOnly: false, form: form),
    ]) {
      final schema = (body['generationConfig'] as Map)['responseJsonSchema'] as Map;
      expect(_actionEnum(schema), ['caseDraft']);
      final prompt = ((body['systemInstruction'] as Map)['parts'] as List).first['text'] as String;
      final allowedLine = prompt.split('\n').singleWhere((line) => line.startsWith('Allowed actions: '));
      final allowed = jsonDecode(allowedLine.substring('Allowed actions: '.length, allowedLine.length - 1)) as Map;
      expect(allowed.keys, ['caseDraft']);
    }
    final navigation = PairviAiClient.requestBody('Open register.', caseOnly: false);
    expect(_actionEnum((navigation['generationConfig'] as Map)['responseJsonSchema'] as Map),
      containsAll(['caseDraft', 'register', 'search']));
  });

  test('compatible providers advertise exactly the permitted actions', () {
    for (final provider in PairviFallbackProvider.values) {
      final custom = provider.isCustom ? const PairviCustomAiConfig(
        name: 'Test provider', baseUrl: 'https://api.example.com/v1',
        apiKey: _synthetic, model: 'test/model') : null;
      final body = PairviFallbackClient.requestBody(provider,
        _instruction, caseOnly: true, custom: custom);
      expect(_actionEnum(_compatibleSchema(body)), ['caseDraft']);
      final navigation = PairviFallbackClient.requestBody(provider,
        'Open register.', caseOnly: false, custom: custom);
      expect(_actionEnum(_compatibleSchema(navigation)), containsAll(['caseDraft', 'register', 'search']));
    }
  });

  test('Cloudflare accepts synthetic draft and rejects navigation in a case form', () async {
    final store = _Store();
    await PairviFallbackSettings.save(PairviFallbackProvider.cloudflare,
      _synthetic, accountId: '0123456789abcdef0123456789abcdef', store: store);
    final transport = _Transport(() async => _reply());
    final plan = await _propose(store, transport, provider: PairviFallbackProvider.cloudflare);
    expect(plan.action, PairviAiAction.caseDraft);
    expect(plan.cases.single.value('case_no'), '123/2026');
    expect(_actionEnum(_compatibleSchema(transport.payload!)), ['caseDraft']);
    final unexpectedAction = _Transport(() async => PairviAiHttpResponse(200,
      utf8.encode(jsonEncode({'choices': [{
        'finish_reason': 'stop',
        'message': {'content': jsonEncode({'action': 'search', 'query': '123/2026', 'cases': []})},
      }]}))));
    await expectLater(_propose(store, unexpectedAction, provider: PairviFallbackProvider.cloudflare),
      throwsA(_error(PairviAiErrorCode.invalidResponse)));
    expect(store.values['pairvi_ai_daily_count_v1'], endsWith(':2'));
  });

  test('custom provider verifies a valid draft with native JSON disabled', () async {
    final store = _Store();
    const provider = PairviFallbackProvider.custom2;
    const config = PairviCustomAiConfig(name: 'Synthetic custom AI',
      baseUrl: 'https://api.example.com/v1', apiKey: _synthetic,
      model: 'test/model');
    await PairviFallbackSettings.saveCustom(provider, config, store: store);
    final transport = _Transport(() async => _reply());
    final plan = await PairviFallbackClient.propose(provider: provider,
      apiKey: config.apiKey, expectedCustom: config, instruction: _instruction,
      caseOnly: true, store: store, transport: transport);
    expect(plan.action, PairviAiAction.caseDraft);
    expect(plan.cases.single.value('case_no'), '123/2026');
    expect(transport.payload!.containsKey('response_format'), isFalse);
    expect(_actionEnum(_compatibleSchema(transport.payload!)), ['caseDraft']);
  });

  test('OpenRouter custom free model persists independently and routes requests', () async {
    final store = _Store();
    const model = 'nvidia/example-vision:free';
    expect(await PairviFallbackSettings.readOpenRouterModel(store: store), 'openrouter/free');
    await PairviFallbackSettings.save(PairviFallbackProvider.openRouter, _synthetic, store: store);
    await PairviFallbackSettings.saveOpenRouterModel(model, store: store);
    final transport = _Transport(() async => _reply());
    await _propose(store, transport, provider: PairviFallbackProvider.openRouter);
    expect(transport.payload!['model'], model);
    expect(transport.payload!['provider'], containsPair('zdr', true));
    expect(await PairviFallbackSettings.read(PairviFallbackProvider.openRouter, store: store), _synthetic);
    await expectLater(PairviFallbackSettings.saveOpenRouterModel('nvidia/example-vision', store: store),
      throwsA(_error(PairviAiErrorCode.modelNotSelected)));
    expect(await PairviFallbackSettings.readOpenRouterModel(store: store), model);
    await PairviFallbackSettings.saveOpenRouterModel('openrouter/free', store: store);
    expect(await PairviFallbackSettings.readOpenRouterModel(store: store), 'openrouter/free');
  });

  test('custom OpenRouter model preserves photo and free routing restrictions', () {
    final photo = PairviAiAttachment(name: 'synthetic.png', bytes: Uint8List(3),
      mimeType: 'image/png', pages: 1);
    final body = PairviFallbackClient.requestBody(PairviFallbackProvider.openRouter,
      _instruction, caseOnly: true, attachments: [photo],
      openRouterModel: 'nvidia/example-vision:free');
    expect(body['model'], 'nvidia/example-vision:free');
    expect(body['provider'], containsPair('data_collection', 'deny'));
    expect((body['messages'] as List).last['content'], contains(containsPair('type', 'image_url')));
  });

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

  test('Groq selects vision for photos and OpenRouter keeps free routing', () {
    final photo = PairviAiAttachment(name: 'synthetic.png', bytes: Uint8List(3),
      mimeType: 'image/png', pages: 1);
    expect(PairviFallbackProvider.groq.supports([photo]), isTrue);
    final groq = PairviFallbackClient.requestBody(PairviFallbackProvider.groq,
      _instruction, caseOnly: true, attachments: [photo]);
    expect(groq['model'], PairviFallbackProvider.groqVisionModel);
    expect(groq['response_format'], {'type': 'json_object'});
    expect((groq['messages'] as List).last['content'], contains(
      containsPair('type', 'image_url')));
    final body = PairviFallbackClient.requestBody(PairviFallbackProvider.openRouter,
      _instruction, caseOnly: true, attachments: [photo]);
    expect(body['model'], 'openrouter/free');
    expect(body['provider'], containsPair('zdr', true));
    expect(body['provider'], containsPair('data_collection', 'deny'));
    expect((body['messages'] as List).last['content'], contains(
      containsPair('type', 'image_url')));
  });

  test('Groq PDF preparation preserves every page and original order', () async {
    final photo = PairviAiAttachment(name: 'first.png',
      bytes: Uint8List.fromList([1]), mimeType: 'image/png', pages: 1);
    final pdf = PairviAiAttachment(name: 'synthetic.pdf',
      bytes: Uint8List.fromList([37, 80, 68, 70, 45]),
      mimeType: 'application/pdf', pages: 2);
    expect(PairviFallbackProvider.groq.supports([photo, pdf]), isTrue);
    expect(PairviFallbackProvider.openRouter.supports([pdf]), isFalse);
    for (final p in PairviFallbackProvider.values) {
      expect(() => PairviFallbackClient.requestBody(p, _instruction,
        caseOnly: true, attachments: [pdf]), throwsA(_error(PairviAiErrorCode.requestRejected)));
    }
    final prepared = await PairviFallbackClient.prepareAttachments(
      PairviFallbackProvider.groq, [photo, pdf],
      rasterizePdf: (source, _) async {
        expect(source, same(pdf));
        return [Uint8List.fromList([2]), Uint8List.fromList([3])];
      },
    );
    expect(prepared.map((p) => p.bytes.single), [1, 2, 3]);
    expect(prepared.every((p) => p.mimeType == 'image/png' && p.pages == 1), isTrue);
    final body = PairviFallbackClient.requestBody(PairviFallbackProvider.groq,
      _instruction, caseOnly: true, attachments: prepared);
    final parts = (body['messages'] as List).last['content'] as List;
    expect(parts.where((p) => p['type'] == 'image_url').map((p) => p['image_url']['url']),
      ['data:image/png;base64,AQ==', 'data:image/png;base64,Ag==', 'data:image/png;base64,Aw==']);
    expect(jsonEncode(body), isNot(contains(base64Encode(pdf.bytes))));
    await expectLater(PairviFallbackClient.prepareAttachments(
      PairviFallbackProvider.groq, [photo, pdf],
      rasterizePdf: (_, _) async => [Uint8List.fromList([2])]),
      throwsA(_error(PairviAiErrorCode.requestRejected)));
  });

  test('Groq rejects more than three pages before rendering or upload', () async {
    final pdf = PairviAiAttachment(name: 'four.pdf', bytes: Uint8List(5),
      mimeType: 'application/pdf', pages: 4);
    expect(PairviFallbackProvider.groq.supports([pdf]), isFalse);
    var rendered = false;
    await expectLater(PairviFallbackClient.prepareAttachments(
      PairviFallbackProvider.groq, [pdf], rasterizePdf: (_, _) async {
        rendered = true;
        return [];
      }), throwsA(_error(PairviAiErrorCode.requestRejected)));
    expect(rendered, isFalse);
    final store = _Store();
    final transport = _Transport(() async => _reply());
    await expectLater(PairviFallbackClient.propose(provider: PairviFallbackProvider.groq,
      apiKey: _synthetic, instruction: _instruction, caseOnly: true,
      attachments: [pdf], store: store, transport: transport),
      throwsA(_error(PairviAiErrorCode.requestRejected)));
    expect(transport.endpoint, isNull);
    expect(store.values.containsKey('pairvi_ai_daily_count_v1'), isFalse);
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
