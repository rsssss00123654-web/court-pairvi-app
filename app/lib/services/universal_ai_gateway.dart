import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../utils/secure_settings.dart';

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

enum UniversalAiAuth { bearer, apiKeyHeader, googleApiKeyHeader, customHeader }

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

Object? _readJsonPointer(Object? root, String pointer) {
  if (pointer.isEmpty || pointer.length > 500 || !pointer.startsWith('/')) return null;
  Object? current = root;
  for (final token in pointer.substring(1).split('/')) {
    final key = token.replaceAll('~1', '/').replaceAll('~0', '~');
    if (current is Map) {
      current = current[key];
    } else if (current is List) {
      final index = int.tryParse(key);
      current = index != null && index >= 0 && index < current.length ? current[index] : null;
    } else {
      return null;
    }
  }
  return current;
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
    this.customRequestPath,
    this.customRequestTemplate,
    this.customResponseTextPath,
    this.modelListItemsPath,
    this.modelIdPath,
    this.modelNamePath,
    this.modelCapabilitiesPath,
    this.additionalHeaders = const {},
    this.customAuthHeader,
    this.customAuthPrefix = '',
    this.allowLoopbackHttp = false,
    this.capabilities = const {UniversalAiCapability.text},
    this.verified = false,
  });

  final String id;
  final String name;
  final String baseUrl;
  final UniversalAiProtocol protocol;
  final UniversalAiAuth auth;
  final String? modelListPath;
  /// Custom OpenAI-compatible request path, relative to [baseUrl].
  final String? customRequestPath;
  /// Optional bounded JSON template for custom REST bodies. Dynamic values
  /// are the exact tokens ${model}, ${instruction}, ${prompt}, ${jsonSchema}.
  final String? customRequestTemplate;
  /// RFC 6901 pointer to a text value in a custom REST response.
  final String? customResponseTextPath;
  /// Optional JSON Pointer mappings for non-standard model-list responses.
  final String? modelListItemsPath, modelIdPath, modelNamePath, modelCapabilitiesPath;
  final Map<String, String> additionalHeaders;
  final String? customAuthHeader;
  final String customAuthPrefix;
  final bool allowLoopbackHttp;
  final Set<UniversalAiCapability> capabilities;
  final bool verified;

  Uri rootUri({String? accountId}) {
    if (baseUrl.contains('{account_id}')) {
      if (accountId == null || !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(accountId)) {
        throw const FormatException('A verified account ID is required for this provider');
      }
    }
    final resolvedBase = baseUrl.replaceAll('{account_id}', accountId ?? '');
    final uri = Uri.parse(resolvedBase);
    final loopback = uri.host == '127.0.0.1' || uri.host == '::1';
    final secureRemote = uri.scheme == 'https' && uri.port >= 1 && uri.port <= 65535;
    final localHttp = allowLoopbackHttp && uri.scheme == 'http' && loopback &&
        uri.port >= 1 && uri.port <= 65535;
    if ((!secureRemote && !localHttp) || !uri.hasAuthority || uri.userInfo.isNotEmpty ||
        uri.hasQuery || uri.hasFragment ||
        (!RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(uri.host) && uri.host != '::1') ||
        uri.pathSegments.any((segment) => segment == '.' || segment == '..' ||
            segment.contains('/') || segment.contains('\\'))) {
      throw const FormatException('Provider endpoint must be HTTPS or explicitly approved loopback HTTP');
    }
    return uri;
  }

  Uri endpoint(String model, {String? accountId}) {
    if (protocol == UniversalAiProtocol.geminiGenerateContent &&
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$').hasMatch(model)) {
      throw const FormatException('Invalid Gemini model ID');
    }
    final uri = rootUri(accountId: accountId);
    final path = switch (protocol) {
      UniversalAiProtocol.openAiChatCompletions ||
      UniversalAiProtocol.customOpenAiChatCompletions =>
        protocol == UniversalAiProtocol.customOpenAiChatCompletions
          ? _validatedCustomPath(customRequestPath ?? '/chat/completions')
          : '/chat/completions',
      UniversalAiProtocol.openAiResponses => '/responses',
      UniversalAiProtocol.anthropicMessages => '/messages',
      UniversalAiProtocol.geminiGenerateContent =>
        '/models/${Uri.encodeComponent(model)}:generateContent',
      UniversalAiProtocol.cohereChat => '/v2/chat',
    };
    return uri.replace(path: '${uri.path.replaceFirst(RegExp(r'/+$'), '')}$path');
  }

  static String _validatedCustomPath(String value) {
    if (value.length > 240 || !RegExp(r'^/[A-Za-z0-9_./-]+$').hasMatch(value) ||
        value.split('/').any((segment) => segment == '.' || segment == '..')) {
      throw const FormatException('Invalid custom request path');
    }
    return value;
  }

  Map<String, String> headers(String key) {
    if (key.trim().isEmpty || key.length > 4096 ||
        RegExp(r'[\r\n]').hasMatch(key)) {
      throw const FormatException('Invalid provider credential');
    }
    final customName = customAuthHeader;
    if (auth == UniversalAiAuth.customHeader &&
        (customName == null || !RegExp(r'^[A-Za-z0-9-]{1,80}$').hasMatch(customName) ||
         const {'host', 'content-length', 'transfer-encoding', 'cookie', 'connection',
           'accept', 'content-type', 'accept-encoding', 'proxy-authorization', 'te', 'trailer', 'upgrade'}
             .contains(customName.toLowerCase()) ||
         !const {'', 'Bearer ', 'Token '}.contains(customAuthPrefix))) {
      throw const FormatException('Invalid custom authentication header');
    }
    for (final entry in additionalHeaders.entries) {
      if (!RegExp(r'^[A-Za-z0-9-]+$').hasMatch(entry.key) ||
          RegExp(r'[\r\n]').hasMatch(entry.value) ||
          const {'authorization', 'x-api-key', 'x-goog-api-key', 'host',
            'content-length', 'transfer-encoding', 'cookie'}.contains(entry.key.toLowerCase()) ||
          (auth == UniversalAiAuth.customHeader && entry.key.toLowerCase() == customName!.toLowerCase())) {
        throw const FormatException('Invalid additional provider header');
      }
    }
    return {
      ...additionalHeaders,
      ...switch (auth) {
        UniversalAiAuth.bearer => {'Authorization': 'Bearer $key'},
        UniversalAiAuth.apiKeyHeader => {'x-api-key': key},
        UniversalAiAuth.googleApiKeyHeader => {'x-goog-api-key': key},
        UniversalAiAuth.customHeader => {customName!: '$customAuthPrefix$key'},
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

  /// Conservative, local-only key hinting. Unknown and ambiguous keys return
  /// no result and are never probed against providers. A prefix alone does
  /// not prove that the credential is valid or that the account has access.
  List<UniversalAiProviderDefinition> detectKeyCandidates(String apiKey) {
    if (apiKey.length > 4096 || RegExp(r'[\r\n]').hasMatch(apiKey)) return const [];
    final ids = <String>[];
    if (RegExp(r'^sk-or-v1-[a-f0-9]{64}$').hasMatch(apiKey)) ids.add('openrouter');
    if (apiKey.startsWith('vaaya_sk_') && apiKey.length >= 20) ids.add('vaaya');
    if (apiKey.startsWith('gsk_') && apiKey.length >= 20) ids.add('groq');
    if (apiKey.startsWith('hf_') && apiKey.length >= 20) ids.add('huggingface');
    return List.unmodifiable([
      for (final id in ids) if (_items[id]?.verified == true) _items[id]!,
    ]);
  }

  UniversalAiProviderDefinition? detectUniqueKeyProvider(String apiKey) {
    final matches = detectKeyCandidates(apiKey);
    return matches.length == 1 ? matches.single : null;
  }

  void add(UniversalAiProviderDefinition definition) {
    final id = _validId(definition.id);
    if (_items.containsKey(id)) throw const FormatException('Provider already exists');
    // Custom configuration is always marked unverified until separately
    // tested by the user. It cannot silently inherit a trusted preset status.
    if (definition.verified) throw const FormatException('Custom providers cannot be marked verified');
    definition.rootUri();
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
      auth: UniversalAiAuth.bearer, modelListPath: '/models/user', verified: true,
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
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.vision,
        UniversalAiCapability.structuredOutput, UniversalAiCapability.embeddings},
    ),
    UniversalAiProviderDefinition(
      id: 'cohere', name: 'Cohere', baseUrl: 'https://api.cohere.com',
      protocol: UniversalAiProtocol.cohereChat,
      auth: UniversalAiAuth.bearer, modelListPath: '/v1/models', verified: true,
      capabilities: {UniversalAiCapability.text, UniversalAiCapability.structuredOutput,
        UniversalAiCapability.embeddings, UniversalAiCapability.reranking},
    ),
    UniversalAiProviderDefinition(
      id: 'vaaya', name: 'Vaaya AI', baseUrl: 'https://vaaya.ai/api/llm/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'sybil', name: 'Sybil AI', baseUrl: 'https://api.hub.sybil.com/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'xai', name: 'xAI', baseUrl: 'https://api.x.ai/v1',
      protocol: UniversalAiProtocol.openAiResponses,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'mistral', name: 'Mistral AI', baseUrl: 'https://api.mistral.ai/openai/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'cerebras', name: 'Cerebras', baseUrl: 'https://api.cerebras.ai/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'together', name: 'Together AI', baseUrl: 'https://api.together.ai/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'fireworks', name: 'Fireworks AI', baseUrl: 'https://api.fireworks.ai/inference/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'huggingface', name: 'Hugging Face Inference Providers',
      baseUrl: 'https://router.huggingface.co/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: null, verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'sambanova', name: 'SambaNova', baseUrl: 'https://api.sambanova.ai/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    ),
    UniversalAiProviderDefinition(
      id: 'nvidia_nim', name: 'NVIDIA NIM',
      baseUrl: 'https://integrate.api.nvidia.com/v1',
      protocol: UniversalAiProtocol.openAiChatCompletions,
      auth: UniversalAiAuth.bearer, modelListPath: '/models', verified: true,
    ),
  ];
}

abstract interface class UniversalAiVaultStore {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

class _UniversalAiSecureVaultStore implements UniversalAiVaultStore {
  const _UniversalAiSecureVaultStore();
  @override
  Future<String?> read(String name) => SecureSettings.read(name);
  @override
  Future<void> write(String name, String value) => SecureSettings.write(name, value);
  @override
  Future<void> delete(String name) => SecureSettings.delete(name);
}

/// Unlimited independent key slots backed by encrypted platform storage. Each
/// slot is pinned to a provider ID and exact base URL; editing the destination
/// makes the old credential unavailable until the user saves it again.
class UniversalAiCredentialVault {
  const UniversalAiCredentialVault({this.store = const _UniversalAiSecureVaultStore()});
  final UniversalAiVaultStore store;

  static String _slot(String id) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)) {
      throw const FormatException('Invalid credential slot ID');
    }
    return id;
  }

  static String _keyName(String id) => 'universal_ai_credential_v2_${_slot(id)}';
  static String _bindingName(String id) => 'universal_ai_binding_v2_${_slot(id)}';
  static String _recordName(String id) => 'universal_ai_bound_credential_v4_${_slot(id)}';
  static String _v3RecordName(String id) => 'universal_ai_bound_credential_v3_${_slot(id)}';
  static String _binding(UniversalAiProviderDefinition provider, {String? accountId}) =>
      '${provider.id}\n${provider.rootUri(accountId: accountId)}\n${provider.protocol.name}\n'
      '${provider.customRequestPath ?? ''}';
  static String _legacyBinding(UniversalAiProviderDefinition provider, {String? accountId}) =>
      '${provider.id}\n${provider.rootUri(accountId: accountId)}';

  Future<void> save({required String slotId,
      required UniversalAiProviderDefinition provider, required String apiKey,
      String? accountId}) async {
    if (apiKey.trim().length < 12 || apiKey.length > 4096 ||
        !RegExp(r'^[!-~]+$').hasMatch(apiKey)) {
      throw const FormatException('Invalid API key format');
    }
    final binding = _binding(provider, accountId: accountId);
    // Store the binding and key as one encrypted value. Two separate writes can
    // associate the previous key with a new host if the second write fails.
    await store.write(_recordName(slotId), jsonEncode({'binding': binding, 'key': apiKey}));
  }

  Future<String?> read({required String slotId,
      required UniversalAiProviderDefinition provider, String? accountId}) async {
    final expected = _binding(provider, accountId: accountId);
    final record = await store.read(_recordName(slotId));
    String? key;
    if (record != null) {
      try {
        final value = jsonDecode(record);
        if (value is! Map || value['binding'] != expected || value['key'] is! String) return null;
        key = value['key'] as String;
      } on FormatException {
        return null;
      }
    } else {
      final v3 = await store.read(_v3RecordName(slotId));
      if (v3 != null) {
        try {
          final value = jsonDecode(v3);
          if (value is! Map || value['binding'] != _legacyBinding(provider, accountId: accountId) ||
              value['key'] is! String || provider.customRequestPath != null) return null;
          key = value['key'] as String;
        } on FormatException { return null; }
      } else {
        // Read existing v2 slots without changing or deleting user data.
        if (await store.read(_bindingName(slotId)) != _legacyBinding(provider, accountId: accountId) ||
            provider.customRequestPath != null) return null;
        key = await store.read(_keyName(slotId));
      }
    }
    return key != null && key.length <= 4096 && RegExp(r'^[!-~]{12,4096}$').hasMatch(key)
        ? key : null;
  }

  Future<void> remove(String slotId) async {
    // Invalidate legacy bindings first so interrupted deletion cannot revive
    // an obsolete credential after the current record is removed.
    await store.delete(_bindingName(slotId));
    await store.delete(_v3RecordName(slotId));
    await store.delete(_recordName(slotId));
    await store.delete(_keyName(slotId));
  }
}

/// A bounded in-memory upload; never included in logs or persisted settings.
class UniversalAiDocument {
  UniversalAiDocument({required this.mimeType, required List<int> bytes,
      required this.pages}) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
  final String mimeType;
  final Uint8List bytes;
  final int pages;
}

class UniversalAiRequest {
  const UniversalAiRequest({required this.model, required this.instruction,
    required this.prompt, this.jsonSchema, this.documents = const []});
  final String model;
  final String instruction;
  final String prompt;
  final Map<String, Object?>? jsonSchema;
  final List<UniversalAiDocument> documents;
}

/// Numeric provider quota metadata; it is advisory, scoped to the credential
/// slot by the caller, and is not a price or billing estimate.
class UniversalAiQuotaSnapshot {
  const UniversalAiQuotaSnapshot({this.requestLimit, this.requestsRemaining,
    this.tokenLimit, this.tokensRemaining});
  final int? requestLimit, requestsRemaining, tokenLimit, tokensRemaining;

  static UniversalAiQuotaSnapshot? fromHeaders(Map<String, List<String>> headers) {
    final normalized = headers.map((name, values) => MapEntry(name.toLowerCase(), values));
    String? header(String name) {
      final values = normalized[name];
      if (values == null || values.isEmpty) return null;
      final distinct = values.map((value) => value.trim()).toSet();
      return distinct.length == 1 ? distinct.single : null;
    }
    int? parse(String? raw) {
      if (raw == null || !RegExp(r'^\d{1,12}$').hasMatch(raw.trim())) return null;
      final value = int.tryParse(raw.trim());
      return value != null && value <= 1000000000000 ? value : null;
    }
    final requestLimit = parse(header('x-ratelimit-limit-requests') ?? header('anthropic-ratelimit-requests-limit'));
    final requestsRemaining = parse(header('x-ratelimit-remaining-requests') ?? header('anthropic-ratelimit-requests-remaining'));
    final tokenLimit = parse(header('x-ratelimit-limit-tokens') ?? header('anthropic-ratelimit-tokens-limit'));
    final tokensRemaining = parse(header('x-ratelimit-remaining-tokens') ?? header('anthropic-ratelimit-tokens-remaining'));
    final badRequests = requestLimit != null && requestsRemaining != null && requestsRemaining > requestLimit;
    final badTokens = tokenLimit != null && tokensRemaining != null && tokensRemaining > tokenLimit;
    final value = UniversalAiQuotaSnapshot(
      requestLimit: badRequests ? null : requestLimit,
      requestsRemaining: badRequests ? null : requestsRemaining,
      tokenLimit: badTokens ? null : tokenLimit,
      tokensRemaining: badTokens ? null : tokensRemaining,
    );
    return value.requestLimit == null && value.requestsRemaining == null &&
        value.tokenLimit == null && value.tokensRemaining == null ? null : value;
  }
}

class UniversalAiHttpResponse {
  const UniversalAiHttpResponse(this.statusCode, this.body, {this.retryAfter, this.quota});
  final int statusCode;
  final List<int> body;
  /// Retry-After is retained for cooldown handling; arbitrary headers are not.
  final String? retryAfter;
  final UniversalAiQuotaSnapshot? quota;
}

abstract interface class UniversalAiTransport {
  Future<UniversalAiHttpResponse> send({
    required String method,
    required Uri endpoint,
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    required int maxResponseBytes,
  });
}

/// Optional stronger cancellation contract for transports that can abort IO.
abstract interface class UniversalAiCancelableTransport implements UniversalAiTransport {
  Future<UniversalAiHttpResponse> sendCancelable({
    required String method,
    required Uri endpoint,
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    required int maxResponseBytes,
    required UniversalAiRunCancellation cancellation,
  });
}

class UniversalAiException implements Exception {
  const UniversalAiException(this.message, this.statusCode,
    {this.retryAfter, this.retryAfterRequiresReset = false});
  final String message;
  final int? statusCode;
  final Duration? retryAfter;
  /// A very long server delay is never truncated into an earlier retry.
  final bool retryAfterRequiresReset;
  @override
  String toString() => message;
}

/// Provider-reported usage only. Missing token data stays absent; no estimates
/// or price inference are made from request size.
class UniversalAiTokenUsage {
  const UniversalAiTokenUsage({this.inputTokens, this.outputTokens});
  final int? inputTokens, outputTokens;
}

/// Provider/key health metadata only; never stores credentials or response bodies.
/// Cooldowns are persisted separately from model usage counters.
class UniversalAiHealth {
  UniversalAiHealth({DateTime Function()? clock, this.store}) : _clock = clock ?? DateTime.now;
  // Settings revalidation and execution must see the same in-memory status.
  static final _shared = Expando<UniversalAiHealth>();
  static UniversalAiHealth shared({UniversalAiVaultStore? store}) {
    final scope = store ?? const _UniversalAiSecureVaultStore();
    return _shared[scope] ??= UniversalAiHealth(store: scope);
  }
  final DateTime Function() _clock;
  final UniversalAiVaultStore? store;
  final Map<String, DateTime> _cooldowns = {};
  final Map<String, int> _failures = {};
  final Set<String> _invalidCredentials = {};
  bool _credentialOverflow = false;
  DateTime? _overflowUntil;
  Future<void>? _restorePending;
  Future<void>? _persistPending;
  static const _storageKey = 'universal_ai_health_v1';

  Future<void> restore() => _restorePending ??= _restore();

  Future<void> _restore() async {
    try {
      final raw = await (store?.read(_storageKey) ?? SecureSettings.read(_storageKey))
        .timeout(const Duration(seconds: 2));
      if (raw == null || utf8.encode(raw).length > 300000) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != 1 ||
          decoded['cooldowns'] is! Map || decoded['invalidCredentials'] is! List) return;
      for (final entry in (decoded['cooldowns'] as Map).entries.take(200)) {
        if (entry.key is! String || entry.value is! String || entry.key.length > 500) continue;
        final deadline = DateTime.tryParse(entry.value as String);
        if (deadline != null && _clock().isBefore(deadline)) _cooldowns[entry.key as String] = deadline;
      }
      for (final id in (decoded['invalidCredentials'] as List).take(200)) {
        if (id is String && id.length <= 600) _invalidCredentials.add(id);
      }
    } catch (_) { /* stale/corrupt metadata must not block offline or cloud use */ }
  }

  Future<void> persist() async {
    final previous = _persistPending;
    final done = Completer<void>();
    _persistPending = done.future;
    if (previous != null) await previous;
    try {
    final now = _clock();
    _cooldowns.removeWhere((_, deadline) => !now.isBefore(deadline));
    final json = jsonEncode({'version': 1,
      'cooldowns': {for (final entry in _cooldowns.entries.take(200))
        entry.key: entry.value.toUtc().toIso8601String()},
      'invalidCredentials': _invalidCredentials.take(200).toList()});
    try { await (store?.write(_storageKey, json) ?? SecureSettings.write(_storageKey, json))
        .timeout(const Duration(seconds: 2)); }
    catch (_) { /* health persistence is best-effort and never stores secrets */ }
    } finally {
      done.complete();
      if (identical(_persistPending, done.future)) _persistPending = null;
    }
  }

  bool available(String providerEndpoint) {
    if (_overflowUntil != null && _clock().isBefore(_overflowUntil!)) return false;
    final deadline = _cooldowns[providerEndpoint];
    if (deadline == null) return true;
    if (!_clock().isBefore(deadline)) {
      _cooldowns.remove(providerEndpoint);
      return true;
    }
    return false;
  }

  bool credentialAvailable(String credentialId) =>
      !_credentialOverflow && !_invalidCredentials.contains(credentialId);

  void invalidateCredential(String credentialId) {
    if (_invalidCredentials.length >= 10000 && !_invalidCredentials.contains(credentialId)) {
      _credentialOverflow = true;
    } else {
      _invalidCredentials.add(credentialId);
    }
  }

  /// Call only after an explicit credential update or revalidation.
  void resetCredential(String credentialId) => _invalidCredentials.remove(credentialId);

  void success(String providerEndpoint) {
    _failures.remove(providerEndpoint);
  }

  void failure(String providerEndpoint, UniversalAiException error) {
    if (error.statusCode == 429 || (error.statusCode == 503 &&
        (error.retryAfter != null || error.retryAfterRequiresReset))) {
      _setCooldown(providerEndpoint, error.retryAfter ?? const Duration(seconds: 60),
        untilReset: error.retryAfterRequiresReset);
    } else if (error.statusCode != null && error.statusCode! >= 500) {
      if (_failures.length >= 10000 && !_failures.containsKey(providerEndpoint)) return;
      final failures = (_failures[providerEndpoint] ?? 0) + 1;
      _failures[providerEndpoint] = failures;
      if (failures >= 3) {
        _setCooldown(providerEndpoint, error.retryAfter ?? const Duration(seconds: 60),
          untilReset: error.retryAfterRequiresReset);
        _failures.remove(providerEndpoint);
      }
    }
  }

  void _setCooldown(String providerEndpoint, Duration duration, {bool untilReset = false}) {
    final seconds = duration.inSeconds.clamp(1, 31536000).toInt();
    final next = untilReset || duration.inSeconds > 31536000
        ? DateTime.utc(9999) : _clock().add(Duration(seconds: seconds));
    if (_cooldowns.length >= 10000 && !_cooldowns.containsKey(providerEndpoint)) {
      _cooldowns.removeWhere((_, deadline) => !_clock().isBefore(deadline));
      if (_cooldowns.length >= 10000) {
        // Fail closed if the bounded map is full of active cooldowns.
        if (_overflowUntil == null || next.isAfter(_overflowUntil!)) _overflowUntil = next;
        return;
      }
    }
    final existing = _cooldowns[providerEndpoint];
    if (existing == null || next.isAfter(existing)) _cooldowns[providerEndpoint] = next;
  }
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
    int maxRequestBytes = 1000000,
    int maxResponseBytes = 1000000,
    UniversalAiRunCancellation? cancellation,
    void Function(UniversalAiTokenUsage usage)? onUsage,
    void Function(UniversalAiQuotaSnapshot quota)? onQuota,
    Future<void> Function()? beforeAttempt,
    // Count each attempted request, including a retry. Reported token usage
    // is separate telemetry, not a monetary charge or spending control.
  }) async {
    if (timeout <= Duration.zero || maxRequestBytes < 1 || maxResponseBytes < 1) {
      throw ArgumentError('Invalid local request limits');
    }
    final endpoint = provider.endpoint(request.model, accountId: accountId);
    if (request.documents.isNotEmpty && !const {'openai', 'gemini', 'anthropic', 'openrouter'}.contains(provider.id)) {
      throw const FormatException('Direct document upload is not verified for this provider');
    }
    final payload = adapter.encode(provider.protocol, request,
      customRequestTemplate: provider.customRequestTemplate);
    if (provider.id == 'openrouter' && provider.verified) {
      // Preserve the existing OpenRouter privacy policy when migrating text
      // requests to the gateway. Model availability may be narrower.
      payload['provider'] = {'data_collection': 'deny', 'zdr': true, 'require_parameters': true};
      if (request.documents.any((doc) => doc.mimeType == 'application/pdf')) {
        // Do not silently fall back to a separately billed external OCR engine.
        payload['plugins'] = [{'id': 'file-parser', 'pdf': {'engine': 'native'}}];
      }
    }
    cancellation?.throwIfCancelled();
    final headers = {...provider.headers(apiKey), 'Accept': 'application/json'};
    final body = utf8.encode(jsonEncode(payload));
    if (body.length > maxRequestBytes) {
      throw const UniversalAiException('Provider request exceeded the local size limit.', null);
    }
    UniversalAiHttpResponse response;
    // Retry only an explicit HTTP 429 rejection, where the server has told us
    // this attempt was not accepted. Never replay after a timeout, socket
    // failure, or 5xx because the remote side may already have processed it.
    for (var attempt = 0;; attempt++) {
      cancellation?.throwIfCancelled();
      try {
        if (beforeAttempt != null) await beforeAttempt();
        cancellation?.throwIfCancelled();
        final pending = cancellation != null && transport is UniversalAiCancelableTransport
            ? transport.sendCancelable(method: 'POST', endpoint: endpoint, headers: headers,
                body: body, timeout: timeout, maxResponseBytes: maxResponseBytes,
                cancellation: cancellation)
            : transport.send(method: 'POST', endpoint: endpoint, headers: headers,
                body: body, timeout: timeout, maxResponseBytes: maxResponseBytes);
        response = await (cancellation?.wait(pending.timeout(timeout)) ?? pending.timeout(timeout));
      } on TimeoutException {
        cancellation?.throwIfCancelled();
        throw const UniversalAiException('Provider connection timed out.', 503);
      } on IOException {
        cancellation?.throwIfCancelled();
        throw const UniversalAiException('Provider connection failed.', 503);
      }
      cancellation?.throwIfCancelled();
      if (response.quota != null) onQuota?.call(response.quota!);
      if (response.statusCode >= 200 && response.statusCode < 300) break;
      try {
        _checkStatus(response);
      } on UniversalAiException catch (error) {
        if (error.statusCode != 429 || attempt >= 2 || error.retryAfterRequiresReset) rethrow;
        final exponentialMs = 200 * (1 << attempt);
        final serverMs = error.retryAfter?.inMilliseconds;
        final baseMs = serverMs ?? exponentialMs;
        // A Retry-After is never shortened. Long waits are surfaced to the
        // caller/cooldown tracker instead of sleeping or retrying early.
        if (baseMs > 2000) rethrow;
        final jitterMs = (DateTime.now().microsecondsSinceEpoch.abs() % 101);
        final delayMs = (baseMs + jitterMs).clamp(1, 2000).toInt();
        final backoff = Future<void>.delayed(Duration(milliseconds: delayMs));
        if (cancellation == null) {
          await backoff;
        } else {
          await cancellation.wait(backoff);
        }
      }
    }
    if (response.body.length > maxResponseBytes) {
      throw const UniversalAiException('Provider response exceeded the local size limit.', null);
    }
    _checkStatus(response);
    try {
      final decoded = jsonDecode(utf8.decode(response.body, allowMalformed: false));
      final usage = _reportedUsage(provider.protocol, decoded);
      if (usage != null) onUsage?.call(usage);
      return adapter.decode(provider.protocol, decoded,
        customResponseTextPath: provider.customResponseTextPath);
    } on FormatException {
      throw const UniversalAiException('Provider returned an invalid response.', null);
    }
  }

  static UniversalAiTokenUsage? _reportedUsage(UniversalAiProtocol protocol, Object? raw) {
    if (raw is! Map) return null;
    final usage = switch (protocol) {
      UniversalAiProtocol.geminiGenerateContent => raw['usageMetadata'],
      UniversalAiProtocol.cohereChat => raw['usage'] is Map
        ? (raw['usage'] as Map)['tokens'] ?? raw['usage'] : null,
      _ => raw['usage'],
    };
    if (usage is! Map) return null;
    int? count(List<String> keys) {
      for (final key in keys) {
        final value = usage[key];
        if (value is int && value >= 0 && value <= 1000000000) return value;
      }
      return null;
    }
    final input = count(const ['prompt_tokens', 'input_tokens', 'promptTokenCount']);
    final output = count(const ['completion_tokens', 'output_tokens', 'candidatesTokenCount']);
    return input == null && output == null ? null
      : UniversalAiTokenUsage(inputTokens: input, outputTokens: output);
  }

  Future<List<UniversalAiModelDefinition>> discoverModels({
    required UniversalAiProviderDefinition provider,
    required String apiKey,
    required UniversalAiTransport transport,
    String? accountId,
    Duration timeout = const Duration(seconds: 45),
    int maxResponseBytes = 1000000,
  }) async {
    final relativePath = provider.modelListPath;
    if (relativePath == null) {
      throw const UniversalAiException('This provider does not expose a verified model-list endpoint.', null);
    }
    final base = provider.rootUri(accountId: accountId);
    final endpoint = base.replace(path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}$relativePath');
    if (provider.protocol == UniversalAiProtocol.geminiGenerateContent ||
        (provider.id == 'anthropic' && provider.verified &&
         provider.protocol == UniversalAiProtocol.anthropicMessages) ||
        (provider.id == 'cohere' && provider.verified &&
         provider.protocol == UniversalAiProtocol.cohereChat)) {
      return _discoverPaginatedModels(provider, apiKey, transport, endpoint, timeout, maxResponseBytes);
    }
    final response = await transport.send(
      method: 'GET', endpoint: endpoint, headers: provider.headers(apiKey),
      body: const [], timeout: timeout, maxResponseBytes: maxResponseBytes,
    ).timeout(timeout);
    if (response.body.length > maxResponseBytes) {
      throw const UniversalAiException('Model catalog exceeded the local size limit.', null);
    }
    _checkStatus(response);
    final decoded = jsonDecode(utf8.decode(response.body, allowMalformed: false));
    final models = <UniversalAiModelDefinition>[];
    {
      final values = provider.modelListItemsPath == null
          ? (decoded is Map ? (decoded['data'] ?? decoded['models']) : null)
          : _readJsonPointer(decoded, provider.modelListItemsPath!);
      if (values is! List) {
        throw const UniversalAiException('Provider returned an invalid model catalog.', null);
      }
      for (final item in values) {
        if (item is! Map) continue;
        final id = provider.modelIdPath == null
            ? (item['id'] ?? item['name']) : _readJsonPointer(item, provider.modelIdPath!);
        if (id is! String || !_validModelId(id)) continue;
        final name = provider.modelNamePath == null
            ? (item['display_name'] ?? item['displayName'] ?? item['name'] ?? id)
            : _readJsonPointer(item, provider.modelNamePath!) ?? id;
        models.add(UniversalAiModelDefinition(
          id: id, displayName: name is String && name.length <= 160 ? name : id,
          capabilities: provider.modelCapabilitiesPath != null
              ? _mappedCapabilities(_readJsonPointer(item, provider.modelCapabilitiesPath!))
              : provider.id == 'openrouter' && provider.verified
                  ? _openRouterCapabilities(item)
                  : provider.id == 'deepseek' && provider.verified
                      ? _modalityCapabilities(item) : null,
        ));
      }
    }
    final distinct = <String, UniversalAiModelDefinition>{};
    for (final model in models) {
      distinct.putIfAbsent(model.id, () => model);
    }
    if (distinct.length > 5000) {
      throw const UniversalAiException('Provider model catalog is too large.', null);
    }
    return List.unmodifiable(distinct.values);
  }

  Future<List<UniversalAiModelDefinition>> _discoverPaginatedModels(
      UniversalAiProviderDefinition provider, String apiKey, UniversalAiTransport transport,
      Uri endpoint, Duration timeout, int maxResponseBytes) async {
    final models = <String, UniversalAiModelDefinition>{};
    final seenTokens = <String>{};
    final gemini = provider.protocol == UniversalAiProtocol.geminiGenerateContent;
    final anthropic = provider.protocol == UniversalAiProtocol.anthropicMessages;
    String? pageToken;
    for (var page = 0; page < 10; page++) {
      final uri = endpoint.replace(queryParameters: {
        if (gemini) 'pageSize': '100' else if (anthropic) 'limit': '100' else 'page_size': '1000',
        if (pageToken != null) (gemini ? 'pageToken' : anthropic ? 'after_id' : 'page_token'): pageToken,
      });
      final response = await transport.send(method: 'GET', endpoint: uri,
        headers: provider.headers(apiKey), body: const [], timeout: timeout,
        maxResponseBytes: maxResponseBytes).timeout(timeout);
      if (response.body.length > maxResponseBytes) {
        throw const UniversalAiException('Model catalog exceeded the local size limit.', null);
      }
      _checkStatus(response);
      final decoded = jsonDecode(utf8.decode(response.body, allowMalformed: false));
      if (decoded is! Map || decoded[anthropic ? 'data' : 'models'] is! List) {
        throw const UniversalAiException('Provider returned an invalid model catalog.', null);
      }
      for (final item in decoded[anthropic ? 'data' : 'models'] as List) {
        if (anthropic) {
          if (item is! Map || item['id'] is! String) continue;
          final id = item['id'] as String;
          final label = item['display_name'] is String && (item['display_name'] as String).length <= 160
              ? item['display_name'] as String : id;
          if (_validModelId(id)) models.putIfAbsent(id, () => UniversalAiModelDefinition(
            id: id, displayName: label));
          continue;
        }
        if (item is! Map || item['name'] is! String) continue;
        final methods = item[gemini ? 'supportedGenerationMethods' : 'endpoints'];
        if (methods is! List || !methods.contains(gemini ? 'generateContent' : 'chat')) continue;
        final id = gemini ? (item['name'] as String).replaceFirst(RegExp(r'^models/'), '')
            : item['name'] as String;
        if (gemini && !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$').hasMatch(id)) continue;
        final label = gemini && item['displayName'] is String && (item['displayName'] as String).length <= 160
            ? item['displayName'] as String : id;
        if (_validModelId(id)) models.putIfAbsent(id, () => UniversalAiModelDefinition(
          id: id, displayName: label, capabilities: const {UniversalAiCapability.text}));
      }
      if (models.length > 5000) {
        throw const UniversalAiException('Provider model catalog is too large.', null);
      }
      if (anthropic && decoded['has_more'] != null && decoded['has_more'] is! bool) {
        throw const UniversalAiException('Provider returned invalid catalog pagination.', null);
      }
      final next = anthropic ? (decoded['has_more'] == true ? decoded['last_id'] : null)
          : decoded[gemini ? 'nextPageToken' : 'next_page_token'];
      if (anthropic && decoded['has_more'] == true && (next == null || next == '')) {
        throw const UniversalAiException('Provider returned invalid catalog pagination.', null);
      }
      if (next == null || next == '') return List.unmodifiable(models.values);
      if (next is! String || next.length > 512 || !seenTokens.add(next)) {
        throw const UniversalAiException('Provider returned invalid catalog pagination.', null);
      }
      pageToken = next;
    }
    throw const UniversalAiException('Provider model catalog has too many pages.', null);
  }

  static bool _validModelId(String value) => value.isNotEmpty && value.length <= 200 &&
      RegExp(r'^[a-zA-Z0-9_@./:+-]+$').hasMatch(value);

  /// OpenRouter's documented account catalog carries typed architecture
  /// metadata. Only exact modality values are trusted; names/descriptions are
  /// intentionally not used to infer support.
  static Set<UniversalAiCapability>? _openRouterCapabilities(Map item) {
    final architecture = item['architecture'];
    if (architecture is! Map) return null;
    return _modalityCapabilities(architecture);
  }

  /// DeepSeek and OpenRouter document these exact modality fields. Missing
  /// metadata remains unknown rather than being inferred from a model name.
  static Set<UniversalAiCapability>? _modalityCapabilities(Map item) {
    final rawInput = item['input_modalities'];
    final rawOutput = item['output_modalities'];
    final inputs = rawInput is List ? rawInput.whereType<String>().toSet() : <String>{};
    final outputs = rawOutput is List ? rawOutput.whereType<String>().toSet() : <String>{};
    if (inputs.isEmpty || outputs.isEmpty) return null;
    final capabilities = <UniversalAiCapability>{};
    if (inputs.contains('text') && outputs.contains('text')) {
      capabilities.add(UniversalAiCapability.text);
    }
    if (inputs.contains('image') && outputs.contains('text')) {
      capabilities.add(UniversalAiCapability.vision);
    }
    return Set.unmodifiable(capabilities);
  }

  static Set<UniversalAiCapability>? _mappedCapabilities(Object? raw) {
    if (raw is! List) return null;
    final result = <UniversalAiCapability>{};
    for (final value in raw) {
      if (value is! String) continue;
      final matches = UniversalAiCapability.values.where((item) => item.name == value);
      if (matches.length == 1) result.add(matches.single);
    }
    return result.isEmpty ? null : Set.unmodifiable(result);
  }

  static ({Duration? delay, bool requiresReset}) _parseRetryAfter(String? value, {DateTime? now}) {
    if (value == null) return (delay: null, requiresReset: false);
    if (value.length > 80) return (delay: null, requiresReset: true);
    final seconds = int.tryParse(value.trim());
    int delay;
    if (seconds != null) {
      delay = seconds;
    } else {
      try {
        delay = HttpDate.parse(value).difference(now ?? DateTime.now().toUtc()).inSeconds;
      } catch (_) {
        // An all-digit value too large for an integer represents a long delay.
        return (delay: null, requiresReset: RegExp(r'^\d+$').hasMatch(value.trim()));
      }
    }
    if (delay < 0) return (delay: Duration.zero, requiresReset: false);
    if (delay > 31536000) return (delay: null, requiresReset: true);
    return (delay: Duration(seconds: delay), requiresReset: false);
  }

  static void _checkStatus(UniversalAiHttpResponse response) {
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      final message = switch (status) {
        400 => 'Provider rejected the request or model parameters.',
        401 => 'Provider credentials were rejected.',
        403 => 'Provider permission or model access was denied.',
        404 => 'Provider endpoint or model was not found.',
        429 => 'Provider rate limit or quota was reached.',
        >= 500 => 'Provider is temporarily unavailable.',
        _ => 'Provider request failed.',
      };
      final retry = status == 429 || status == 503
          ? _parseRetryAfter(response.retryAfter) : (delay: null, requiresReset: false);
      throw UniversalAiException(message, status,
        retryAfter: retry.delay, retryAfterRequiresReset: retry.requiresReset);
    }
  }
}

/// Plain `dart:io` implementation with redirects disabled and a strict body cap.
class UniversalAiIoTransport implements UniversalAiCancelableTransport {
  const UniversalAiIoTransport();

  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) => _send(method: method,
        endpoint: endpoint, headers: headers, body: body, timeout: timeout,
        maxResponseBytes: maxResponseBytes);

  @override
  Future<UniversalAiHttpResponse> sendCancelable({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes,
      required UniversalAiRunCancellation cancellation}) => _send(method: method,
        endpoint: endpoint, headers: headers, body: body, timeout: timeout,
        maxResponseBytes: maxResponseBytes, cancellation: cancellation);

  Future<UniversalAiHttpResponse> _send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes,
      UniversalAiRunCancellation? cancellation}) async {
    cancellation?.throwIfCancelled();
    final client = HttpClient()..connectionTimeout = timeout;
    final unlisten = cancellation?.onCancel(() => client.close(force: true));
    final timeoutTimer = Timer(timeout, () => client.close(force: true));
    try {
      final request = await client.openUrl(method, endpoint).timeout(timeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (method == 'POST') {
        request.headers.contentType = ContentType.json;
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw const UniversalAiException('Provider response exceeded the local size limit.', null);
        }
        bytes.add(chunk);
      }
      final quotaHeaders = <String, List<String>>{};
      for (final name in const [
        'x-ratelimit-limit-requests', 'x-ratelimit-remaining-requests',
        'x-ratelimit-limit-tokens', 'x-ratelimit-remaining-tokens',
        'anthropic-ratelimit-requests-limit', 'anthropic-ratelimit-requests-remaining',
        'anthropic-ratelimit-tokens-limit', 'anthropic-ratelimit-tokens-remaining',
      ]) {
        final values = response.headers[name];
        if (values != null) quotaHeaders[name] = values;
      }
      return UniversalAiHttpResponse(response.statusCode, bytes.takeBytes(),
        retryAfter: response.headers['retry-after']?.firstOrNull,
        quota: UniversalAiQuotaSnapshot.fromHeaders(quotaHeaders));
    } finally {
      timeoutTimer.cancel();
      unlisten?.call();
      client.close(force: true);
    }
  }
}

class UniversalAiModelDefinition {
  const UniversalAiModelDefinition({required this.id, required this.displayName, this.capabilities});
  final String id;
  final String displayName;
  /// Null means the provider did not supply enough typed metadata to verify.
  final Set<UniversalAiCapability>? capabilities;
}

enum UniversalAiExecutionMode { single, fallback, parallel, combined }

class UniversalAiTarget {
  const UniversalAiTarget({required this.providerId, required this.modelId,
    this.credentialSlotId = ''});
  final String providerId;
  final String modelId;
  /// Distinguishes separately authorized credentials for the same model.
  /// Selection is not permission to bypass provider rate limits or quotas.
  final String credentialSlotId;
  String get key => jsonEncode([providerId, modelId, credentialSlotId]);
}

class UniversalAiRunCancellation {
  final Completer<void> _done = Completer<void>();
  final Set<void Function()> _listeners = {};
  bool get isCancelled => _done.isCompleted;
  void cancel() {
    if (isCancelled) return;
    _done.complete();
    for (final listener in List<void Function()>.of(_listeners)) {
      try { listener(); } catch (_) { /* cancellation must continue */ }
    }
    _listeners.clear();
  }

  void Function() onCancel(void Function() listener) {
    if (isCancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void throwIfCancelled() {
    if (isCancelled) {
      throw const UniversalAiException('Execution cancelled.', null);
    }
  }

  Future<T> wait<T>(Future<T> pending) => Future.any<T>([
    pending,
    _done.future.then<T>((_) => throw const UniversalAiException('Execution cancelled.', null)),
  ]);
}

class UniversalAiRunResult<T> {
  const UniversalAiRunResult({required this.target, this.value, this.error});
  final UniversalAiTarget target;
  final T? value;
  final Object? error;
  bool get succeeded => value != null && error == null;
}

class UniversalAiExecutionOutcome<T> {
  const UniversalAiExecutionOutcome({required this.results, this.selected, this.combined, this.offline});
  final List<UniversalAiRunResult<T>> results;
  final T? selected;
  final T? combined;
  /// Local-only result, present only if the caller explicitly provides one.
  final T? offline;
  int get successCount => results.where((item) => item.succeeded).length;
  int get failureCount => results.where((item) => !item.succeeded).length;
}

/// Executes a dynamic list of provider/model targets. Network work is bounded
/// independently from selection count. Callers must validate every model
/// response (for Court Pairvi, with the source-evidence decoder) before a
/// value can be selected or combined.
class UniversalAiExecution {
  const UniversalAiExecution();

  Future<UniversalAiExecutionOutcome<T>> run<T>({
    required UniversalAiExecutionMode mode,
    required List<UniversalAiTarget> targets,
    List<UniversalAiTarget> replacementTargets = const [],
    required Future<String> Function(UniversalAiTarget, UniversalAiRunCancellation) execute,
    required FutureOr<T?> Function(UniversalAiTarget, String) validate,
    required num Function(T) score,
    FutureOr<T?> Function(List<T>)? combine,
    UniversalAiRunCancellation? cancellation,
    int concurrencyLimit = 3,
    void Function(int completed, int total, UniversalAiRunResult<T> result)? onProgress,
    bool Function(UniversalAiRunResult<T> result)? shouldContinueFallback,
  }) async {
    if (targets.isEmpty || concurrencyLimit < 1 || concurrencyLimit > 64) {
      throw ArgumentError('Select eligible targets and a concurrency limit from 1 to 64.');
    }
    final unique = <String>{};
    for (final target in [...targets, ...replacementTargets]) {
      if (target.providerId.isEmpty || target.modelId.isEmpty ||
          target.providerId.contains('\u0000') || target.modelId.contains('\u0000') ||
          target.credentialSlotId.contains('\u0000') ||
          !unique.add(target.key)) {
        throw ArgumentError('Provider/model targets must be nonempty and unique.');
      }
    }
    if (replacementTargets.isNotEmpty && mode != UniversalAiExecutionMode.parallel) {
      throw ArgumentError('Replacement targets require parallel mode.');
    }
    final token = cancellation ?? UniversalAiRunCancellation();
    final selectedTargets = mode == UniversalAiExecutionMode.single
        ? targets.take(1).toList() : targets;
    final results = <UniversalAiRunResult<T>>[];
    var completed = 0;

    Future<UniversalAiRunResult<T>> invoke(UniversalAiTarget target) async {
      try {
        token.throwIfCancelled();
        final text = await token.wait(execute(target, token));
        token.throwIfCancelled();
        final value = await validate(target, text);
        if (value == null) {
          return UniversalAiRunResult(target: target,
            error: const UniversalAiException('Response failed local validation.', null));
        }
        return UniversalAiRunResult(target: target, value: value);
      } catch (error) {
        return UniversalAiRunResult(target: target, error: error);
      }
    }

    if (mode == UniversalAiExecutionMode.single || mode == UniversalAiExecutionMode.fallback) {
      for (final target in selectedTargets) {
        final result = await invoke(target);
        results.add(result);
        onProgress?.call(++completed, selectedTargets.length, result);
        if (mode == UniversalAiExecutionMode.single || result.succeeded || token.isCancelled ||
            (shouldContinueFallback != null && !shouldContinueFallback(result))) break;
      }
    } else {
      final slots = List<UniversalAiRunResult<T>?>.filled(selectedTargets.length, null);
      var next = 0;
      Future<void> worker() async {
        while (true) {
          if (token.isCancelled) return;
          final index = next++;
          if (index >= selectedTargets.length) return;
          final result = await invoke(selectedTargets[index]);
          slots[index] = result;
          onProgress?.call(++completed, selectedTargets.length, result);
        }
      }
      await Future.wait(List.generate(
        selectedTargets.length < concurrencyLimit ? selectedTargets.length : concurrencyLimit,
        (_) => worker(),
      ));
      for (final result in slots) {
        if (result != null) results.add(result);
      }
      // Replacement candidates are a separately consented reserve pool. They
      // are contacted only to replace a failed/invalid primary result and are
      // never mixed into the regular parallel fan-out.
      var nextReplacement = 0;
      for (final result in slots) {
        if (result == null || result.succeeded || token.isCancelled) continue;
        while (nextReplacement < replacementTargets.length && !token.isCancelled) {
          final replacement = await invoke(replacementTargets[nextReplacement++]);
          results.add(replacement);
          completed++;
          onProgress?.call(completed.clamp(0, selectedTargets.length).toInt(),
            selectedTargets.length, replacement);
          if (replacement.succeeded) break;
        }
      }
    }

    final successes = results.where((item) => item.succeeded).toList();
    final values = successes.map((item) => item.value as T).toList();
    T? selected;
    T? combined;
    if (mode == UniversalAiExecutionMode.parallel && values.isNotEmpty) {
      var best = values.first;
      for (final candidate in values.skip(1)) {
        if (score(candidate) > score(best)) best = candidate;
      }
      selected = best;
    } else if (mode == UniversalAiExecutionMode.single || mode == UniversalAiExecutionMode.fallback) {
      selected = values.isEmpty ? null : values.first;
    } else if (mode == UniversalAiExecutionMode.combined && values.isNotEmpty) {
      if (combine == null) throw ArgumentError('Combined mode requires a validation-aware combiner.');
      combined = await combine(List.unmodifiable(values));
    }
    return UniversalAiExecutionOutcome(
      results: List.unmodifiable(results), selected: selected, combined: combined,
    );
  }
}

/// Converts normalized tasks to/from documented provider wire envelopes.
/// Returned text remains untrusted and must be passed through the app decoder.
class UniversalAiProtocolAdapter {
  const UniversalAiProtocolAdapter();

  Map<String, Object?> encode(UniversalAiProtocol protocol, UniversalAiRequest request,
      {String? customRequestTemplate}) {
    if (request.model.isEmpty || request.model.length > 200 ||
        request.instruction.length > 24000 || request.prompt.length > 24000) {
      throw const FormatException('AI request exceeds local limits');
    }
    var totalBytes = 0, totalPages = 0;
    if (request.documents.length > 6) throw const FormatException('Too many documents');
    for (final doc in request.documents) {
      totalBytes += doc.bytes.length;
      totalPages += doc.pages;
      if (doc.bytes.isEmpty || doc.pages < 1 ||
          !const {'image/jpeg', 'image/png', 'application/pdf'}.contains(doc.mimeType) ||
          (doc.mimeType != 'application/pdf' && doc.pages != 1) ||
          totalBytes > 7000000 || totalPages > 20) {
        throw const FormatException('Invalid or oversized document');
      }
    }
    if (request.documents.isNotEmpty && !const {
      UniversalAiProtocol.openAiChatCompletions, UniversalAiProtocol.geminiGenerateContent,
      UniversalAiProtocol.anthropicMessages,
    }.contains(protocol)) throw const FormatException('Document protocol is not supported');
    final documentParts = <Map<String, Object?>>[];
    var page = 1;
    for (var i = 0; i < request.documents.length; i++) {
      final doc = request.documents[i];
      final data = base64Encode(doc.bytes);
      final label = 'Attachment ${i + 1}: use global evidence pages $page through ${page + doc.pages - 1}.';
      page += doc.pages;
      switch (protocol) {
        case UniversalAiProtocol.openAiChatCompletions:
          documentParts.add({'type': 'text', 'text': label});
          documentParts.add(doc.mimeType == 'application/pdf'
            ? {'type': 'file', 'file': {'filename': 'document-${i + 1}.pdf', 'file_data': 'data:application/pdf;base64,$data'}}
            : {'type': 'image_url', 'image_url': {'url': 'data:${doc.mimeType};base64,$data'}});
          break;
        case UniversalAiProtocol.anthropicMessages:
          documentParts.add({'type': 'text', 'text': label});
          documentParts.add({'type': doc.mimeType == 'application/pdf' ? 'document' : 'image',
            'source': {'type': 'base64', 'media_type': doc.mimeType, 'data': data}});
          break;
        case UniversalAiProtocol.geminiGenerateContent:
          documentParts.add({'text': label});
          documentParts.add({'inlineData': {'mimeType': doc.mimeType, 'data': data}});
          break;
        default:
          break;
      }
    }
    if (protocol == UniversalAiProtocol.customOpenAiChatCompletions &&
        customRequestTemplate != null) {
      validateCustomRequestTemplate(customRequestTemplate);
      final parsed = jsonDecode(customRequestTemplate);
      if (parsed is! Map) throw const FormatException('Custom request mapping must be a JSON object');
      var nodes = 0;
      Object? mapValue(Object? value, int depth) {
        if (depth > 12 || ++nodes > 500) throw const FormatException('Custom request mapping is too complex');
        if (value is String) return switch (value) {
          r'${model}' => request.model,
          r'${instruction}' => request.instruction,
          r'${prompt}' => request.prompt,
          r'${jsonSchema}' => request.jsonSchema,
          _ => value,
        };
        if (value is List) return [for (final child in value) mapValue(child, depth + 1)];
        if (value is Map) {
          final result = <String, Object?>{};
          for (final entry in value.entries) {
            if (entry.key is! String) throw const FormatException('Invalid custom request key');
            result[entry.key as String] = mapValue(entry.value, depth + 1);
          }
          return result;
        }
        if (value == null || value is bool || value is num) return value;
        throw const FormatException('Invalid custom request mapping value');
      }
      final mapped = mapValue(parsed, 0);
      if (mapped is! Map) throw const FormatException('Custom request mapping must be an object');
      return Map<String, Object?>.from(mapped);
    }
    final schema = request.jsonSchema;
    return switch (protocol) {
      UniversalAiProtocol.openAiChatCompletions ||
      UniversalAiProtocol.customOpenAiChatCompletions => {
        'model': request.model,
        'messages': [
          {'role': 'system', 'content': request.instruction},
          {'role': 'user', 'content': request.documents.isEmpty ? request.prompt : [
            {'type': 'text', 'text': request.prompt}, ...documentParts,
          ]},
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
        'messages': [{'role': 'user', 'content': request.documents.isEmpty ? request.prompt : [
          {'type': 'text', 'text': request.prompt}, ...documentParts,
        ]}],
      },
      UniversalAiProtocol.geminiGenerateContent => {
        'systemInstruction': {'parts': [{'text': request.instruction}]},
        'contents': [{'role': 'user', 'parts': [{'text': request.prompt}, ...documentParts]}],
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

  static void validateCustomRequestTemplate(String template) {
    if (utf8.encode(template).length > 24000) {
      throw const FormatException('Custom request mapping is too large');
    }
    final parsed = jsonDecode(template);
    if (parsed is! Map) throw const FormatException('Custom request mapping must be a JSON object');
    var nodes = 0;
    void validate(Object? value, int depth) {
      if (depth > 12 || ++nodes > 500) throw const FormatException('Custom request mapping is too complex');
      if (value is Map) {
        for (final entry in value.entries) {
          if (entry.key is! String || const {
            'apikey', 'authorization', 'accesstoken', 'secret', 'token',
          }.contains((entry.key as String).toLowerCase().replaceAll(RegExp(r'[-_]'), ''))) {
            throw const FormatException('Credentials must use the isolated provider auth setting');
          }
          validate(entry.value, depth + 1);
        }
      } else if (value is List) {
        for (final child in value) { validate(child, depth + 1); }
      } else if (value is String && RegExp(
          r'^(?:sk-or-v1-|sk-ant-|sk-proj-|gsk_|hf_|hf_oauth_|AIza|vaaya_sk_)[A-Za-z0-9_-]{12,}$',
          caseSensitive: false).hasMatch(value)) {
        throw const FormatException('Credential-like values cannot be exported in provider mappings');
      } else if (value != null && value is! String && value is! bool && value is! num) {
        throw const FormatException('Invalid custom request mapping value');
      }
    }
    validate(parsed, 0);
  }

  String decode(UniversalAiProtocol protocol, Object? raw,
      {String? customResponseTextPath}) {
    if (raw is! Map) throw const FormatException('Invalid AI response');
    Object? text;
    final responsePath = customResponseTextPath;
    final hasCustomResponseMapping = protocol == UniversalAiProtocol.customOpenAiChatCompletions &&
        responsePath != null;
    if (responsePath != null && protocol == UniversalAiProtocol.customOpenAiChatCompletions) {
      if (responsePath.length > 500 || !responsePath.startsWith('/')) {
        throw const FormatException('Invalid custom response mapping');
      }
      Object? current = raw;
      for (final token in responsePath.substring(1).split('/')) {
        final key = token.replaceAll('~1', '/').replaceAll('~0', '~');
        if (current is Map) current = current[key];
        else if (current is List) {
          final index = int.tryParse(key);
          current = index != null && index >= 0 && index < current.length ? current[index] : null;
        } else { current = null; }
      }
      text = current;
    }
    if (hasCustomResponseMapping && text == null) {
      throw const FormatException('Custom response mapping did not resolve to text');
    }
    if (!hasCustomResponseMapping) {
    switch (protocol) {
      case UniversalAiProtocol.openAiChatCompletions:
      case UniversalAiProtocol.customOpenAiChatCompletions:
        final choices = raw['choices'];
        if (choices is List && choices.length == 1 && choices.first is Map) {
          final choice = choices.first as Map;
          final finish = choice['finish_reason'];
          final message = choice['message'];
          if (finish != null && finish != 'stop') {
            throw const FormatException('Incomplete AI response');
          }
          if (message is Map && message['refusal'] != null && message['refusal'] != '') {
            throw const FormatException('AI response refused');
          }
          text = message is Map ? message['content'] : null;
        }
        break;
      case UniversalAiProtocol.openAiResponses:
        if (raw['status'] != null && raw['status'] != 'completed') {
          throw const FormatException('Incomplete AI response');
        }
        text = raw['output_text'];
        if (text == null && raw['output'] is List) {
          text = _textBlocks((raw['output'] as List).whereType<Map>()
              .where((item) => item['type'] == 'message')
              .expand((item) => item['content'] is List ? item['content'] as List : const []));
        }
        break;
      case UniversalAiProtocol.anthropicMessages:
        if (raw['stop_reason'] != null && raw['stop_reason'] != 'end_turn' &&
            raw['stop_reason'] != 'stop_sequence') {
          throw const FormatException('Incomplete AI response');
        }
        text = _textBlocks(raw['content'] is List ? raw['content'] as List : const []);
        break;
      case UniversalAiProtocol.geminiGenerateContent:
        final candidates = raw['candidates'];
        if (candidates is List && candidates.length == 1 && candidates.first is Map) {
          final candidate = candidates.first as Map;
          if (candidate['finishReason'] != null && candidate['finishReason'] != 'STOP') {
            throw const FormatException('Incomplete AI response');
          }
          final content = candidate['content'];
          text = content is Map ? _textBlocks(content['parts'] is List ? content['parts'] as List : const []) : null;
        }
        break;
      case UniversalAiProtocol.cohereChat:
        if (raw['finish_reason'] != null && raw['finish_reason'] != 'COMPLETE') {
          throw const FormatException('Incomplete AI response');
        }
        final message = raw['message'];
        text = message is Map ? _textBlocks(message['content'] is List ? message['content'] as List : const []) : raw['text'];
        break;
    }
    }
    if (text is! String || text.trim().isEmpty || text.length > 200000) {
      throw const FormatException('Provider returned no usable text');
    }
    return text.trim();
  }

  static String? _textBlocks(Iterable blocks) {
    final values = <String>[];
    for (final block in blocks) {
      if (block is Map && block['thought'] != true &&
          (block['type'] == null || block['type'] == 'text' || block['type'] == 'output_text') &&
          block['text'] is String) {
        values.add(block['text'] as String);
      }
    }
    return values.isEmpty ? null : values.join('\n');
  }

  Object? parseJson(String text) => jsonDecode(text);
}
