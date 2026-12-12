import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'pairvi_ai.dart';
import '../utils/secure_settings.dart';

/// A fixed list of endpoints and models; arbitrary server URLs are not accepted.
enum PairviFallbackProvider {
  groq,
  openRouter;

  String get label => this == groq ? 'Groq' : 'OpenRouter Free';
  String get model => this == groq ? 'openai/gpt-oss-120b' : 'openrouter/free';
  Uri get endpoint => this == groq
      ? Uri.https('api.groq.com', '/openai/v1/chat/completions')
      : Uri.https('openrouter.ai', '/api/v1/chat/completions');

  bool supports(List<PairviAiAttachment> files) => files.isEmpty ||
      (this == openRouter && files.every((f) =>
          f.mimeType == 'image/jpeg' || f.mimeType == 'image/png'));
}

/// Independent encrypted slots. Keys are never written to the register or logs.
class PairviFallbackSettings {
  static String _slot(PairviFallbackProvider p) =>
      'pairvi_ai_fallback_${p.name}_v1';

  static bool validKey(String key) =>
      key.length >= 12 && key.length <= 512 &&
      RegExp(r'^[!-~]+$').hasMatch(key);

  static Future<String?> read(PairviFallbackProvider p,
      {PairviAiSettingsStore? store}) async {
    try {
      final key = await (store == null
          ? SecureSettings.read(_slot(p))
          : store.read(_slot(p)));
      return key != null && validKey(key) ? key : null;
    } catch (_) {
      throw const PairviAiException('सुरक्षित AI सेटिंग्स उपलब्ध नहीं हैं।',
        code: PairviAiErrorCode.storage);
    }
  }

  static Future<void> save(PairviFallbackProvider p, String input,
      {PairviAiSettingsStore? store}) async {
    final key = input.trim();
    if (!validKey(key)) {
      throw const PairviAiException('मान्य API Key लिखें।',
        code: PairviAiErrorCode.invalidKeyFormat);
    }
    try {
      await (store == null ? SecureSettings.write(_slot(p), key)
          : store.write(_slot(p), key));
    } catch (_) {
      throw const PairviAiException('Key सुरक्षित नहीं हुई।',
        code: PairviAiErrorCode.storage);
    }
  }

  static Future<void> remove(PairviFallbackProvider p,
      {PairviAiSettingsStore? store}) async {
    try {
      await (store == null ? SecureSettings.delete(_slot(p))
          : store.delete(_slot(p)));
    } catch (_) {
      throw const PairviAiException('Key हटाई नहीं गई।',
        code: PairviAiErrorCode.storage);
    }
  }

  /// No fallback on a safety refusal, invalid response, cancellation,
  /// local usage cap or a rejected payload.
  static bool eligible(PairviAiErrorCode code) => const {
    PairviAiErrorCode.missingKey,
    PairviAiErrorCode.invalidKey,
    PairviAiErrorCode.keyRestricted,
    PairviAiErrorCode.quotaExceeded,
    PairviAiErrorCode.modelUnavailable,
    PairviAiErrorCode.modelNotSelected,
    PairviAiErrorCode.projectPrerequisite,
    PairviAiErrorCode.network,
    PairviAiErrorCode.timeout,
    PairviAiErrorCode.serviceUnavailable,
  }.contains(code);
}

class PairviFallbackClient {
  static const _timeout = Duration(seconds: 90);
  static const _maxResponse = 1000000;

  /// Reuse the existing bounded instruction, history, evidence and schema.
  /// No PDF is converted or silently uploaded to an alternative provider.
  static Map<String, Object> requestBody(PairviFallbackProvider provider,
      String instruction, {
    required bool caseOnly,
    List<PairviAiAttachment> attachments = const [],
    List<PairviAiHistoryTurn> history = const [],
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
  }) {
    if (!provider.supports(attachments)) {
      throw const PairviAiException('इस AI सेवा में यह दस्तावेज़ समर्थित नहीं है।',
        code: PairviAiErrorCode.requestRejected);
    }
    final source = PairviAiClient.requestBody(instruction,
      attachments: attachments, history: history, caseOnly: caseOnly,
      form: form, eventKind: eventKind);
    final system = source['systemInstruction'] as Map;
    final prompt = (system['parts'] as List).map((p) =>
        (p as Map)['text'] as String).join('\n');
    final messages = <Map<String, Object>>[
      {'role': 'system',
       'content': '$prompt\nJSON schema: ${jsonEncode(PairviAiClient.responseSchema)}'},
    ];
    for (final raw in source['contents'] as List) {
      final item = raw as Map;
      final parts = <Map<String, Object>>[];
      for (final rawPart in item['parts'] as List) {
        final part = rawPart as Map;
        if (part['text'] is String) {
          parts.add({'type': 'text', 'text': part['text'] as String});
        } else {
          final data = part['inlineData'];
          if (provider != PairviFallbackProvider.openRouter ||
              data is! Map ||
              !const {'image/jpeg', 'image/png'}.contains(data['mimeType'])) {
            throw const PairviAiException('दस्तावेज़ समर्थित नहीं है।',
              code: PairviAiErrorCode.requestRejected);
          }
          parts.add({'type': 'image_url', 'image_url': {
            'url': 'data:${data['mimeType']};base64,${data['data']}',
          }});
        }
      }
      messages.add({
        'role': item['role'] == 'model' ? 'assistant' : 'user',
        'content': parts.every((p) => p['type'] == 'text')
            ? parts.map((p) => p['text'] as String).join('\n') : parts,
      });
    }
    return {
      'model': provider.model,
      'messages': messages,
      'response_format': {'type': 'json_object'},
      if (provider == PairviFallbackProvider.groq)
        'max_completion_tokens': 3072
      else ...{
        'max_tokens': 4096,
        'provider': {
          'data_collection': 'deny',
          'zdr': true,
          'require_parameters': true,
        },
      },
    };
  }

  /// Only call after explicit provider-specific consent (or a synthetic test).
  static Future<PairviAiPlan> propose({
    required PairviFallbackProvider provider,
    required String apiKey,
    required String instruction,
    required bool caseOnly,
    List<PairviAiAttachment> attachments = const [],
    List<PairviAiHistoryTurn> history = const [],
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    PairviAiCancellation? cancellation,
    PairviAiSettingsStore? store,
    PairviAiTransport? transport,
  }) async {
    cancellation?.throwIfCancelled();
    final body = requestBody(provider, instruction, caseOnly: caseOnly,
      attachments: attachments, history: history, form: form, eventKind: eventKind);
    final current = await PairviFallbackSettings.read(provider, store: store);
    cancellation?.throwIfCancelled();
    if (current == null || current != apiKey) {
      throw const PairviAiException('Fallback Key बदल गई है।',
        code: PairviAiErrorCode.settingsChanged);
    }
    await PairviAiSettings.reserveRequest(store: store);
    cancellation?.throwIfCancelled();
    final PairviAiHttpResponse response;
    try {
      final pending = transport == null
          ? _send(provider.endpoint, apiKey, utf8.encode(jsonEncode(body)), cancellation)
          : transport.send(method: 'POST', uri: provider.endpoint,
              headers: {'Authorization': 'Bearer $apiKey'},
              body: utf8.encode(jsonEncode(body)), timeout: _timeout,
              maxResponseBytes: _maxResponse);
      response = await pending.timeout(_timeout);
    } on PairviAiException {
      rethrow;
    } on TimeoutException {
      cancellation?.throwIfCancelled();
      throw const PairviAiException('AI अनुरोध का समय पूरा हुआ।',
        code: PairviAiErrorCode.timeout);
    } catch (_) {
      cancellation?.throwIfCancelled();
      throw const PairviAiException('AI से सुरक्षित कनेक्शन नहीं बना।',
        code: PairviAiErrorCode.network);
    }
    cancellation?.throwIfCancelled();
    if (response.statusCode != 200) {
      final code = switch (response.statusCode) {
        401 => PairviAiErrorCode.invalidKey,
        403 => PairviAiErrorCode.keyRestricted,
        402 => PairviAiErrorCode.projectPrerequisite,
        404 => PairviAiErrorCode.modelUnavailable,
        429 => PairviAiErrorCode.quotaExceeded,
        408 || 504 => PairviAiErrorCode.timeout,
        >= 500 => PairviAiErrorCode.serviceUnavailable,
        _ => PairviAiErrorCode.requestRejected,
      };
      throw PairviAiException('${provider.label} अनुरोध असफल (${response.statusCode})।', code: code);
    }
    try {
      if (response.bytes.length > _maxResponse) {
        throw const PairviAiException('AI उत्तर बहुत बड़ा है।');
      }
      final root = jsonDecode(utf8.decode(response.bytes));
      final choices = root is Map ? root['choices'] : null;
      if (choices is! List || choices.length != 1) {
        throw const PairviAiException('AI का पूर्ण उत्तर नहीं मिला।');
      }
      final choice = choices.single;
      if (choice is! Map || choice['finish_reason'] != 'stop') {
        throw const PairviAiException('AI उत्तर अधूरा या अवरुद्ध है।');
      }
      final message = choice['message'];
      if (message is! Map || message['content'] is! String ||
          (message['refusal'] != null && message['refusal'] != '')) {
        throw const PairviAiException('AI का संरचित उत्तर अमान्य है।');
      }
      return PairviAiDecoder.decode(message['content'] as String,
        instruction: instruction, caseOnly: caseOnly,
        operatorSources: [for (final t in history) t.instruction, instruction],
        hasDocument: attachments.isNotEmpty,
        documentPages: attachments.fold<int>(0, (n, f) => n + f.pages),
        form: form, eventKind: eventKind);
    } on PairviAiException {
      rethrow;
    } catch (_) {
      throw const PairviAiException('AI का संरचित उत्तर अमान्य है।');
    }
  }

  static Future<PairviAiHttpResponse> _send(Uri endpoint, String key,
      List<int> body, PairviAiCancellation? cancellation) async {
    cancellation?.throwIfCancelled();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final timer = cancellation == null ? null : Timer.periodic(
      const Duration(milliseconds: 100), (_) {
        if (cancellation.isCancelled) client.close(force: true);
      });
    try {
      return await (() async {
        final req = await client.postUrl(endpoint);
        cancellation?.throwIfCancelled();
        req.followRedirects = false;
        req.headers.contentType = ContentType.json;
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        req.contentLength = body.length;
        req.add(body);
        final res = await req.close();
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in res) {
          cancellation?.throwIfCancelled();
          if (bytes.length + chunk.length > _maxResponse) {
            throw const PairviAiException('AI उत्तर बहुत बड़ा है।');
          }
          bytes.add(chunk);
        }
        return PairviAiHttpResponse(res.statusCode, bytes.takeBytes());
      })().timeout(_timeout);
    } finally {
      timer?.cancel();
      client.close(force: true);
    }
  }
}
