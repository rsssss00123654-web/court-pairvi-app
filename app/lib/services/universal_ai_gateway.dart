import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Wire protocols supported by the Universal AI Gateway. Provider identity is
/// deliberately separate from protocol so compatible providers can be added
/// as data without growing an enum or changing the database schema.
enum UniversalAiProtocol {
  openAiChatCompletions,
  openAiResponses,
  anthropicMessages,
  geminiGenerateContent,
  cohereChat,
  customOpenAiChatCompletions,
}

enum UniversalAiAuth { bearer, apiKeyHeader, googleApiKeyHeader }

enum UniversalAiCapability {
  text,
  vision,
  structuredOutput,
  reasoning,
  embeddings,
  semanticSearch,
  reranking,
  speechToText,
  textToSpeech,
  translation,
  pdf,
}

/// Verified service metadata. `baseUrl` is an explicit origin/path supplied
/// by a preset or the user. It is never learned from an API response.
class UniversalAiProviderDefinition {
  const UniversalAiProviderDefinition({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.protocol,
    required this.auth,
    required this.modelListPath,
    this.additionalHeaders = const {},
    this.capabilities = const {UniversalAiCapability.text},
    this.verified = false,
  });

  final String id;
  final String name;
  final String baseUrl;
  final UniversalAiProtocol protocol;
  final UniversalAiAuth auth;
  final String? modelListPath;
  final Map<String, String> additionalHeaders;
  final Set<UniversalAiCapability> capabilities;
  final bool verified;

  Uri endpoint(String model, {String? accountId}) {
    if (baseUrl.contains('{account_id}')) {
      if (accountId == null || !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(accountId)) {
        throw const FormatException('A verified account ID is required for this provider');
      }
    }
    final resolvedBase = baseUrl.replaceAll('{account_id}', accountId ?? '');
    final uri = Uri.parse(resolvedBase);
    if (uri.scheme != 'https' || !uri.hasAuthority || uri.userInfo.isNotEmpty ||
        uri.hasQuery || uri.hasFragment || uri.port != 443 ||
        !RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(uri.host)) {
      throw const FormatException('Provider endpoint must be a fixed HTTPS URL');
    }
    final path = switch (protocol) {
      UniversalAiProtocol.openAiChatCompletions ||
      UniversalAiProtocol.customOpenAiChatCompletions => '/chat/completions',
      UniversalAiProtocol.openAiResponses => '/responses',
      UniversalAiProtocol.anthropicMessages => '/messages',
      UniversalAiProtocol.geminiGenerateContent =>
        '/models/${Uri.encodeComponent(model)}:generateContent',
      UniversalAiProtocol.cohereChat => '/v2/chat',
    };
    return uri.replace(path: '${uri.path.replaceFirst(RegExp(r'/+$'), '')}$path');
  }

  Map<String, String> headers(String key) {
    if (key.trim().isEmpty || key.length > 4096 ||
        RegExp(r'[\r\n]').hasMatch(key)) {
      throw const FormatException('Invalid provider credential');
    }
    return {
      ...additionalHeaders,
      ...switch (auth) {
        UniversalAiAuth.bearer => {'Authorization': 'Bearer $key'},
        UniversalAiAuth.apiKeyHeader => {'x-api-key': key},
        UniversalAiAuth.googleApiKeyHeader => {'x-goog-api-key': key},
      },
    };
  }
}

/// A data-driven catalog. Dynamic user configurations can be appended in
/// memory; duplicate IDs are rejected instead of shadowing a trusted preset.
class UniversalAiProviderRegistry {
  UniversalAiProviderRegistry([Iterable<UniversalAiProviderDefinition>? items])
      : _items = {
          for (final item in items ?? verifiedPresets)
            _validId(item.id): item,
        } {
    if (_items.length != (items ?? verifiedPresets).length) {
      throw const FormatException('Duplicate provider ID');
    }
  }

  final Map<String, UniversalAiProviderDefinition> _items;
  List<UniversalAiProviderDefinition> get all => List.unmodifiable(_items.values);
  UniversalAiProviderDefinition? operator [](String id) => _items[id];

  void add(UniversalAiProviderDefinition definition) {
    final id = _validId(definition.id);
    if (_items.containsKey(id)) throw const FormatException('Provider already exists');
    // Custom configuration is always marked unverified until separately
    // tested by the user. It cannot silently inherit a trusted preset status.
    _items[id] = definition;
  }

  static String _validId(String id) {
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(id)) {
      throw const FormatException('Invalid provider ID');
    }
    return id;
  }

  static const verifiedPresets = <UniversalAiProviderDefinition>[
    UniversalAiProviderDefinition(
      id: 'openai', name: 'OpenAI', baseUrl: 'https://api.openai.com/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.structuredOutput, UniversalAiCapability.reasoning},
    ),
    UniversalAiProviderDefinition(
      id: 'gemini', name: 'Google Gemini',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
      protocol: UniversalAiProtocol.geminiGenerateContent,
      auth: UniversalAiAuth.googleApiKeyHeader, modelListPath: '/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.structuredOutput, UniversalAiCapability.reasoning},
    ),
    UniversalAiProviderDefinition(
      id: 'anthropic', name: 'Anthropic', baseUrl: 'https://api.anthropic.com/v1',
      protocol: UniversalAiProtocol.anthropicMessages,
      auth: UniversalAiAuth.apiKeyHeader, modelListPath: '/models', verified: true,
      additionalHeaders: {'anthropic-version': '2023-06-01'},
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.reasoning},
    ),
    UniversalAiProviderDefinition(
      id: 'openrouter', name: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.structuredOutput, UniversalAiCapability.reasoning},
    ),
    UniversalAiProviderDefinition(
      id: 'groq', name: 'Groq', baseUrl: 'https://api.groq.com/openai/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.structuredOutput, UniversalAiCapability.reasoning},
    ),
    UniversalAiProviderDefinition(
      id: 'deepseek', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.structuredOutput,
        UniversalAiCapability.reasoning},
    ),
    UniversalAiProviderDefinition(
      id: 'cloudflare_workers_ai', name: 'Cloudflare Workers AI',
      baseUrl: 'https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.structuredOutput, UniversalAiCapability.embeddings},
    ),
    UniversalAiProviderDefinition(
      id: 'cohere', name: 'Cohere', baseUrl: 'https://api.cohere.com',
      protocol: UniversalAiProtocol.cohereChat,
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.structuredOutput,
        UniversalAiCapability.embeddings, UniversalAiCapability.reranking},
    ),
  ];
}

class UniversalAiRequest {
  const UniversalAiRequest({required this.model, required this.instruction,
    required this.prompt, this.jsonSchema});
  final String model;
  final String instruction;
  final String prompt;
  final Map<String, Object?>? jsonSchema;
}

class UniversalAiHttpResponse {
  const UniversalAiHttpResponse(this.statusCode, this.body);
  final int statusCode;
  final List<int> body;
}

abstract interface class UniversalAiTransport {
  Future<UniversalAiHttpResponse> send({
    required Uri endpoint,
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    required int maxResponseBytes,
  });
}

class UniversalAiException implements Exception {
  const UniversalAiException(this.message, this.statusCode);
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

/// Central request path for protocol-backed provider definitions. Endpoint and
/// credential stay coupled in this call; response URLs are never followed.
class UniversalAiGateway {
  const UniversalAiGateway({this.adapter = const UniversalAiProtocolAdapter()});
  final UniversalAiProtocolAdapter adapter;

  Future<String> execute({
    required UniversalAiProviderDefinition provider,
    required String apiKey,
    required UniversalAiRequest request,
    required UniversalAiTransport transport,
    String? accountId,
    Duration timeout = const Duration(seconds: 60),
    int maxResponseBytes = 1000000,
  }) async {
    if (timeout <= Duration.zero || maxResponseBytes < 1) {
      throw ArgumentError('Invalid local request limits');
    }
    final endpoint = provider.endpoint(request.model, accountId: accountId);
    final payload = adapter.encode(provider.protocol, request);
    final response = await transport.send(
      endpoint: endpoint,
      headers: {
        ...provider.headers(apiKey),
        'Accept': 'application/json',
      },
      body: utf8.encode(jsonEncode(payload)),
      timeout: timeout,
      maxResponseBytes: maxResponseBytes,
    ).timeout(timeout);
    if (response.body.length > maxResponseBytes) {
      throw const UniversalAiException('Provider response exceeded the local size limit.', null);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final status = response.statusCode;
      final message = switch (status) {
        400 => 'Provider rejected the request or model parameters.',
        401 => 'Provider credentials were rejected.',
        403 => 'Provider permission or model access was denied.',
        404 => 'Provider endpoint or model was not found.',
        429 => 'Provider rate limit or quota was reached.',
        >= 500 => 'Provider is temporarily unavailable.',
        _ => 'Provider request failed.',
      };
      throw UniversalAiException(message, status);
    }
    try {
      return adapter.decode(provider.protocol,
          jsonDecode(utf8.decode(response.body, allowMalformed: false)));
    } on FormatException {
      throw const UniversalAiException('Provider returned an invalid response.', null);
    }
  }
}

/// Plain `dart:io` implementation with redirects disabled and a strict body cap.
class UniversalAiIoTransport implements UniversalAiTransport {
  const UniversalAiIoTransport();

  @override
  Future<UniversalAiHttpResponse> send({required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(endpoint).timeout(timeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.add(body);
      final response = await request.close().timeout(timeout);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw const UniversalAiException('Provider response exceeded the local size limit.', null);
        }
        bytes.add(chunk);
      }
      return UniversalAiHttpResponse(response.statusCode, bytes.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}

/// Converts normalized tasks to/from documented provider wire envelopes.
/// Returned text remains untrusted and must be passed through the app decoder.
class UniversalAiProtocolAdapter {
  const UniversalAiProtocolAdapter();

  Map<String, Object?> encode(UniversalAiProtocol protocol, UniversalAiRequest request) {
    if (request.model.isEmpty || request.model.length > 200 ||
        request.instruction.length > 24000 || request.prompt.length > 24000) {
      throw const FormatException('AI request exceeds local limits');
    }
    final schema = request.jsonSchema;
    return switch (protocol) {
      UniversalAiProtocol.openAiChatCompletions ||
      UniversalAiProtocol.customOpenAiChatCompletions => {
        'model': request.model,
        'messages': [
          {'role': 'system', 'content': request.instruction},
          {'role': 'user', 'content': request.prompt},
        ],
        if (schema != null) 'response_format': {'type': 'json_schema', 'json_schema': {
          'name': 'court_pairvi_output', 'strict': true, 'schema': schema,
        }},
      },
      UniversalAiProtocol.openAiResponses => {
        'model': request.model, 'instructions': request.instruction,
        'input': request.prompt,
        if (schema != null) 'text': {'format': {
          'type': 'json_schema', 'name': 'court_pairvi_output',
          'strict': true, 'schema': schema,
        }},
      },
      UniversalAiProtocol.anthropicMessages => {
        'model': request.model, 'max_tokens': 4096,
        'system': request.instruction,
        'messages': [{'role': 'user', 'content': request.prompt}],
      },
      UniversalAiProtocol.geminiGenerateContent => {
        'systemInstruction': {'parts': [{'text': request.instruction}]},
        'contents': [{'role': 'user', 'parts': [{'text': request.prompt}]}],
        'generationConfig': {
          if (schema != null) 'responseMimeType': 'application/json',
          if (schema != null) 'responseJsonSchema': schema,
        },
      },
      UniversalAiProtocol.cohereChat => {
        'model': request.model, 'stream': false,
        'messages': [
          {'role': 'system', 'content': request.instruction},
          {'role': 'user', 'content': request.prompt},
        ],
        if (schema != null) 'response_format': {'type': 'json_object'},
      },
    };
  }

  String decode(UniversalAiProtocol protocol, Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid AI response');
    Object? text;
    switch (protocol) {
      case UniversalAiProtocol.openAiChatCompletions:
      case UniversalAiProtocol.customOpenAiChatCompletions:
        final choices = raw['choices'];
        if (choices is List && choices.isNotEmpty && choices.first is Map) {
          text = (choices.first as Map)['message'] is Map
              ? ((choices.first as Map)['message'] as Map)['content'] : null;
        }
        break;
      case UniversalAiProtocol.openAiResponses:
        text = raw['output_text'];
        if (text == null && raw['output'] is List) {
          text = _textBlocks((raw['output'] as List).whereType<Map>()
              .expand((item) => item['content'] is List ? item['content'] as List : const []));
        }
        break;
      case UniversalAiProtocol.anthropicMessages:
        text = _textBlocks(raw['content'] is List ? raw['content'] as List : const []);
        break;
      case UniversalAiProtocol.geminiGenerateContent:
        final candidates = raw['candidates'];
        if (candidates is List && candidates.isNotEmpty && candidates.first is Map) {
          final content = (candidates.first as Map)['content'];
          text = content is Map ? _textBlocks(content['parts'] is List ? content['parts'] as List : const []) : null;
        }
        break;
      case UniversalAiProtocol.cohereChat:
        final message = raw['message'];
        text = message is Map ? _textBlocks(message['content'] is List ? message['content'] as List : const []) : raw['text'];
        break;
    }
    if (text is! String || text.trim().isEmpty || text.length > 200000) {
      throw const FormatException('Provider returned no usable text');
    }
    return text.trim();
  }

  static String? _textBlocks(Iterable blocks) {
    final values = <String>[];
    for (final block in blocks) {
      if (block is Map && block['type'] == 'text' && block['text'] is String) {
        values.add(block['text'] as String);
      } else if (block is Map && block['text'] is String) {
        values.add(block['text'] as String);
      }
    }
    return values.isEmpty ? null : values.join('\n');
  }

  Object? parseJson(String text) => jsonDecode(text);
}
