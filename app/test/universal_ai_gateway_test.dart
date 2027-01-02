import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:court_pairvi_register/services/universal_ai_catalog.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter_test/flutter_test.dart';

class _Transport implements UniversalAiTransport {
  _Transport(this.status, this.reply, {this.retryAfter, this.quota});
  final int status;
  final Object reply;
  final String? retryAfter;
  final UniversalAiQuotaSnapshot? quota;
  int calls = 0;
  Uri? endpoint;
  String? method;
  Map<String, String>? headers;
  Map? body;
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    this.endpoint = endpoint;
    calls++;
    this.method = method;
    this.headers = headers;
    this.body = body.isEmpty ? null : jsonDecode(utf8.decode(body)) as Map;
    return UniversalAiHttpResponse(status, utf8.encode(jsonEncode(reply)),
      retryAfter: retryAfter, quota: quota);
  }
}

class _Vault implements UniversalAiVaultStore, SecureValueStore {
  final values = <String, String>{};
  bool failWrites = false;
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async {
    if (failWrites) throw StateError('simulated storage failure');
    values[name] = value;
  }
  @override
  Future<void> delete(String name) async => values.remove(name);
}

class _CancelableTransport implements UniversalAiCancelableTransport {
  bool aborted = false;
  final started = Completer<void>();
  final pending = Completer<UniversalAiHttpResponse>();
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) => pending.future;
  @override
  Future<UniversalAiHttpResponse> sendCancelable({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes,
      required UniversalAiRunCancellation cancellation}) {
    started.complete();
    cancellation.onCancel(() {
      aborted = true;
      if (!pending.isCompleted) pending.completeError(const UniversalAiException('cancelled', null));
    });
    return pending.future;
  }
}

class _OfflineTransport implements UniversalAiTransport {
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    throw const SocketException('synthetic offline');
  }
}

class _SequenceTransport implements UniversalAiTransport {
  _SequenceTransport(this.responses);
  final List<UniversalAiHttpResponse> responses;
  int calls = 0;
  final endpoints = <Uri>[];
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    endpoints.add(endpoint);
    return responses[calls++];
  }
}

void main() {
  test('direct image and PDF payloads preserve source order across supported protocols', () {
    final request = UniversalAiRequest(model: 'vision', instruction: 'Extract facts', prompt: 'Read',
      documents: [
        UniversalAiDocument(mimeType: 'image/png', bytes: [1, 2, 3], pages: 1),
        UniversalAiDocument(mimeType: 'application/pdf', bytes: [4, 5], pages: 2),
      ]);
    const adapter = UniversalAiProtocolAdapter();
    final openai = adapter.encode(UniversalAiProtocol.openAiChatCompletions, request);
    final openaiParts = ((openai['messages'] as List).last as Map)['content'] as List;
    expect(jsonEncode(openaiParts), contains('data:image/png;base64,AQID'));
    expect(jsonEncode(openaiParts), contains('data:application/pdf;base64,BAU='));
    expect(jsonEncode(openaiParts), contains('pages 2 through 3'));
    final gemini = adapter.encode(UniversalAiProtocol.geminiGenerateContent, request);
    expect(jsonEncode(gemini['contents']), contains('inlineData'));
    expect(jsonEncode(gemini['contents']), contains('application/pdf'));
    final anthropic = adapter.encode(UniversalAiProtocol.anthropicMessages, request);
    expect(jsonEncode(anthropic['messages']), contains('media_type'));
    expect(jsonEncode(anthropic['messages']), contains('document'));
    expect(() => adapter.encode(UniversalAiProtocol.cohereChat, request), throwsFormatException);
  });

  test('unverified provider cannot receive document bytes', () async {
    final transport = _Transport(200, {});
    final provider = UniversalAiProviderRegistry()['groq']!;
    final request = UniversalAiRequest(model: 'model-x', instruction: 'Read', prompt: 'Read',
      documents: [UniversalAiDocument(mimeType: 'image/png', bytes: [1, 2], pages: 1)]);
    await expectLater(const UniversalAiGateway().execute(provider: provider, apiKey: 'test-key',
      request: request, transport: transport), throwsFormatException);
    expect(transport.calls, 0);
  });

  const adapter = UniversalAiProtocolAdapter();
  const request = UniversalAiRequest(
    model: 'model-x', instruction: 'Return only supported facts.',
    prompt: 'Case 12/2026', jsonSchema: {'type': 'object'},
  );

  test('provider quota parser retains only bounded documented numeric counters', () {
    final quota = UniversalAiQuotaSnapshot.fromHeaders({
      'x-ratelimit-limit-requests': ['100'],
      'x-ratelimit-remaining-requests': ['72'],
      'x-ratelimit-limit-tokens': ['1000000'],
      'x-ratelimit-remaining-tokens': ['bad'],
      'set-cookie': ['must not persist'],
    });
    expect(quota?.requestLimit, 100);
    expect(quota?.requestsRemaining, 72);
    expect(quota?.tokenLimit, 1000000);
    expect(quota?.tokensRemaining, isNull);
    expect(UniversalAiQuotaSnapshot.fromHeaders({
      'x-ratelimit-remaining-requests': ['72', '73'],
    }), isNull);
    expect(UniversalAiQuotaSnapshot.fromHeaders({
      'x-ratelimit-remaining-requests': ['72', '72'],
    })?.requestsRemaining, 72);
    expect(UniversalAiQuotaSnapshot.fromHeaders({'x-ratelimit-remaining-requests': ['9999999999999']}), isNull);
    expect(UniversalAiQuotaSnapshot.fromHeaders({
      'Anthropic-RateLimit-Requests-Limit': ['25'],
      'Anthropic-RateLimit-Requests-Remaining': ['20'],
    })?.requestsRemaining, 20);
  });

  test('gateway exposes provider quota metadata without exposing raw headers', () async {
    const quota = UniversalAiQuotaSnapshot(requestLimit: 40, requestsRemaining: 31);
    UniversalAiQuotaSnapshot? observed;
    final transport = _Transport(200, {'choices': [
      {'message': {'content': 'ok'}},
    ]}, quota: quota);
    await const UniversalAiGateway().execute(provider: UniversalAiProviderRegistry()['openai']!,
      apiKey: 'synthetic-key-12345', request: request, transport: transport,
      onQuota: (value) => observed = value);
    expect(observed?.requestLimit, 40);
    expect(observed?.requestsRemaining, 31);
  });

  test('rate-limit retry delay is retained and never triggers an automatic call', () async {
    final transport = _Transport(429, {}, retryAfter: '999999');
    await expectLater(const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      request: request, transport: transport,
    ), throwsA(isA<UniversalAiException>().having((error) => error.statusCode, 'status', 429)
        .having((error) => error.retryAfter, 'Retry-After', const Duration(seconds: 999999))));
    expect(transport.calls, 1);
  });

  test('bounded 429 retry succeeds only after explicit rejection and keeps same endpoint', () async {
    final transport = _SequenceTransport([
      UniversalAiHttpResponse(429, utf8.encode('{}')),
      UniversalAiHttpResponse(200, utf8.encode(jsonEncode({'choices': [
        {'finish_reason': 'stop', 'message': {'content': 'ok'}},
      ]}))),
    ]);
    var budgetReservations = 0;
    final response = await const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      request: request, transport: transport,
      beforeAttempt: () async { budgetReservations++; });
    expect(response, 'ok');
    expect(transport.calls, 2);
    expect(budgetReservations, 2);
  });

  test('cancellation during 429 backoff prevents the next network attempt', () async {
    final transport = _SequenceTransport([
      UniversalAiHttpResponse(429, utf8.encode('{}'), retryAfter: '1'),
    ]);
    final cancellation = UniversalAiRunCancellation();
    Timer(const Duration(milliseconds: 10), cancellation.cancel);
    await expectLater(const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      request: request, transport: transport, cancellation: cancellation),
      throwsA(isA<UniversalAiException>()));
    expect(transport.calls, 1);
  });

  test('automatic retry has a hard upper bound on rate-limit attempts', () async {
    final transport = _SequenceTransport(List.generate(4,
      (_) => UniversalAiHttpResponse(429, utf8.encode('{}'))));
    var reservations = 0;
    await expectLater(const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      request: request, transport: transport,
      beforeAttempt: () async { reservations++; }),
      throwsA(isA<UniversalAiException>().having((error) => error.statusCode, 'status', 429)));
    expect(transport.calls, 3);
    expect(reservations, 3);
  });

  test('custom REST request and response mappings preserve typed JSON values', () async {
    final provider = UniversalAiProviderDefinition(id: 'custom_test', name: 'Custom test',
      baseUrl: 'https://custom.example.test/v1', protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models',
      customRequestTemplate: jsonEncode({'deployment': r'${model}', 'task': {
        'system': r'${instruction}', 'text': r'${prompt}',
      }}),
      customResponseTextPath: '/result/0/text',
      modelListItemsPath: '/payload/items', modelIdPath: '/key', modelNamePath: '/label',
      modelCapabilitiesPath: '/modalities');
    final transport = _Transport(200, {'result': [{'text': 'mapped'}]});
    final answer = await const UniversalAiGateway().execute(provider: provider,
      apiKey: 'synthetic-key', request: request, transport: transport);
    expect(answer, 'mapped');
    expect(transport.body, {'deployment': 'model-x', 'task': {
      'system': request.instruction, 'text': request.prompt,
    }});
    final imported = UniversalAiCustomProviders.importDefinitions(
      UniversalAiCustomProviders.exportDefinitions([provider])).single;
    expect(imported.customResponseTextPath, '/result/0/text');
    expect(imported.modelIdPath, '/key');
    expect(imported.modelCapabilitiesPath, '/modalities');
    final discovered = await const UniversalAiGateway().discoverModels(provider: imported,
      apiKey: 'synthetic-key', transport: _Transport(200, {'payload': {'items': [
        {'key': 'deployment-1', 'label': 'Deployment One', 'modalities': ['text', 'vision', 'unknown']},
      ]}}));
    expect(discovered.single.id, 'deployment-1');
    expect(discovered.single.displayName, 'Deployment One');
    expect(discovered.single.capabilities, {UniversalAiCapability.text, UniversalAiCapability.vision});
  });

  test('custom mappings cannot duplicate sensitive prompt into an oversized request', () async {
    final requestTemplate = jsonEncode({for (var i = 0; i < 60; i++) 'prompt_$i': r'${prompt}'});
    final provider = UniversalAiProviderDefinition(id: 'custom_size', name: 'Custom size',
      baseUrl: 'https://custom.example.test/v1', protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, customRequestTemplate: requestTemplate);
    final oversized = UniversalAiRequest(model: 'model-x', instruction: 'i',
      prompt: List.filled(24000, 'x').join());
    final transport = _Transport(200, {'choices': []});
    await expectLater(const UniversalAiGateway().execute(provider: provider,
      apiKey: 'synthetic-key', request: oversized, transport: transport),
      throwsA(isA<UniversalAiException>()));
    expect(transport.calls, 0);
  });

  test('credential fields and known secret patterns are rejected from exportable REST mappings', () {
    UniversalAiProviderDefinition invalid(String template) => UniversalAiProviderDefinition(
      id: 'custom_test', name: 'Custom test', baseUrl: 'https://custom.example.test/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions, auth: UniversalAiAuth.bearer,
      modelListPath: null, customRequestTemplate: template);
    expect(() => UniversalAiCustomProviders.exportDefinitions([
      invalid(jsonEncode({'api_key': 'literal-value'})),
    ]), throwsFormatException);
    expect(() => UniversalAiCustomProviders.exportDefinitions([
      invalid(jsonEncode({'metadata': 'sk-or-v1-' + List.filled(64, 'a').join()})),
    ]), throwsFormatException);
  });

  test('network failures become safe transient provider errors', () async {
    await expectLater(const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      request: request, transport: _OfflineTransport()),
      throwsA(isA<UniversalAiException>().having((error) => error.statusCode, 'status', 503)));
  });

  test('token usage is normalized only from provider response metadata', () async {
    final registry = UniversalAiProviderRegistry();
    final fixtures = <({String provider, Map<String, Object?> response,
        int input, int output})>[
      (provider: 'openai', response: {
        'usage': {'prompt_tokens': 12, 'completion_tokens': 4},
        'choices': [{'finish_reason': 'stop', 'message': {'content': 'ok'}}],
      }, input: 12, output: 4),
      (provider: 'xai', response: {
        'usage': {'input_tokens': 7, 'output_tokens': 3}, 'output_text': 'ok',
      }, input: 7, output: 3),
      (provider: 'gemini', response: {
        'usageMetadata': {'promptTokenCount': 9, 'candidatesTokenCount': 2},
        'candidates': [{'finishReason': 'STOP', 'content': {'parts': [{'text': 'ok'}]}}],
      }, input: 9, output: 2),
    ];
    for (final fixture in fixtures) {
      UniversalAiTokenUsage? reported;
      await const UniversalAiGateway().execute(provider: registry[fixture.provider]!,
        apiKey: 'synthetic-key', request: request, transport: _Transport(200, fixture.response),
        onUsage: (usage) => reported = usage);
      expect(reported?.inputTokens, fixture.input);
      expect(reported?.outputTokens, fixture.output);
    }
    UniversalAiTokenUsage? absent;
    await const UniversalAiGateway().execute(provider: registry['openai']!, apiKey: 'synthetic-key',
      request: request, transport: _Transport(200, {
        'choices': [{'finish_reason': 'stop', 'message': {'content': 'ok'}}],
      }), onUsage: (usage) => absent = usage);
    expect(absent, isNull);
  });

  test('very long Retry-After suspends the provider instead of retrying early', () async {
    for (final value in ['99999999999999999999', List.filled(100, '9').join()]) {
      final transport = _Transport(429, {}, retryAfter: value);
      await expectLater(const UniversalAiGateway().execute(
        provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
        request: request, transport: transport,
      ), throwsA(isA<UniversalAiException>()
          .having((error) => error.retryAfterRequiresReset, 'requires reset', isTrue)));
    }
    var now = DateTime.utc(2026, 1, 1);
    final health = UniversalAiHealth(clock: () => now);
    health.failure('provider', const UniversalAiException('rate limit', 429,
      retryAfterRequiresReset: true));
    now = DateTime.utc(2030, 1, 1);
    expect(health.available('provider'), isFalse);
  });

  test('provider health cools down and concurrent success cannot clear a 429', () {
    var now = DateTime.utc(2026, 1, 1);
    final health = UniversalAiHealth(clock: () => now);
    const endpoint = 'https://ai.example.test/v1';
    health.failure(endpoint, const UniversalAiException('rate limit', 429,
      retryAfter: Duration(seconds: 5)));
    expect(health.available(endpoint), isFalse);
    health.success(endpoint);
    expect(health.available(endpoint), isFalse);
    now = now.add(const Duration(seconds: 5));
    expect(health.available(endpoint), isTrue);
    for (var index = 0; index < 3; index++) {
      health.failure(endpoint, const UniversalAiException('unavailable', 503));
    }
    expect(health.available(endpoint), isFalse);
  });

  test('credential health isolates a rejected key slot from other slots', () {
    final health = UniversalAiHealth();
    health.invalidateCredential('provider-slot-1');
    expect(health.credentialAvailable('provider-slot-1'), isFalse);
    expect(health.credentialAvailable('provider-slot-2'), isTrue);
    health.resetCredential('provider-slot-1');
    expect(health.credentialAvailable('provider-slot-1'), isTrue);
  });

  test('settings revalidation updates the running health tracker for the same store', () async {
    final store = _Vault();
    final running = UniversalAiHealth.shared(store: store);
    await running.restore();
    running.invalidateCredential('slot-a');
    final settings = UniversalAiHealth.shared(store: store);
    expect(settings.credentialAvailable('slot-a'), isFalse);
    settings.resetCredential('slot-a');
    expect(running.credentialAvailable('slot-a'), isTrue);
    expect(identical(running, UniversalAiHealth.shared(store: _Vault())), isFalse);
  });

  test('contradictory quota counters do not invalidate other headers', () {
    final quota = UniversalAiQuotaSnapshot.fromHeaders({
      'x-ratelimit-limit-requests': ['10'],
      'x-ratelimit-remaining-requests': ['20'],
      'x-ratelimit-limit-tokens': ['100'],
    });
    expect(quota?.requestLimit, isNull);
    expect(quota?.requestsRemaining, isNull);
    expect(quota?.tokenLimit, 100);
  });

  test('provider cooldown and rejected credential health persist without secrets', () async {
    var now = DateTime.utc(2026, 1, 1);
    final store = _Vault();
    final first = UniversalAiHealth(clock: () => now, store: store);
    await first.restore();
    first.failure('https://provider.example.test/v1', const UniversalAiException('rate limit', 429,
      retryAfter: Duration(minutes: 1)));
    first.invalidateCredential('["https://provider.example.test/v1","slot_a"]');
    await first.persist();
    expect(store.values['universal_ai_health_v1'], isNot(contains('api-key-secret')));
    final restored = UniversalAiHealth(clock: () => now, store: store);
    await restored.restore();
    expect(restored.available('https://provider.example.test/v1'), isFalse);
    expect(restored.credentialAvailable('["https://provider.example.test/v1","slot_a"]'), isFalse);
    now = now.add(const Duration(minutes: 2));
    expect(restored.available('https://provider.example.test/v1'), isTrue);
  });

  test('gateway passes cancellation to a transport capable of aborting IO', () async {
    final transport = _CancelableTransport();
    final cancellation = UniversalAiRunCancellation();
    final pending = const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      request: request, transport: transport, cancellation: cancellation);
    await transport.started.future;
    cancellation.cancel();
    await expectLater(pending, throwsA(isA<UniversalAiException>()));
    expect(transport.aborted, isTrue);
  });

  test('built-in IO preserves successful body with duplicate quota headers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.add('x-ratelimit-remaining-requests', '72');
      request.response.headers.add('x-ratelimit-remaining-requests', '73');
      request.response.write('ok');
      await request.response.close();
    });
    try {
      final response = await const UniversalAiIoTransport().send(method: 'GET',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'), headers: const {},
        body: const [], timeout: const Duration(seconds: 3), maxResponseBytes: 1000);
      expect(response.statusCode, 200);
      expect(utf8.decode(response.body), 'ok');
      expect(response.quota?.requestsRemaining, isNull);
    } finally {
      await server.close(force: true);
    }
  });

  test('built-in IO aborts a trickling response at the overall deadline', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    Timer? writer;
    server.listen((request) {
      request.response.write('x');
      unawaited(request.response.flush().catchError((_) {}));
      writer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        try {
          request.response.write('x');
          unawaited(request.response.flush().catchError((_) {}));
        } catch (_) { writer?.cancel(); }
      });
    });
    final elapsed = Stopwatch()..start();
    try {
      await expectLater(const UniversalAiIoTransport().send(method: 'GET',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'), headers: const {},
        body: const [], timeout: const Duration(milliseconds: 350), maxResponseBytes: 100000),
        throwsA(isA<Object>()));
      expect(elapsed.elapsed, lessThan(const Duration(seconds: 2)));
    } finally {
      writer?.cancel();
      await server.close(force: true);
    }
  });

  test('verified provider registry has unique protocol and endpoint metadata', () {
    final registry = UniversalAiProviderRegistry();
    expect(registry.all.length, 18);
    expect(registry.all.map((item) => item.id).toSet().length, registry.all.length);
    expect(registry['gemini']!.endpoint('model-x').path,
        '/v1beta/models/model-x:generateContent');
    expect(registry['openrouter']!.endpoint('m').path, '/api/v1/chat/completions');
    expect(registry['anthropic']!.headers('secret')['x-api-key'], 'secret');
    expect(registry['gemini']!.headers('secret'), {'x-goog-api-key': 'secret'});
    expect(registry['anthropic']!.headers('secret')['anthropic-version'], '2023-06-01');
    expect(registry['cohere']!.endpoint('m').path, '/v2/chat');
  });

  test('registry is extensible and refuses duplicate identifiers', () {
    final registry = UniversalAiProviderRegistry();
    registry.add(const UniversalAiProviderDefinition(
      id: 'private_gateway', name: 'Private Gateway',
      baseUrl: 'https://ai.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null,
    ));
    expect(registry['private_gateway']!.verified, isFalse);
    expect(() => registry.add(registry['private_gateway']!), throwsFormatException);
  });

  test('provider detection is local and conservative for verified prefixes only', () {
    final registry = UniversalAiProviderRegistry();
    final openRouterKey = 'sk-or-v1-${List.filled(64, 'a').join()}';
    expect(registry.detectUniqueKeyProvider(openRouterKey)?.id, 'openrouter');
    expect(registry.detectKeyCandidates('vaaya_sk_synthetic_key_123456').single.id, 'vaaya');
    expect(registry.detectKeyCandidates('gsk_synthetic_key_123456').single.id, 'groq');
    expect(registry.detectKeyCandidates('hf_synthetic_key_123456').single.id, 'huggingface');
    expect(registry.detectUniqueKeyProvider('sk-ambiguous-key-value'), isNull);
    expect(registry.detectKeyCandidates(List.filled(5000, 'x').join()), isEmpty);
  });

  test('endpoint refuses credential-bearing, cleartext and query URLs', () {
    for (final url in [
      'http://ai.example.net/v1',
      'https://user:pass@ai.example.net/v1',
      'https://ai.example.net/v1?route=other',
    ]) {
      final provider = UniversalAiProviderDefinition(
        id: 'custom', name: 'Custom', baseUrl: url,
        protocol: UniversalAiProtocol.customOpenAiChatCompletions,
        auth: UniversalAiAuth.bearer, modelListPath: null,
      );
      expect(() => provider.endpoint('m'), throwsFormatException);
    }
  });

  test('explicit HTTPS custom endpoints may use non-default ports', () {
    const provider = UniversalAiProviderDefinition(id: 'private', name: 'Private',
      baseUrl: 'https://gateway.example.net:8443/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null);
    expect(provider.endpoint('model-x').toString(),
      'https://gateway.example.net:8443/v1/chat/completions');
  });

  test('each text protocol encodes only its documented request envelope', () {
    final chat = adapter.encode(UniversalAiProtocol.openAiChatCompletions, request);
    expect(chat['messages'], hasLength(2));
    expect(chat['response_format'], isA<Map>());
    final responses = adapter.encode(UniversalAiProtocol.openAiResponses, request);
    expect(responses['instructions'], request.instruction);
    expect(responses['input'], request.prompt);
    final anthropic = adapter.encode(UniversalAiProtocol.anthropicMessages, request);
    expect(anthropic['system'], request.instruction);
    expect(anthropic['max_tokens'], 4096);
    final gemini = adapter.encode(UniversalAiProtocol.geminiGenerateContent, request);
    expect(gemini['contents'], isA<List>());
    final cohere = adapter.encode(UniversalAiProtocol.cohereChat, request);
    expect(cohere['stream'], false);
  });

  test('provider response envelopes normalize to text for downstream validation', () {
    expect(adapter.decode(UniversalAiProtocol.openAiChatCompletions, {
      'choices': [{'message': {'content': '{"ok":true}'}}],
    }), '{"ok":true}');
    expect(adapter.decode(UniversalAiProtocol.openAiResponses, {
      'output': [{'type': 'message', 'content': [{'type': 'output_text', 'text': 'response'}]}],
    }), 'response');
    expect(adapter.decode(UniversalAiProtocol.anthropicMessages, {
      'content': [{'type': 'text', 'text': 'message'}],
    }), 'message');
    expect(adapter.decode(UniversalAiProtocol.geminiGenerateContent, {
      'candidates': [{'content': {'parts': [{'text': 'gemini'}]}}],
    }), 'gemini');
    expect(adapter.decode(UniversalAiProtocol.cohereChat, {
      'message': {'content': [{'type': 'text', 'text': 'cohere'}]},
    }), 'cohere');
  });

  test('OpenRouter gateway request keeps existing privacy routing restrictions', () async {
    final transport = _Transport(200, {
      'choices': [{'message': {'content': '{"ok":true}'}}],
    });
    await const UniversalAiGateway().execute(
      provider: UniversalAiProviderRegistry()['openrouter']!, apiKey: 'synthetic-key',
      request: request, transport: transport);
    expect(transport.body?['provider'], {
      'data_collection': 'deny', 'zdr': true, 'require_parameters': true,
    });
  });

  test('decoder rejects truncated or refused results and excludes reasoning blocks', () {
    expect(() => adapter.decode(UniversalAiProtocol.openAiChatCompletions, {
      'choices': [{'finish_reason': 'length', 'message': {'content': 'partial'}}],
    }), throwsFormatException);
    expect(() => adapter.decode(UniversalAiProtocol.openAiChatCompletions, {
      'choices': [{'finish_reason': 'stop', 'message': {'content': 'text', 'refusal': 'no'}}],
    }), throwsFormatException);
    expect(() => adapter.decode(UniversalAiProtocol.openAiResponses, {
      'status': 'incomplete', 'output_text': 'partial',
    }), throwsFormatException);
    expect(() => adapter.decode(UniversalAiProtocol.anthropicMessages, {
      'stop_reason': 'max_tokens', 'content': [{'type': 'text', 'text': 'partial'}],
    }), throwsFormatException);
    expect(() => adapter.decode(UniversalAiProtocol.geminiGenerateContent, {
      'candidates': [{'finishReason': 'MAX_TOKENS', 'content': {'parts': [{'text': 'partial'}]}}],
    }), throwsFormatException);
    expect(adapter.decode(UniversalAiProtocol.geminiGenerateContent, {
      'candidates': [{'finishReason': 'STOP', 'content': {'parts': [
        {'thought': true, 'text': 'private reasoning'}, {'text': 'answer'},
      ]}}],
    }), 'answer');
    expect(adapter.decode(UniversalAiProtocol.openAiResponses, {
      'status': 'completed', 'output': [
        {'type': 'reasoning', 'content': [{'type': 'text', 'text': 'private reasoning'}]},
        {'type': 'message', 'content': [{'type': 'output_text', 'text': 'answer'}]},
      ],
    }), 'answer');
  });

  test('credentials reject header injection and oversized input is rejected', () {
    expect(() => UniversalAiProviderRegistry()['openai']!.headers('a\r\nb'),
        throwsFormatException);
    expect(() => adapter.encode(UniversalAiProtocol.openAiChatCompletions,
        UniversalAiRequest(model: 'm', instruction: List.filled(24001, 'x').join(), prompt: 'p')),
        throwsFormatException);
    expect(() => adapter.decode(UniversalAiProtocol.anthropicMessages, {'content': []}),
        throwsFormatException);
  });

  test('custom configuration cannot impersonate a preset or override authentication', () {
    final registry = UniversalAiProviderRegistry();
    const spoof = UniversalAiProviderDefinition(
      id: 'spoof', name: 'Spoof', baseUrl: 'https://api.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
    );
    expect(() => registry.add(spoof), throwsFormatException);
    const injected = UniversalAiProviderDefinition(
      id: 'custom', name: 'Custom', baseUrl: 'https://api.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null,
      additionalHeaders: {'authorization': 'Bearer other'},
    );
    expect(() => injected.headers('synthetic-key'), throwsFormatException);
    expect(() => registry['gemini']!.endpoint('../other'), throwsFormatException);
  });

  test('gateway couples credentials to configured destination and normalizes output', () async {
    final transport = _Transport(200, {
      'choices': [{'message': {'content': '{"action":"caseDraft"}'}}],
    });
    const provider = UniversalAiProviderDefinition(
      id: 'test', name: 'Test', baseUrl: 'https://api.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null,
    );
    final result = await const UniversalAiGateway().execute(
      provider: provider, apiKey: 'synthetic-key', request: request, transport: transport,
    );
    expect(result, '{"action":"caseDraft"}');
    expect(transport.endpoint!.host, 'api.example.net');
    expect(transport.headers!['Authorization'], 'Bearer synthetic-key');
    expect(transport.body!['model'], 'model-x');
  });

  test('gateway reports provider status without leaking response body or key', () async {
    final transport = _Transport(429, {'error': 'secret detail'});
    const provider = UniversalAiProviderDefinition(
      id: 'test', name: 'Test', baseUrl: 'https://api.example.net/v1',
      protocol: UniversalAiProtocol.customOpenAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null,
    );
    await expectLater(const UniversalAiGateway().execute(provider: provider,
        apiKey: 'synthetic-key', request: request, transport: transport),
        throwsA(isA<UniversalAiException>().having((e) => e.statusCode, 'statusCode', 429)));
  });

  test('model discovery uses only the documented endpoint and returns IDs, not server URLs', () async {
    final transport = _Transport(200, {
      'data': [
        {'id': 'model-a', 'display_name': 'Model A', 'url': 'https://evil.example/steal'},
        {'id': 'bad model'},
        {'id': 'model-a'},
      ],
    });
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['openai']!,
      apiKey: 'synthetic-key', transport: transport,
    );
    expect(transport.method, 'GET');
    expect(transport.endpoint.toString(), 'https://api.openai.com/v1/models');
    expect(models.map((model) => model.id), ['model-a']);
    expect(models.single.displayName, 'Model A');
  });

  test('OpenRouter discovery preserves only typed text and image capabilities', () async {
    final transport = _Transport(200, {
      'data': [
        {
          'id': 'vision-model', 'name': 'Vision model',
          'architecture': {
            'input_modalities': ['text', 'image'],
            'output_modalities': ['text'],
          },
          'supported_parameters': ['response_format'],
        },
        {
          'id': 'text-only', 'name': 'Vision in model name',
          'architecture': {
            'input_modalities': ['text'],
            'output_modalities': ['text'],
          },
        },
        {'id': 'unknown-capabilities'},
      ],
    });
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['openrouter']!,
      apiKey: 'synthetic-key', transport: transport,
    );
    expect(models[0].capabilities, {
      UniversalAiCapability.text, UniversalAiCapability.vision,
    });
    expect(models[1].capabilities, {UniversalAiCapability.text});
    expect(models[2].capabilities, isNull);
  });

  test('DeepSeek discovery uses documented endpoint and explicit modalities', () async {
    final transport = _Transport(200, {
      'data': [
        {'id': 'vision-model', 'name': 'Vision',
          'input_modalities': ['text', 'image'], 'output_modalities': ['text']},
        {'id': 'unknown-model', 'output_modalities': ['text']},
      ],
    });
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['deepseek']!,
      apiKey: 'synthetic-key', transport: transport,
    );
    expect(transport.endpoint.toString(), 'https://api.deepseek.com/models');
    expect(models.first.displayName, 'Vision');
    expect(models.first.capabilities, {UniversalAiCapability.text, UniversalAiCapability.vision});
    expect(models.last.capabilities, isNull);
  });

  test('Cerebras discovery uses documented bearer-authenticated model list', () async {
    final transport = _Transport(200, {'data': [{'id': 'model-a'}]});
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['cerebras']!, apiKey: 'synthetic-key', transport: transport);
    expect(transport.endpoint.toString(), 'https://api.cerebras.ai/v1/models');
    expect(transport.headers!['Authorization'], 'Bearer synthetic-key');
    expect(models.single.id, 'model-a');
    expect(models.single.capabilities, isNull);
  });

  test('SambaNova and NVIDIA discovery use their documented catalog hosts', () async {
    for (final preset in {
      'sambanova': 'https://api.sambanova.ai/v1/models',
      'nvidia_nim': 'https://integrate.api.nvidia.com/v1/models',
    }.entries) {
      final transport = _Transport(200, {'data': [{'id': 'model-a'}]});
      final models = await const UniversalAiGateway().discoverModels(
        provider: UniversalAiProviderRegistry()[preset.key]!, apiKey: 'synthetic-key', transport: transport);
      expect(transport.endpoint.toString(), preset.value);
      expect(transport.headers!['Authorization'], 'Bearer synthetic-key');
      expect(models.single.id, 'model-a');
      expect(models.single.capabilities, isNull);
    }
  });

  test('model discovery refuses providers without a verified catalog endpoint', () async {
    final transport = _Transport(200, {'data': []});
    await expectLater(const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['cloudflare_workers_ai']!,
      apiKey: 'synthetic-key', transport: transport,
    ), throwsA(isA<UniversalAiException>()));
    expect(transport.method, isNull);
  });

  test('Cohere discovery follows bounded pagination and selects chat models', () async {
    UniversalAiHttpResponse reply(Object body) => UniversalAiHttpResponse(200, utf8.encode(jsonEncode(body)));
    final transport = _SequenceTransport([
      reply({'models': [{'name': 'chat-a', 'endpoints': ['chat']},
        {'name': 'embed-a', 'endpoints': ['embed']}], 'next_page_token': 'next/value'}),
      reply({'models': [{'name': 'chat-b', 'endpoints': ['chat']}]}),
    ]);
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['cohere']!, apiKey: 'synthetic-key', transport: transport);
    expect(models.map((item) => item.id), ['chat-a', 'chat-b']);
    expect(transport.endpoints.first.toString(), 'https://api.cohere.com/v1/models?page_size=1000');
    expect(transport.endpoints.last.queryParameters['page_token'], 'next/value');
    expect(models.first.capabilities, {UniversalAiCapability.text});
  });

  test('Cohere discovery rejects repeated page tokens', () async {
    final reply = UniversalAiHttpResponse(200, utf8.encode(jsonEncode({
      'models': [], 'next_page_token': 'repeat',
    })));
    final transport = _SequenceTransport([reply, reply]);
    await expectLater(const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['cohere']!, apiKey: 'synthetic-key', transport: transport),
      throwsA(isA<UniversalAiException>()));
    expect(transport.calls, 2);
  });

  test('Gemini discovery follows pages and filters generation methods', () async {
    UniversalAiHttpResponse reply(Object body) => UniversalAiHttpResponse(200, utf8.encode(jsonEncode(body)));
    final transport = _SequenceTransport([
      reply({'models': [{'name': 'models/gem-a', 'displayName': 'Gem A',
        'supportedGenerationMethods': ['generateContent']},
        {'name': 'models/not/a-valid-id', 'supportedGenerationMethods': ['generateContent']},
        {'name': 'models/embed', 'supportedGenerationMethods': ['embedContent']}],
        'nextPageToken': 'next/value'}),
      reply({'models': [{'name': 'models/gem-b', 'supportedGenerationMethods': ['generateContent']}]}),
    ]);
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['gemini']!, apiKey: 'synthetic-key', transport: transport);
    expect(models.map((model) => model.id), ['gem-a', 'gem-b']);
    expect(models.first.displayName, 'Gem A');
    expect(transport.endpoints.first.queryParameters['pageSize'], '100');
    expect(transport.endpoints.last.queryParameters['pageToken'], 'next/value');
  });

  test('Anthropic discovery follows cursors without assuming model capabilities', () async {
    UniversalAiHttpResponse reply(Object body) => UniversalAiHttpResponse(200, utf8.encode(jsonEncode(body)));
    final transport = _SequenceTransport([
      reply({'data': [{'id': 'claude-a', 'display_name': 'Claude A'}],
        'has_more': true, 'last_id': 'claude-a'}),
      reply({'data': [{'id': 'claude-b'}], 'has_more': false}),
    ]);
    final models = await const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['anthropic']!, apiKey: 'synthetic-key', transport: transport);
    expect(models.map((model) => model.id), ['claude-a', 'claude-b']);
    expect(models.first.displayName, 'Claude A');
    expect(models.first.capabilities, isNull);
    expect(transport.endpoints.last.queryParameters['after_id'], 'claude-a');
  });

  test('Anthropic discovery rejects a missing cursor when more pages exist', () async {
    final transport = _Transport(200, {'data': [], 'has_more': true});
    await expectLater(const UniversalAiGateway().discoverModels(
      provider: UniversalAiProviderRegistry()['anthropic']!, apiKey: 'synthetic-key', transport: transport),
      throwsA(isA<UniversalAiException>()));
  });

  test('dynamic execution bounds real concurrency and keeps independent successes', () async {
    const targets = [
      UniversalAiTarget(providerId: 'one', modelId: 'm1'),
      UniversalAiTarget(providerId: 'one', modelId: 'm2'),
      UniversalAiTarget(providerId: 'two', modelId: 'm3'),
      UniversalAiTarget(providerId: 'two', modelId: 'm4'),
    ];
    var active = 0;
    var maximum = 0;
    final outcome = await const UniversalAiExecution().run<int>(
      mode: UniversalAiExecutionMode.parallel, targets: targets,
      concurrencyLimit: 2,
      execute: (target, _) async {
        active++;
        if (active > maximum) maximum = active;
        await Future<void>.delayed(const Duration(milliseconds: 2));
        active--;
        if (target.modelId == 'm2') throw StateError('one model failed');
        return target.modelId.substring(1);
      },
      validate: (_, text) => int.tryParse(text),
      score: (value) => value,
    );
    expect(maximum, 2);
    expect(outcome.results, hasLength(4));
    expect(outcome.successCount, 3);
    expect(outcome.failureCount, 1);
    expect(outcome.selected, 4);
  });

  test('parallel replacement uses only the separately approved reserve after a primary failure', () async {
    const primary = UniversalAiTarget(providerId: 'one', modelId: 'primary');
    const reserve = UniversalAiTarget(providerId: 'two', modelId: 'approved-reserve');
    final called = <String>[];
    final result = await const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.parallel,
      targets: const [primary], replacementTargets: const [reserve],
      execute: (target, _) async {
        called.add(target.key);
        if (target.modelId == primary.modelId) throw StateError('primary unavailable');
        return 'verified replacement';
      },
      validate: (_, text) => text == 'verified replacement' ? text : null,
      score: (_) => 1,
    );
    expect(called, [primary.key, reserve.key]);
    expect(result.results.map((item) => item.target.key), [primary.key, reserve.key]);
    expect(result.successCount, 1);
    expect(result.selected, 'verified replacement');
    await expectLater(const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.parallel,
      targets: const [primary], replacementTargets: const [primary],
      execute: (_, _) async => 'ok', validate: (_, value) => value, score: (_) => 1,
    ), throwsArgumentError);
    await expectLater(const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.single,
      targets: const [primary], replacementTargets: const [reserve],
      execute: (_, _) async => 'ok', validate: (_, value) => value, score: (_) => 1,
    ), throwsArgumentError);
  });

  test('model targets distinguish credential slots and reject identical selections', () async {
    const first = UniversalAiTarget(providerId: 'p', modelId: 'm', credentialSlotId: 'key-1');
    const second = UniversalAiTarget(providerId: 'p', modelId: 'm', credentialSlotId: 'key-2');
    final result = await const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.parallel, targets: [first, second],
      execute: (target, _) async => target.credentialSlotId,
      validate: (_, value) => value, score: (_) => 1,
    );
    expect(result.successCount, 2);
    await expectLater(const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.parallel, targets: [first, first],
      execute: (_, _) async => 'ok', validate: (_, value) => value, score: (_) => 1,
    ), throwsArgumentError);
  });

  test('fallback stops at first validated result; combined receives only validated values', () async {
    const targets = [
      UniversalAiTarget(providerId: 'p', modelId: 'bad'),
      UniversalAiTarget(providerId: 'p', modelId: 'good'),
      UniversalAiTarget(providerId: 'q', modelId: 'good2'),
    ];
    final fallback = await const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.fallback, targets: targets,
      execute: (target, _) async => target.modelId,
      validate: (_, text) => text == 'bad' ? null : text,
      score: (_) => 0,
    );
    expect(fallback.results.map((result) => result.target.modelId), ['bad', 'good']);
    expect(fallback.selected, 'good');

    final combined = await const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.combined, targets: targets,
      concurrencyLimit: 2,
      execute: (target, _) async => target.modelId,
      validate: (_, text) => text == 'bad' ? null : text,
      score: (_) => 0,
      combine: (values) => values.join('|'),
    );
    expect(combined.combined, 'good|good2');
    expect(combined.successCount, 2);
  });

  test('single mode chooses one target and cancellation is bounded', () async {
    const target = UniversalAiTarget(providerId: 'one', modelId: 'm1');
    final cancellation = UniversalAiRunCancellation();
    final pending = const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.parallel, targets: [target],
      cancellation: cancellation,
      execute: (_, _) => Completer<String>().future,
      validate: (_, text) => text,
      score: (_) => 1,
    );
    cancellation.cancel();
    final outcome = await pending;
    expect(outcome.successCount, 0);
    final single = await const UniversalAiExecution().run<String>(
      mode: UniversalAiExecutionMode.single,
      targets: [target, const UniversalAiTarget(providerId: 'two', modelId: 'm2')],
      execute: (candidate, _) async => candidate.modelId,
      validate: (_, text) => text,
      score: (_) => 0,
    );
    expect(single.results.map((result) => result.target), [target]);
  });

  test('credential slots are isolated and pinned to provider plus exact endpoint', () async {
    final vaultStore = _Vault();
    final vault = UniversalAiCredentialVault(store: vaultStore);
    final registry = UniversalAiProviderRegistry();
    final openai = registry['openai']!;
    await vault.save(slotId: 'primary', provider: openai, apiKey: 'synthetic-openai-key');
    await vault.save(slotId: 'secondary', provider: registry['groq']!, apiKey: 'synthetic-groq-key');
    expect(await vault.read(slotId: 'primary', provider: openai), 'synthetic-openai-key');
    expect(await vault.read(slotId: 'secondary', provider: registry['groq']!), 'synthetic-groq-key');
    final moved = UniversalAiProviderDefinition(
      id: 'openai', name: 'OpenAI', baseUrl: 'https://mirror.example.net/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    );
    expect(await vault.read(slotId: 'primary', provider: moved), isNull);
    await vault.remove('secondary');
    expect(await vault.read(slotId: 'secondary', provider: registry['groq']!), isNull);
    expect(await vault.read(slotId: 'primary', provider: openai), 'synthetic-openai-key');
  });

  test('failed credential replacement cannot bind the previous key to a new host', () async {
    final store = _Vault();
    final vault = UniversalAiCredentialVault(store: store);
    final original = UniversalAiProviderRegistry()['openai']!;
    const changed = UniversalAiProviderDefinition(
      id: 'openai', name: 'OpenAI', baseUrl: 'https://other.example.net/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models',
    );
    await vault.save(slotId: 'slot', provider: original, apiKey: 'old-synthetic-key');
    store.failWrites = true;
    await expectLater(vault.save(slotId: 'slot', provider: changed,
      apiKey: 'new-synthetic-key'), throwsStateError);
    expect(await vault.read(slotId: 'slot', provider: changed), isNull);
    expect(await vault.read(slotId: 'slot', provider: original), 'old-synthetic-key');
  });

  test('legacy slots remain readable and removal cannot restore legacy values', () async {
    final store = _Vault();
    final vault = UniversalAiCredentialVault(store: store);
    final provider = UniversalAiProviderRegistry()['openai']!;
    store.values['universal_ai_binding_v2_slot'] = 'openai\nhttps://api.openai.com/v1';
    store.values['universal_ai_credential_v2_slot'] = 'old-synthetic-key';
    expect(await vault.read(slotId: 'slot', provider: provider), 'old-synthetic-key');
    await vault.save(slotId: 'slot', provider: provider, apiKey: 'new-synthetic-key');
    expect(await vault.read(slotId: 'slot', provider: provider), 'new-synthetic-key');
    await vault.remove('slot');
    expect(await vault.read(slotId: 'slot', provider: provider), isNull);
  });
}
