import 'dart:convert';
import 'package:court_pairvi_register/services/chatgpt_plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

String event(Map<String, dynamic> data) => 'data: ${jsonEncode(data)}\n\n';

void main() {
  test('PKCE S256 RFC 7636 vector', () {
    expect(chatGptPkceChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
  });
  test('callback requires correct path, unique state and code', () {
    expect(chatGptValidCallback(Uri.parse('/auth/callback?state=a&code=b'), 'a'), isTrue);
    for (final path in ['/other?state=a', '/auth/callback?state=x',
      '/auth/callback?state=a&state=a', '/auth/callback?state=a&code=b&code=c']) {
      expect(chatGptValidCallback(Uri.parse(path), 'a'), isFalse);
    }
  });
  test('plan scope must be explicit', () {
    expect(chatGptHasPlanScope('openid chatgpt.tokens.use.direct'), isTrue);
    expect(chatGptHasPlanScope('chatgpt.tokens.use.direct.extra'), isFalse);
    expect(chatGptHasPlanScope(null), isFalse);
  });
  test('catalog hides unsupported entries and duplicates', () {
    final models = chatGptVisibleModels({'models': [
      {'visibility': 'list', 'slug': 'a', 'display_name': 'A'},
      {'visibility': 'hidden', 'slug': 'b', 'display_name': 'B'},
      {'visibility': 'list', 'slug': 'a', 'display_name': 'Duplicate'},
    ]});
    expect(models.map((m) => m.slug), ['a']);
  });
  test('partial and failed responses are not successful tests', () {
    final text = event({'type': 'response.output_text.delta', 'delta': 'OK'});
    expect(chatGptCompletedText(text + event({'type': 'response.completed'})), 'OK');
    expect(() => chatGptCompletedText(text), throwsA(isA<ChatGptPlanException>()));
    expect(() => chatGptCompletedText(text + event({'type': 'response.failed'})),
        throwsA(isA<ChatGptPlanException>()));
  });
}
