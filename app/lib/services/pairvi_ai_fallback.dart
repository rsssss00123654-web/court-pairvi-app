import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'pairvi_ai.dart';
import '../utils/secure_settings.dart';
import '../utils/pdf_ocr_document.dart';

/// A fixed list of endpoints and models; arbitrary server URLs are not accepted.
enum PairviFallbackProvider {
  groq,
  openRouter,
  cloudflare;

  String get label => switch (this) {
    groq => 'Groq',
    openRouter => 'OpenRouter Free',
    cloudflare => 'Cloudflare Workers AI',
  };
  static const groqVisionModel = 'qwen/qwen3.8-27b';
  static const groqMaxImages = 3;
  static const cloudflareModel = '@cf/qwen/qwen3.8-27b';
  // A conservative app-side bound for local PDF rendering, not a claimed
  // Cloudflare platform limit.
  static const cloudflareMaxImages = 3;

  String get model => switch (this) {
    groq => 'openai/gpt-oss-120b',
    openRouter => 'openrouter/free',
    cloudflare => cloudflareModel,
  };
  String modelFor(List<PairviAiAttachment> files) =>
      this == groq && files.isNotEmpty ? groqVisionModel : model;
  String labelFor(List<PairviAiAttachment> files) =>
      this == groq
          ? (files.isEmpty ? 'Groq · GPT-OSS 120B' : 'Groq · Qwen 3.8 27B')
          : this == cloudflare ? 'Cloudflare · Qwen 3.8 27B' : label;

  Uri endpointFor({String? accountId}) {
    if (this == groq) return Uri.https('api.groq.com', '/openai/v1/chat/completions');
    if (this == openRouter) return Uri.https('openrouter.ai', '/api/v1/chat/completions');
    if (accountId == null || !PairviFallbackSettings.validAccountId(accountId)) {
      throw const PairviAiException('Cloudflare Account ID जोड़ें।',
        code: PairviAiErrorCode.missingKey);
    }
    return Uri.https('api.cloudflare.com',
      '/client/v4/accounts/$accountId/ai/v1/chat/completions');
  }

  int? get maxImages => switch (this) {
    groq => groqMaxImages,
    cloudflare => cloudflareMaxImages,
    openRouter => null,
  };

  bool supports(List<PairviAiAttachment> files) {
    if (files.isEmpty) return true;
    if (files.any((f) => f.pages < 1 ||
        !const {'image/jpeg', 'image/png', 'application/pdf'}.contains(f.mimeType) ||
        (f.mimeType != 'application/pdf' && f.pages != 1))) return false;
    final limit = maxImages;
    if (limit != null) {
      return files.fold<int>(0, (n, f) => n + f.pages) <= limit;
    }
    return files.every((f) => f.mimeType != 'application/pdf');
  }
}

/// Independent encrypted slots. Keys are never written to the register or logs.
class PairviFallbackSettings {
  static String _slot(PairviFallbackProvider p) =>
      'pairvi_ai_fallback_${p.name}_v1';

  static bool validKey(String key) =>
      key.length >= 12 && key.length <= 512 &&
      RegExp(r'^[!-~]+$').hasMatch(key);

  static const automaticOpenRouterModel = 'openrouter/free';
  static const _openRouterModelSlot = 'pairvi_openrouter_model_v1';

  static bool validOpenRouterModel(String model) =>
      model == automaticOpenRouterModel ||
      (model.length <= 200 &&
       RegExp(r'^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+:free$').hasMatch(model));

  static Future<String> readOpenRouterModel({PairviAiSettingsStore? store}) async {
    try {
      final raw = await (store == null
          ? SecureSettings.read(_openRouterModelSlot)
          : store.read(_openRouterModelSlot));
      if (raw == null) return automaticOpenRouterModel;
      if (!validOpenRouterModel(raw)) {
        throw const FormatException('OpenRouter model');
      }
      return raw;
    } catch (_) {
      throw const PairviAiException('OpenRouter मॉडल सेटिंग पढ़ी नहीं जा सकी।',
        code: PairviAiErrorCode.storage);
    }
  }

  static Future<void> saveOpenRouterModel(String input, {PairviAiSettingsStore? store}) async {
    final model = input.trim();
    if (!validOpenRouterModel(model)) {
      throw const PairviAiException('मुफ्त मॉडल की पूरी ID (:free) लिखें।',
        code: PairviAiErrorCode.modelNotSelected);
    }
    try {
      await (store == null ? SecureSettings.write(_openRouterModelSlot, model)
          : store.write(_openRouterModelSlot, model));
    } catch (_) {
      throw const PairviAiException('OpenRouter मॉडल सुरक्षित नहीं हुआ।',
        code: PairviAiErrorCode.storage);
    }
  }

  static bool validAccountId(String value) =>
      RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value);

  /// Store the Cloudflare token and its account together to avoid mismatched
  /// credentials after a partial settings update.
  static Future<({String token, String accountId})?> readCloudflare({
    PairviAiSettingsStore? store,
  }) async {
    try {
      final slot = _slot(PairviFallbackProvider.cloudflare);
      final raw = await (store == null ? SecureSettings.read(slot) : store.read(slot));
      if (raw == null) return null;
      final value = jsonDecode(raw);
      if (value is! Map || value['token'] is! String ||
          value['accountId'] is! String) return null;
      final token = value['token'] as String;
      final accountId = value['accountId'] as String;
      return validKey(token) && validAccountId(accountId)
          ? (token: token, accountId: accountId) : null;
    } catch (_) {
      throw const PairviAiException('Cloudflare सेटिंग्स उपलब्ध नहीं हैं।',
        code: PairviAiErrorCode.storage);
    }
  }

  static Future<String?> read(PairviFallbackProvider p,
      {PairviAiSettingsStore? store}) async {
    if (p == PairviFallbackProvider.cloudflare) {
      return (await readCloudflare(store: store))?.token;
    }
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
      {PairviAiSettingsStore? store, String? accountId}) async {
    final key = input.trim();
    if (!validKey(key)) {
      throw const PairviAiException('मान्य API Key लिखें।',
        code: PairviAiErrorCode.invalidKeyFormat);
    }
    var value = key;
    if (p == PairviFallbackProvider.cloudflare) {
      final account = accountId?.trim() ?? '';
      if (!validAccountId(account)) {
        throw const PairviAiException('Cloudflare का 32-अक्षर Account ID लिखें।',
          code: PairviAiErrorCode.invalidKeyFormat);
      }
      value = jsonEncode({'token': key, 'accountId': account.toLowerCase()});
    }
    try {
      await (store == null ? SecureSettings.write(_slot(p), value)
          : store.write(_slot(p), value));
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

  /// Prepare the entire Groq document set locally and preserve GLOBAL page
  /// numbering. Never truncate, sample or upload the original PDF bytes.
  static Future<List<PairviAiAttachment>> prepareAttachments(
    PairviFallbackProvider provider, List<PairviAiAttachment> attachments, {
    PairviAiCancellation? cancellation,
    Future<List<Uint8List>> Function(PairviAiAttachment, PairviAiCancellation?)? rasterizePdf,
  }) async {
    cancellation?.throwIfCancelled();
    PairviAiClient.validateAttachments(attachments);
    if (!provider.supports(attachments)) {
      throw const PairviAiException(
        'इस AI की फोटो/PDF सीमा से अधिक दस्तावेज़ हैं।',
        code: PairviAiErrorCode.requestRejected,
      );
    }
    final result = <PairviAiAttachment>[];
    for (final attachment in attachments) {
      cancellation?.throwIfCancelled();
      if (attachment.mimeType != 'application/pdf') {
        result.add(attachment);
        continue;
      }
      final images = await (rasterizePdf ?? _rasterizePdf)(attachment, cancellation);
      cancellation?.throwIfCancelled();
      if (images.length != attachment.pages) {
        throw const PairviAiException('PDF के सभी पृष्ठ तैयार नहीं हो सके।',
          code: PairviAiErrorCode.requestRejected);
      }
      for (var i = 0; i < images.length; i++) {
        result.add(PairviAiAttachment(name: '${attachment.name} · ${i + 1}',
          bytes: images[i], mimeType: 'image/png', pages: 1));
      }
    }
    PairviAiClient.validateAttachments(result);
    return List.unmodifiable(result);
  }

  static Future<List<Uint8List>> _rasterizePdf(
    PairviAiAttachment attachment, PairviAiCancellation? cancellation,
  ) async {
    PdfDocument? document;
    try {
      await pdfrxFlutterInitialize();
      cancellation?.throwIfCancelled();
      document = await PdfDocument.openData(attachment.bytes);
      cancellation?.throwIfCancelled();
      if (document.isEncrypted || document.pages.length != attachment.pages ||
          document.pages.length > PairviFallbackProvider.groqMaxImages) {
        throw const PairviAiException('PDF के पृष्ठ या पासवर्ड की जाँच असफल रही।',
          code: PairviAiErrorCode.requestRejected);
      }
      final images = <Uint8List>[];
      var bytes = 0;
      for (final page in document.pages) {
        cancellation?.throwIfCancelled();
        final image = await PdfOcrDocument.renderPage(page, maxSide: 1800);
        cancellation?.throwIfCancelled();
        bytes += image.length;
        if (bytes > PairviAiClient.maxFileBytes) {
          throw const PairviAiException('PDF के चित्र 7 MB की सीमा से बड़े हैं।',
            code: PairviAiErrorCode.requestRejected);
        }
        images.add(image);
      }
      return images;
    } on PairviAiException {
      rethrow;
    } catch (_) {
      cancellation?.throwIfCancelled();
      throw const PairviAiException('PDF को फोन पर फोटो में नहीं बदला जा सका।',
        code: PairviAiErrorCode.requestRejected);
    } finally {
      await document?.dispose();
    }
  }

  /// Reuse the existing bounded instruction, history, evidence and schema.
  /// This synchronous builder accepts only already prepared image attachments.
  static Map<String, Object> requestBody(PairviFallbackProvider provider,
      String instruction, {
    required bool caseOnly,
    List<PairviAiAttachment> attachments = const [],
    List<PairviAiHistoryTurn> history = const [],
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    String? openRouterModel,
  }) {
    if (openRouterModel != null &&
        (provider != PairviFallbackProvider.openRouter ||
         !PairviFallbackSettings.validOpenRouterModel(openRouterModel))) {
      throw const PairviAiException('OpenRouter मॉडल अमान्य है।',
        code: PairviAiErrorCode.modelNotSelected);
    }
    if (!provider.supports(attachments) ||
        attachments.any((a) => a.mimeType == 'application/pdf')) {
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
          if (data is! Map ||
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
      'model': openRouterModel ?? provider.modelFor(attachments),
      'messages': messages,
      'response_format': {'type': 'json_object'},
      if (provider == PairviFallbackProvider.groq) ...{
        'max_completion_tokens': 3072,
        if (attachments.isNotEmpty) 'reasoning_effort': 'none',
      } else if (provider == PairviFallbackProvider.cloudflare) ...{
        'max_completion_tokens': 4096,
        'reasoning_effort': 'low',
        'stream': false,
      } else ...{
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
    final prepared = await prepareAttachments(provider, attachments,
      cancellation: cancellation);
    cancellation?.throwIfCancelled();
    final selectedModel = provider == PairviFallbackProvider.openRouter
        ? await PairviFallbackSettings.readOpenRouterModel(store: store) : null;
    final body = requestBody(provider, instruction, caseOnly: caseOnly,
      attachments: prepared, history: history, form: form, eventKind: eventKind,
      openRouterModel: selectedModel);
    final cloud = provider == PairviFallbackProvider.cloudflare
        ? await PairviFallbackSettings.readCloudflare(store: store) : null;
    final current = provider == PairviFallbackProvider.cloudflare
        ? cloud?.token
        : await PairviFallbackSettings.read(provider, store: store);
    cancellation?.throwIfCancelled();
    if (current == null || current != apiKey) {
      throw const PairviAiException('Fallback Key बदल गई है।',
        code: PairviAiErrorCode.settingsChanged);
    }
    final endpoint = provider.endpointFor(accountId: cloud?.accountId);
    await PairviAiSettings.reserveRequest(store: store);
    cancellation?.throwIfCancelled();
    final PairviAiHttpResponse response;
    try {
      final pending = transport == null
          ? _send(endpoint, apiKey, utf8.encode(jsonEncode(body)), cancellation)
          : transport.send(method: 'POST', uri: endpoint,
              headers: {'Authorization': 'Bearer $apiKey'},
              body: utf8.encode(jsonEncode(body)), timeout: _timeout,
              maxResponseBytes: _maxResponse);
      response = await (cancellation?.waitFor(pending.timeout(_timeout)) ?? pending.timeout(_timeout));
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
        404 || 410 => PairviAiErrorCode.modelUnavailable,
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
      // Cloudflare's compatible API normally returns choices at the root.
      // Accept the documented REST envelope as well when it contains the
      // same complete chat-completion schema; never accept a failed envelope.
      final envelope = provider == PairviFallbackProvider.cloudflare &&
          root is Map && root['success'] == true && root['result'] is Map
          ? root['result'] : root;
      final choices = envelope is Map ? envelope['choices'] : null;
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
    final removeListener = cancellation?.onCancel(() => client.close(force: true));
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
      removeListener?.call();
      client.close(force: true);
    }
  }
}
