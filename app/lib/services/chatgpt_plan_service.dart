import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:jose/jose.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/secure_settings.dart';
import 'pairvi_ai.dart';

const _issuer = 'https://auth.openai.com';
const _resource = 'https://api.openai.com/v1';
const _scope = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';
const _planScope = 'chatgpt.tokens.use.direct';
const _key = 'pairvi_chatgpt_profiles_v1';
const _hostKey = 'pairvi_chatgpt_host_v1';

typedef ChatGptPlanTransport = Future<String> Function(String method, Uri uri, {
  String? bearer,
  Map<String, String>? form,
  Map<String, dynamic>? payload,
  PairviAiCancellation? cancellation,
});

class _ChatGptPlanSecureStore implements PairviAiSettingsStore {
  const _ChatGptPlanSecureStore();
  @override
  Future<String?> read(String key) => SecureSettings.read(key);
  @override
  Future<void> write(String key, String value) => SecureSettings.write(key, value);
  @override
  Future<void> delete(String key) => SecureSettings.delete(key);
}

bool _validSelection(String id, String model) =>
    id.length <= 512 && RegExp(r'^oaiapp_[A-Za-z0-9_-]+$').hasMatch(id) &&
    model.isNotEmpty && model.length <= 256 &&
    !RegExp(r'[\x00-\x20\x7f]').hasMatch(model);

class ChatGptPlanException implements Exception {
  const ChatGptPlanException(this.message, {this.code = PairviAiErrorCode.requestRejected});
  final String message;
  final PairviAiErrorCode code;
}

String _random([int length = 32]) {
  final random = Random.secure();
  return base64UrlEncode(List.generate(length, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

String chatGptPkceChallenge(String verifier) =>
    base64UrlEncode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');

Map<String, dynamic> _json(String raw) =>
    Map<String, dynamic>.from(jsonDecode(raw) as Map);

String _required(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.isEmpty) {
    throw const FormatException('Missing required value');
  }
  return value;
}

bool chatGptHasPlanScope(Object? scope) =>
    scope is String && scope.split(RegExp(r'\s+')).contains(_planScope);

bool chatGptValidCallback(Uri uri, String state) =>
    uri.path == '/auth/callback' &&
    uri.queryParametersAll['state']?.length == 1 &&
    uri.queryParameters['state'] == state &&
    (uri.queryParametersAll['code']?.length ?? 0) <= 1 &&
    (uri.queryParametersAll['client_id']?.length ?? 0) <= 1 &&
    (uri.queryParametersAll['error']?.length ?? 0) <= 1;

/// A non-secret snapshot of the explicitly selected and tested account/model.
class ChatGptPlanSelection {
  const ChatGptPlanSelection(this.id, this.model);
  final String id, model;

  static const storageKey = 'pairvi_chatgpt_selected_model_v1';

  static Future<ChatGptPlanSelection?> read({PairviAiSettingsStore? store}) async {
    try {
      final raw = await (store == null ? SecureSettings.read(storageKey) : store.read(storageKey));
      if (raw == null) return null;
      final data = _json(raw);
      final id = _required(data, 'id'), model = _required(data, 'model');
      if (!_validSelection(id, model)) throw const FormatException('Selection');
      return ChatGptPlanSelection(id, model);
    } catch (_) {
      throw const PairviAiException('ChatGPT चयन पढ़ा नहीं जा सका।', code: PairviAiErrorCode.storage);
    }
  }

  bool sameAs(ChatGptPlanSelection other) => id == other.id && model == other.model;
}

/// Translate the existing bounded, evidence-aware proposal prompt to the
/// documented Responses input format. No tool invocation or model-side writes.
Map<String, dynamic> chatGptProposalBody(String model, String instruction, {
  required bool caseOnly,
  List<PairviAiAttachment> attachments = const [],
  List<PairviAiHistoryTurn> history = const [],
  PairviAiForm form = PairviAiForm.caseDraft,
  String? eventKind,
}) {
  final source = PairviAiClient.requestBody(instruction, caseOnly: caseOnly,
    attachments: attachments, history: history, form: form, eventKind: eventKind);
  final system = (source['systemInstruction'] as Map)['parts'] as List;
  final instructions = system.map((p) => (p as Map)['text'] as String).join('\n');
  final input = <Map<String, Object>>[];
  var documentIndex = 0;
  for (final raw in source['contents'] as List) {
    final message = raw as Map;
    final assistant = message['role'] == 'model';
    final parts = <Map<String, Object>>[];
    for (final rawPart in message['parts'] as List) {
      final part = rawPart as Map;
      if (part['text'] is String) {
        parts.add({'type': assistant ? 'output_text' : 'input_text', 'text': part['text'] as String});
      } else {
        final data = part['inlineData'] as Map;
        final mime = data['mimeType'] as String;
        final encoded = data['data'] as String;
        documentIndex++;
        if (assistant) throw const FormatException('Historical attachment');
        if (mime == 'application/pdf') {
          parts.add({'type': 'input_file', 'filename': 'document-$documentIndex.pdf',
            'file_data': 'data:$mime;base64,$encoded'});
        } else if (mime == 'image/jpeg' || mime == 'image/png') {
          parts.add({'type': 'input_image', 'image_url': 'data:$mime;base64,$encoded',
            'detail': 'high'});
        } else {
          throw const PairviAiException('ChatGPT में दस्तावेज़ समर्थित नहीं।',
            code: PairviAiErrorCode.requestRejected);
        }
      }
    }
    // String assistant history avoids requiring output item annotations.
    input.add({'role': assistant ? 'assistant' : 'user',
      'content': assistant ? parts.map((p) => p['text']).join('\n') : parts});
  }
  return {
    'model': model, 'store': false, 'stream': true,
    'instructions': '$instructions\nJSON schema: ${jsonEncode(PairviAiClient.responseSchemaFor(draftOnly: caseOnly || attachments.isNotEmpty || form != PairviAiForm.caseDraft))}',
    'input': input,
  };
}

class ChatGptPlanProfile {
  const ChatGptPlanProfile(this.id, this.email, this.connected, this.planEnabled);
  final String id, email;
  final bool connected, planEnabled;
}

class ChatGptPlanModel {
  const ChatGptPlanModel(this.slug, this.name);
  final String slug, name;
}

List<ChatGptPlanModel> chatGptVisibleModels(Map<String, dynamic> data) {
  final models = data['models'];
  final seen = <String>{};
  final result = <ChatGptPlanModel>[];
  if (models is List) {
    for (final model in models) {
      if (model is! Map || model['visibility'] != 'list') continue;
      final slug = model['slug'], name = model['display_name'];
      if (slug is String && _validSelection('oaiapp_catalog', slug) &&
          name is String && name.isNotEmpty && seen.add(slug)) {
        result.add(ChatGptPlanModel(slug, name));
      }
    }
  }
  return result;
}

String chatGptCompletedText(String body) {
  final output = StringBuffer();
  for (final block in body.split(RegExp(r'\r?\n\r?\n'))) {
    final data = block.split(RegExp(r'\r?\n'))
        .where((line) => line.startsWith('data:'))
        .map((line) => line.substring(5).replaceFirst(RegExp(r'^ '), ''))
        .join('\n');
    if (data.isEmpty || data == '[DONE]') continue;
    final event = _json(data);
    switch (event['type']) {
      case 'response.output_text.delta':
        final delta = event['delta'];
        if (delta is String) output.write(delta);
        break;
      case 'response.completed':
        if (output.toString().trim().isNotEmpty) return output.toString();
        throw const ChatGptPlanException('ChatGPT का जवाब खाली है।');
      case 'response.failed':
      case 'response.incomplete':
      case 'error':
        final response = event['response'];
        final error = response is Map ? response['error'] : event['error'];
        final code = error is Map ? error['code'] : event['code'];
        if (code == 'subscription_sharing_usage_limit_exceeded' ||
            code == 'subscription_sharing_usage_unavailable') {
          throw const ChatGptPlanException('ChatGPT उपयोग सीमा उपलब्ध नहीं है।', code: PairviAiErrorCode.quotaExceeded);
        }
        throw const ChatGptPlanException('ChatGPT अनुरोध अधूरा है। उपयोग सीमा और अनुमति जाँचें।');
    }
  }
  throw const ChatGptPlanException('ChatGPT का जवाब पूरा नहीं हुआ।');
}

/// On-device account authorization and caller-approved proposal/plain-chat
/// requests. Callers supply any documents or form content; this service does
/// not independently read or write register records.
class ChatGptPlanService {
  ChatGptPlanService({PairviAiSettingsStore? store, ChatGptPlanTransport? transport})
      : _store = store ?? const _ChatGptPlanSecureStore(), _transport = transport;
  static final instance = ChatGptPlanService();
  final PairviAiSettingsStore _store;
  final ChatGptPlanTransport? _transport;
  bool _busy = false;
  static const _storageError = PairviAiException(
    'ChatGPT सेटिंग सुरक्षित स्टोरेज से सत्यापित नहीं हो सकी। दोबारा जाँचें।',
    code: PairviAiErrorCode.storage,
  );
  static const _selectionStorageError = PairviAiException(
    'जाँच सफल है, लेकिन अकाउंट और मॉडल के सुरक्षित होने की पुष्टि नहीं हुई। फिर से जाँचकर सुरक्षित करें।',
    code: PairviAiErrorCode.storage,
  );

  Future<T> _exclusive<T>(Future<T> Function() work) async {
    if (_busy) throw const ChatGptPlanException('पहले चल रहा ChatGPT कार्य पूरा करें।');
    _busy = true;
    try {
      return await work();
    } on ChatGptPlanException {
      rethrow;
    } on PairviAiException {
      rethrow;
    } catch (_) {
      // No raw exceptions, OAuth URLs or token bodies in logs/UI.
      throw const ChatGptPlanException('ChatGPT कनेक्शन पूरा नहीं हुआ। अनुमति और नेटवर्क जाँचें।');
    } finally {
      _busy = false;
    }
  }

  Future<List<Map<String, dynamic>>> _read() async {
    try {
      final raw = await _store.read(_key);
      if (raw == null) return [];
      return (jsonDecode(raw) as List)
          .map((entry) => Map<String, dynamic>.from(entry as Map)).toList();
    } catch (_) {
      throw _storageError;
    }
  }

  Future<void> _save(List<Map<String, dynamic>> entries) async {
    try {
      await _store.write(_key, jsonEncode(entries));
    } catch (_) {
      throw _storageError;
    }
  }

  Map<String, dynamic> _find(List<Map<String, dynamic>> entries, String id) =>
      entries.singleWhere((entry) => entry['client_id'] == id);

  Future<List<ChatGptPlanProfile>> profiles() => _exclusive(() async {
    return [
      for (final entry in await _read())
        ChatGptPlanProfile(
          _required(entry, 'client_id'),
          entry['email'] as String? ?? '',
          entry['id_token'] is String,
          entry['access_token'] is String && chatGptHasPlanScope(entry['scope']),
        ),
    ];
  });

  Future<String> _hostId() async {
    final saved = await _store.read(_hostKey);
    if (saved != null && saved.isNotEmpty) return saved;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final h = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    final id = 'urn:uuid:${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
    await _store.write(_hostKey, id);
    return id;
  }

  Future<String> signIn({String? profileId}) => _exclusive(() async {
    final entries = await _read();
    final old = profileId == null ? null : _find(entries, profileId);
    final host = await _hostId();
    final verifier = _random(), state = _random(), nonce = _random();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirect = 'http://127.0.0.1:${server.port}/auth/callback';
    final callback = Completer<Map<String, String>>();
    final subscription = server.listen((request) async {
      final response = request.response;
      response.headers.set('Cache-Control', 'no-store');
      response.headers.set('Referrer-Policy', 'no-referrer');
      response.headers.contentType = ContentType.text;
      if (callback.isCompleted || request.method != 'GET' ||
          request.headers.host != '127.0.0.1' ||
          request.headers.port != server.port ||
          !chatGptValidCallback(request.uri, state)) {
        response.statusCode = HttpStatus.badRequest;
        response.write('Invalid or expired sign-in.');
        await response.close();
        return;
      }
      final values = Map<String, String>.from(request.uri.queryParameters);
      callback.complete(values);
      response.write('Return to Court Pairvi Register to finish sign-in.');
      await response.close();
    });
    try {
      final uri = Uri.parse('$_issuer/api/accounts/authorize').replace(queryParameters: {
        'client_id': profileId ?? 'dynamic_agent_client',
        if (profileId == null) 'agent_name_hint': 'Court Pairvi Register',
        'ext_agent_host_id': host,
        if (old?['id_token'] is String) 'id_token_hint': old!['id_token'] as String,
        'response_type': 'code',
        'redirect_uri': redirect,
        'scope': _scope,
        'resource': _resource,
        'state': state,
        'nonce': nonce,
        'code_challenge_method': 'S256',
        'code_challenge': chatGptPkceChallenge(verifier),
      });
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw const ChatGptPlanException('ब्राउज़र नहीं खुल सका।');
      }
      final values = await callback.future.timeout(const Duration(minutes: 5));
      if (values.containsKey('error')) {
        throw const ChatGptPlanException('ChatGPT अनुमति नहीं मिली।');
      }
      final id = values['client_id'] ?? profileId;
      if (id == null || !RegExp(r'^oaiapp_[A-Za-z0-9_-]+$').hasMatch(id) ||
          (profileId != null && profileId != id)) {
        throw const FormatException('Unexpected client ID');
      }
      final code = _required(values, 'code');
      if (old == null && entries.any((entry) => entry['client_id'] == id)) {
        throw const FormatException('Duplicate registration');
      }
      final tokens = await _token({
        'grant_type': 'authorization_code',
        'client_id': id,
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': redirect,
        'resource': _resource,
      });
      final claims = await _identity(tokens, id, nonce: nonce);
      if (old?['subject'] != null && old!['subject'] != claims['sub']) {
        throw const ChatGptPlanException('चुने हुए अकाउंट से अलग पहचान मिली।');
      }
      final entry = old ?? <String, dynamic>{'client_id': id};
      entry['subject'] = _required(claims, 'sub');
      entry['email'] = claims['email_verified'] == true && claims['email'] is String
          ? claims['email'] : '';
      entry['id_token'] = _required(tokens, 'id_token');
      _replaceTokens(entry, tokens);
      if (old == null) entries.add(entry);
      await _save(entries);
      return id;
    } finally {
      await server.close(force: true);
      await subscription.cancel();
    }
  });

  Future<Map<String, dynamic>> _token(Map<String, String> form) async =>
      _json(await _request('POST', Uri.parse('$_issuer/api/accounts/oauth/token'), form: form));

  Future<Map<String, dynamic>> _identity(
      Map<String, dynamic> tokens, String id, {String? nonce}) async {
    final raw = _required(tokens, 'id_token');
    final parts = raw.split('.');
    if (raw.length > 65536 || parts.length != 3) throw const FormatException('Invalid JWT');
    final header = _json(utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))));
    if (header['alg'] != 'RS256' || header['kid'] is! String ||
        header.containsKey('crit') || header['b64'] == false) {
      throw const FormatException('Invalid signing algorithm');
    }
    final jwks = _json(await _request('GET', Uri.parse('$_issuer/.well-known/jwks.json')));
    final matches = (jwks['keys'] as List)
        .where((k) => k is Map && k['kid'] == header['kid']).toList();
    if (matches.length != 1) throw const FormatException('Unknown signing key');
    final key = Map<String, dynamic>.from(matches.single as Map);
    final modulus = base64Url.decode(base64Url.normalize(_required(key, 'n')));
    if (key['kty'] != 'RSA' || (key['alg'] != null && key['alg'] != 'RS256') ||
        (key['use'] != null && key['use'] != 'sig') ||
        (key['key_ops'] != null &&
            (key['key_ops'] is! List || !(key['key_ops'] as List).contains('verify'))) ||
        modulus.length < 256 || (modulus.length == 256 && modulus.first < 128)) {
      throw const FormatException('Invalid signing key');
    }
    final signature = base64Url.decode(base64Url.normalize(parts[2]));
    if (!JsonWebKey.fromJson(key).verify(
        utf8.encode('${parts[0]}.${parts[1]}'), signature, algorithm: 'RS256')) {
      throw const FormatException('Invalid signature');
    }
    final claims = _json(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    final aud = claims['aud'];
    final validAud = aud == id || (aud is List && aud.contains(id) &&
        (aud.length == 1 || claims['azp'] == id));
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (claims['iss'] != _issuer || !validAud ||
        (claims['azp'] != null && claims['azp'] != id) ||
        claims['exp'] is! num || (claims['exp'] as num) <= now ||
        claims['iat'] is! num || (claims['iat'] as num) > now + 60 ||
        (claims['nbf'] != null && (claims['nbf'] is! num || (claims['nbf'] as num) > now)) ||
        (nonce != null && claims['nonce'] != nonce)) {
      throw const FormatException('Invalid identity claims');
    }
    if (claims['at_hash'] != null) {
      final bytes = sha256.convert(utf8.encode(_required(tokens, 'access_token'))).bytes;
      if (claims['at_hash'] != base64UrlEncode(bytes.sublist(0, 16)).replaceAll('=', '')) {
        throw const FormatException('Invalid access token hash');
      }
    }
    _required(claims, 'sub');
    return claims;
  }

  void _replaceTokens(Map<String, dynamic> entry, Map<String, dynamic> tokens) {
    final enabled = chatGptHasPlanScope(tokens['scope']);
    final expires = tokens['expires_in'];
    if (enabled && (tokens['token_type']?.toString().toLowerCase() != 'bearer' ||
        expires is! num || expires <= 0)) {
      throw const FormatException('Invalid token metadata');
    }
    entry.addAll({
      'scope': tokens['scope'] is String ? tokens['scope'] : '',
      'access_token': enabled ? _required(tokens, 'access_token') : null,
      'refresh_token': tokens['refresh_token'] is String ? tokens['refresh_token'] : null,
      'expires_at': enabled
          ? DateTime.now().millisecondsSinceEpoch + (expires as num).toInt() * 1000 : 0,
    });
  }

  Future<String> _access(List<Map<String, dynamic>> entries, String id) async {
    final entry = _find(entries, id);
    if (!chatGptHasPlanScope(entry['scope']) || entry['access_token'] is! String) {
      throw const ChatGptPlanException('ChatGPT प्लान उपयोग की अनुमति आवश्यक है।');
    }
    if ((entry['expires_at'] as num? ?? 0) <= DateTime.now().millisecondsSinceEpoch + 60000) {
      final tokens = await _token({
        'grant_type': 'refresh_token',
        'client_id': id,
        'refresh_token': _required(entry, 'refresh_token'),
        'resource': _resource,
      });
      tokens.putIfAbsent('scope', () => entry['scope']);
      tokens.putIfAbsent('refresh_token', () => entry['refresh_token']);
      if (tokens['id_token'] != null) {
        final claims = await _identity(tokens, id);
        if (claims['sub'] != entry['subject']) throw const FormatException('Identity changed');
        entry['id_token'] = _required(tokens, 'id_token');
      }
      _replaceTokens(entry, tokens);
      await _save(entries);
      if (!chatGptHasPlanScope(entry['scope'])) {
        throw const ChatGptPlanException('ChatGPT प्लान अनुमति अब उपलब्ध नहीं है।');
      }
    }
    return _required(entry, 'access_token');
  }

  Future<List<ChatGptPlanModel>> models(String id) => _exclusive(() async {
    final entries = await _read();
    final token = await _access(entries, id);
    return chatGptVisibleModels(_json(await _request(
      'GET', Uri.parse('$_resource/models'), bearer: token)));
  });

  Future<void> _validateCatalog(String token, String model) async {
    final catalog = chatGptVisibleModels(_json(await _request(
      'GET', Uri.parse('$_resource/models'), bearer: token)));
    if (!catalog.any((entry) => entry.slug == model)) {
      throw const ChatGptPlanException('मॉडल अब उपलब्ध नहीं है।',
        code: PairviAiErrorCode.modelUnavailable);
    }
  }

  Future<void> _syntheticTest(String token, String model) async {
    await PairviAiSettings.reserveRequest(store: _store);
    final result = await _request('POST', Uri.parse('$_resource/responses'),
      bearer: token, payload: {
        'model': model,
        'input': [{'role': 'user', 'content': 'Reply with exactly: Token sharing works.'}],
        'store': false,
        'stream': true,
      });
    if (chatGptCompletedText(result).trim() != 'Token sharing works.') {
      throw const ChatGptPlanException('जवाब मिला, लेकिन परीक्षण का अपेक्षित जवाब नहीं मिला।');
    }
  }

  /// A test alone never changes the persisted account/model selection.
  Future<void> testConnection(String id, String model) => _exclusive(() async {
    if (!_validSelection(id, model)) {
      throw const ChatGptPlanException('ChatGPT अकाउंट या मॉडल अमान्य है।');
    }
    final entries = await _read();
    final token = await _access(entries, id);
    await _validateCatalog(token, model);
    await _syntheticTest(token, model);
  });

  /// One lifecycle boundary covers the same account/model's catalog, complete
  /// synthetic inference, profile recheck and verified persistence. Provider
  /// policy is deliberately unchanged; callers choose activation separately.
  Future<ChatGptPlanSelection> testAndSaveSelection(String id, String model) =>
      _exclusive(() async {
    if (!_validSelection(id, model)) {
      throw const ChatGptPlanException('ChatGPT अकाउंट या मॉडल अमान्य है।');
    }
    final previous = await ChatGptPlanSelection.read(store: _store);
    final entries = await _read();
    final token = await _access(entries, id);
    final subject = _required(_find(entries, id), 'subject');
    await _validateCatalog(token, model);
    await _syntheticTest(token, model);

    // Also detect out-of-band profile replacement while the request was in
    // flight. A signed-out/different identity must never inherit this test.
    final current = (await _read()).where((entry) => entry['client_id'] == id).toList();
    if (current.length != 1 || current.single['subject'] != subject ||
        !chatGptHasPlanScope(current.single['scope']) ||
        current.single['access_token'] is! String ||
        (current.single['access_token'] as String).isEmpty) {
      throw const ChatGptPlanException('ChatGPT अकाउंट बदल गया है। फिर से जाँचें।',
        code: PairviAiErrorCode.settingsChanged);
    }
    final selected = ChatGptPlanSelection(id, model);
    try {
      await _store.write(ChatGptPlanSelection.storageKey, jsonEncode({'id': id, 'model': model}));
      final readBack = await ChatGptPlanSelection.read(store: _store);
      if (readBack == null || !readBack.sameAs(selected)) throw _selectionStorageError;
      return readBack;
    } catch (_) {
      // A write can fail after changing storage. Restore the previous snapshot
      // when possible, but never claim rollback/saving succeeded without proof.
      try {
        if (previous == null) {
          await _store.delete(ChatGptPlanSelection.storageKey);
        } else {
          await _store.write(ChatGptPlanSelection.storageKey,
            jsonEncode({'id': previous.id, 'model': previous.model}));
        }
      } catch (_) {
        // Surface an uncertain persistence result, never raw storage errors.
      }
      var restored = false;
      try {
        final readBack = await ChatGptPlanSelection.read(store: _store);
        restored = previous == null ? readBack == null :
            readBack != null && readBack.sameAs(previous);
      } catch (_) {
        // An unreadable or mismatched rollback must not leave a usable choice.
      }
      if (!restored) {
        try {
          await _store.delete(ChatGptPlanSelection.storageKey);
        } catch (_) {
          // Storage remains uncertain; the caller still receives storage error.
        }
      }
      throw _selectionStorageError;
    }
  });

  /// Compatibility entry point: saving always includes its own complete test.
  /// New callers use testAndSaveSelection directly instead of split calls.
  Future<void> saveSelection(String id, String model) async {
    await testAndSaveSelection(id, model);
  }

  /// Existing screen handles explicit outbound consent and local action review.
  Future<PairviAiPlan> propose({
    required ChatGptPlanSelection selection,
    required String instruction,
    required bool caseOnly,
    List<PairviAiAttachment> attachments = const [],
    List<PairviAiHistoryTurn> history = const [],
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    PairviAiCancellation? cancellation,
    PairviAiSettingsStore? store,
  }) async {
    final body = chatGptProposalBody(selection.model, instruction,
      caseOnly: caseOnly, attachments: attachments, history: history,
      form: form, eventKind: eventKind);
    final output = await _infer(selection, body, cancellation: cancellation, store: store);
    var text = output.trim();
    final fenced = RegExp(r'^\x60\x60\x60(?:json)?\s*([\s\S]*?)\s*\x60\x60\x60$', caseSensitive: false).firstMatch(text);
    if (fenced != null) text = fenced.group(1)!;
    return PairviAiDecoder.decode(text, instruction: instruction,
      caseOnly: caseOnly, operatorSources: [for (final t in history) t.instruction, instruction],
      hasDocument: attachments.isNotEmpty,
      documentPages: attachments.fold<int>(0, (n, f) => n + f.pages),
      form: form, eventKind: eventKind);
  }

  /// Plain chat is separate from structured case proposals. The caller passes
  /// explicitly approved in-memory history. No tools or local database access.
  Future<String> chat(ChatGptPlanSelection selection, List<Map<String, String>> input, {
    PairviAiCancellation? cancellation,
  }) {
    if (input.isEmpty || input.length > 24 ||
        input.any((m) => !const {'user', 'assistant'}.contains(m['role']) ||
          (m['content'] ?? '').isEmpty) ||
        input.fold<int>(0, (n, m) => n + m['content']!.length) > 32000) {
      throw const PairviAiException('बातचीत की सीमा पूरी हुई। नई बातचीत शुरू करें।',
        code: PairviAiErrorCode.requestRejected);
    }
    return _infer(selection, {'model': selection.model, 'input': input,
      'store': false, 'stream': true},
      cancellation: cancellation);
  }

  Future<String> _infer(ChatGptPlanSelection selection, Map<String, dynamic> body, {
    PairviAiCancellation? cancellation, PairviAiSettingsStore? store,
  }) async {
    try {
      return await _exclusive(() async {
        cancellation?.throwIfCancelled();
        final saved = await ChatGptPlanSelection.read(store: store ?? _store);
        if (saved == null || !saved.sameAs(selection)) {
          throw const PairviAiException('ChatGPT अकाउंट या मॉडल बदल गया है। फिर अनुमति दें।',
            code: PairviAiErrorCode.settingsChanged);
        }
        final entries = await _read();
        final token = await _access(entries, selection.id);
        cancellation?.throwIfCancelled();
        await PairviAiSettings.reserveRequest(store: store ?? _store);
        cancellation?.throwIfCancelled();
        final result = await _request('POST', Uri.parse('$_resource/responses'),
          bearer: token, payload: body, cancellation: cancellation);
        cancellation?.throwIfCancelled();
        return chatGptCompletedText(result);
      });
    } on ChatGptPlanException catch (error) {
      cancellation?.throwIfCancelled();
      // Explicit recognized quota/transient failures may use an already
      // consented fallback. Unknown, policy and rejected responses stop.
      throw PairviAiException(error.message, code: error.code);
    }
  }

  Future<bool> signOut(String id) => _exclusive(() async {
    final entries = await _read();
    final entry = _find(entries, id);
    var revoked = entry['refresh_token'] == null;
    if (!revoked) {
      try {
        final metadata = _json(await _request('GET',
            Uri.parse('$_issuer/.well-known/openid-configuration')));
        final endpoint = Uri.parse(_required(metadata, 'revocation_endpoint'));
        if (endpoint.origin != _issuer || endpoint.userInfo.isNotEmpty) {
          throw const FormatException('Unexpected revocation endpoint');
        }
        await _request('POST', endpoint, form: {
          'token': _required(entry, 'refresh_token'),
          'token_type_hint': 'refresh_token',
          'client_id': id,
        });
        revoked = true;
      } catch (_) {
        revoked = false;
      }
    }
    for (final key in ['id_token', 'access_token', 'refresh_token', 'scope', 'expires_at']) {
      entry.remove(key);
    }
    await _save(entries);
    final selected = await ChatGptPlanSelection.read(store: _store);
    if (selected?.id == id) await _store.delete(ChatGptPlanSelection.storageKey);
    return revoked;
  });

  Future<String> _request(String method, Uri uri, {
    String? bearer, Map<String, String>? form, Map<String, dynamic>? payload,
    PairviAiCancellation? cancellation,
  }) async {
    if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty ||
        !['auth.openai.com', 'api.openai.com'].contains(uri.host) ||
        (bearer != null && uri.host != 'api.openai.com')) {
      throw const FormatException('Unexpected endpoint');
    }
    final transport = _transport;
    if (transport != null) {
      cancellation?.throwIfCancelled();
      final response = await transport(method, uri, bearer: bearer, form: form,
        payload: payload, cancellation: cancellation);
      cancellation?.throwIfCancelled();
      return response;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    final removeListener = cancellation?.onCancel(() => client.close(force: true));
    try {
      cancellation?.throwIfCancelled();
      return await (() async {
        final request = await client.openUrl(method, uri);
        request.followRedirects = false;
        if (bearer != null) request.headers.set('Authorization', 'Bearer $bearer');
        if (form != null) {
          request.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
          request.write(Uri(queryParameters: form).query);
        } else if (payload != null) {
          request.headers.contentType = ContentType.json;
          request.headers.set('Accept', 'text/event-stream');
          request.write(jsonEncode(payload));
        }
        final response = await request.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 1024 * 1024) {
            throw const ChatGptPlanException('ChatGPT का जवाब बहुत बड़ा है।');
          }
          bytes.addAll(chunk);
        }
        if (response.statusCode == 429) {
          throw const ChatGptPlanException('ChatGPT उपयोग सीमा पूरी हुई। Manage usage देखें।', code: PairviAiErrorCode.quotaExceeded);
        }
        if (response.statusCode != 200) {
          final code = switch (response.statusCode) {
            401 => PairviAiErrorCode.invalidKey,
            403 => PairviAiErrorCode.keyRestricted,
            404 => PairviAiErrorCode.modelUnavailable,
            408 || 504 => PairviAiErrorCode.timeout,
            >= 500 => PairviAiErrorCode.serviceUnavailable,
            _ => PairviAiErrorCode.requestRejected,
          };
          throw ChatGptPlanException('ChatGPT अनुरोध असफल (HTTP ${response.statusCode}). अनुमति जाँचें।', code: code);
        }
        return utf8.decode(bytes);
      })().timeout(const Duration(seconds: 120));
    } on TimeoutException {
      cancellation?.throwIfCancelled();
      throw const ChatGptPlanException('ChatGPT का समय पूरा हुआ।', code: PairviAiErrorCode.timeout);
    } on SocketException {
      cancellation?.throwIfCancelled();
      throw const ChatGptPlanException('ChatGPT से नेटवर्क कनेक्शन नहीं बना।', code: PairviAiErrorCode.network);
    } finally {
      removeListener?.call();
      client.close(force: true);
    }
  }
}
