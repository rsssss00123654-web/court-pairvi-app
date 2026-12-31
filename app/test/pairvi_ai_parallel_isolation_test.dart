import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fusion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('provider-specific failure does not prevent later approved providers', () async {
    final calls = <int>[];
    final results = await PairviAiParallel.run<int>([1, 2, 3, 4], (item) async {
      calls.add(item);
      if (item == 1) {
        throw const PairviAiException('rejected', code: PairviAiErrorCode.requestRejected);
      }
      return const PairviAiPlan(PairviAiAction.caseDraft);
    }, active: () => true);
    expect(calls, contains(4));
    expect(results, hasLength(4));
    expect(results.first.error?.code, PairviAiErrorCode.requestRejected);
    expect(results.last.plan, isNotNull);
  });

  test('device-wide budget exhaustion stops subsequent waves', () async {
    final calls = <int>[];
    final results = await PairviAiParallel.run<int>([1, 2, 3, 4], (item) async {
      calls.add(item);
      if (item == 1) {
        throw const PairviAiException('budget', code: PairviAiErrorCode.localLimit);
      }
      return const PairviAiPlan(PairviAiAction.caseDraft);
    }, active: () => true);
    expect(calls, isNot(contains(4)));
    expect(results, hasLength(3));
  });
}
