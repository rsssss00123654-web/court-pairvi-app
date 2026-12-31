import 'dart:convert';

import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:court_pairvi_register/services/universal_ai_pairvi.dart';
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

class _Transport implements UniversalAiTransport {
  _Transport(this.content);
  final String content;
  Uri? uri;
  @override
  Future<UniversalAiHttpResponse> send({required String method, required Uri endpoint,
      required Map<String, String> headers, required List<int> body,
      required Duration timeout, required int maxResponseBytes}) async {
    uri = endpoint;
    return UniversalAiHttpResponse(200, utf8.encode(jsonEncode({
      'choices': [{'finish_reason': 'stop', 'message': {'content': content}}],
    })));
  }
}

void main() {
  test('text extraction uses the court decoder and drops unsupported evidence', () async {
    final content = jsonEncode({'action': 'caseDraft', 'query': '', 'cases': [
      {'fields': [
        {'key': 'case_no', 'value': '123/2026', 'evidence': '123/2026', 'page': 0},
        {'key': 'crime_no', 'value': '999/2026', 'evidence': '999/2026', 'page': 0},
      ], 'people': []},
    ]});
    final transport = _Transport(content);
    final store = _Store();
    final plan = await const UniversalAiPairviBridge().propose(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      model: 'model-a', instruction: 'मुकदमा संख्या 123/2026', caseOnly: true,
      transport: transport, store: store,
    );
    expect(plan.cases.single.value('case_no'), '123/2026');
    expect(plan.cases.single.value('crime_no'), isEmpty);
    expect(transport.uri?.host, 'api.openai.com');
    expect(store.values.values.any((value) => value.endsWith(':1')), isTrue);
  });

  test('navigation output is rejected for case-only forms', () async {
    final transport = _Transport(jsonEncode({'action': 'register', 'query': '', 'cases': []}));
    await expectLater(const UniversalAiPairviBridge().propose(
      provider: UniversalAiProviderRegistry()['openai']!, apiKey: 'synthetic-key',
      model: 'model-a', instruction: 'मुकदमा संख्या 123/2026', caseOnly: true,
      transport: transport, store: _Store(),
    ), throwsA(isA<PairviAiException>()));
  });
}
