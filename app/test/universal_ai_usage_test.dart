import 'package:court_pairvi_register/services/universal_ai_gateway.dart';
import 'package:court_pairvi_register/services/universal_ai_usage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements UniversalAiVaultStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async { values[name] = value; }
  @override
  Future<void> delete(String name) async { values.remove(name); }
}

void main() {
  test('partial quota response does not combine with stale limits', () async {
    final usage = UniversalAiUsage(store: _Store());
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'slot1');
    await usage.record(target, success: true, latency: Duration.zero,
      quota: const UniversalAiQuotaSnapshot(requestLimit: 10, requestsRemaining: 5));
    await usage.record(target, success: true, latency: Duration.zero,
      quota: const UniversalAiQuotaSnapshot(requestsRemaining: 20));
    final stats = (await usage.read()).single;
    expect(stats.requests, 2);
    expect(stats.requestLimit, isNull);
    expect(stats.requestsRemaining, 20);
  });

  test('concurrent model usage updates retain counts and no request content', () async {
    final store = _Store();
    final usage = UniversalAiUsage(store: store);
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'slot1');
    await Future.wait(List.generate(20, (index) => usage.record(target,
      success: index.isEven, latency: const Duration(milliseconds: 100))));
    final stats = (await usage.read()).single;
    expect(stats.requests, 20);
    expect(stats.successes, 10);
    expect(stats.failures, 10);
    expect(stats.validatedResponsePercent, 50);
    expect(stats.averageLatencyMs, 100);
    expect(store.values.values.single, isNot(contains('synthetic-secret')));
    expect(store.values.values.single, isNot(contains('court-document-text')));
  });

  test('invalid existing usage data is retained rather than overwritten', () async {
    final store = _Store();
    store.values['universal_ai_usage_v1'] = '{invalid';
    const target = UniversalAiTarget(providerId: 'openai', modelId: 'model-a', credentialSlotId: 'slot1');
    await expectLater(UniversalAiUsage(store: store).record(target,
      success: false, latency: Duration.zero), throwsFormatException);
    expect(store.values['universal_ai_usage_v1'], '{invalid');
  });
}
