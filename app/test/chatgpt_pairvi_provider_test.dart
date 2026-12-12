import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/chatgpt_plan_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fusion.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async { values[key] = value; }
  @override
  Future<void> delete(String key) async { values.remove(key); }
}

void main() {
  test('ChatGPT uses only documented delegated Responses fields', () {
    final body = chatGptProposalBody('test-model', 'अपराध संख्या 12', caseOnly: true);
    expect(body['model'], 'test-model');
    expect(body['store'], false);
    expect(body['stream'], true);
    expect(body.keys.toSet(), {'model', 'input', 'instructions', 'store', 'stream'});
    expect(body['instructions'], contains('JSON schema'));
    final message = (body['input'] as List).single as Map;
    expect(message['role'], 'user');
    expect((message['content'] as List).first['type'], 'input_text');
    expect(jsonEncode(body), contains('अपराध संख्या 12'));
  });

  test('previous policies keep combined subset and add ChatGPT last in fallback', () {
    final old = const PairviAiPolicy().toJson();
    old['order'] = ['gemini', 'groq', 'openRouter', 'cloudflare', 'custom1', 'custom2'];
    old['combined'] = ['gemini', 'groq'];
    final migrated = PairviAiPolicy.fromJson(old);
    expect(migrated.order.last, PairviAiProvider.chatgpt);
    expect(migrated.combined, [PairviAiProvider.gemini, PairviAiProvider.groq]);
    expect(const PairviAiPolicy().combined, isNot(contains(PairviAiProvider.chatgpt)));
    final chosen = migrated.copyWith(mode: PairviAiMode.single, single: PairviAiProvider.chatgpt);
    expect(PairviAiPolicy.fromJson(chosen.toJson()).providers, [PairviAiProvider.chatgpt]);
    final parallel = migrated.copyWith(mode: PairviAiMode.combined, parallel: true,
      combined: [PairviAiProvider.gemini, PairviAiProvider.chatgpt]);
    expect(PairviAiPolicy.fromJson(parallel.toJson()).providers, parallel.combined);
  });

  test('model/account snapshot survives storage and fails closed if changed', () async {
    final store = _Store();
    expect(await ChatGptPlanSelection.read(store: store), isNull);
    await store.write(ChatGptPlanSelection.storageKey,
        jsonEncode({'id': 'oaiapp_mock', 'model': 'model-a'}));
    final selection = await ChatGptPlanSelection.read(store: store);
    expect(selection!.sameAs(const ChatGptPlanSelection('oaiapp_mock', 'model-a')), isTrue);
    expect(selection.sameAs(const ChatGptPlanSelection('oaiapp_mock', 'model-b')), isFalse);
    await store.write(ChatGptPlanSelection.storageKey, '{"id":"bad"}');
    await expectLater(ChatGptPlanSelection.read(store: store), throwsA(isA<PairviAiException>()));
  });

  test('photo and PDF convert to inline inputs with global page instructions', () {
    final photo = PairviAiAttachment(name: 'a.jpg', bytes: Uint8List.fromList([255,216,255,217]),
      mimeType: 'image/jpeg', pages: 1);
    final pdf = PairviAiAttachment(name: 'b.pdf', bytes: Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF')),
      mimeType: 'application/pdf', pages: 2);
    final body = chatGptProposalBody('vision', 'Extract', caseOnly: true, attachments: [photo, pdf]);
    final parts = ((body['input'] as List).last as Map)['content'] as List;
    expect(parts.where((p) => p['type'] == 'input_image').single['image_url'],
      startsWith('data:image/jpeg;base64,'));
    expect(parts.where((p) => p['type'] == 'input_file').single['file_data'],
      startsWith('data:application/pdf;base64,'));
    expect(jsonEncode(parts), contains('GLOBAL evidence pages 2 through 3'));
  });

  test('subscription quota SSE error remains distinct from policy refusal', () {
    final stream = 'data: ${jsonEncode({'type':'response.failed', 'response': {'error': {'code':'subscription_sharing_usage_limit_exceeded'}}})}\n\n';
    expect(() => chatGptCompletedText(stream),
      throwsA(isA<ChatGptPlanException>().having((e) => e.code, 'code', PairviAiErrorCode.quotaExceeded)));
  });
}
