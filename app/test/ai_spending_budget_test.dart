import 'package:court_pairvi_register/services/ai_spending_budget.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements SecureValueStore {
  final data = <String, String>{};
  bool failWrites = false;
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('storage failure');
    data[key] = value;
  }
}

void main() {
  final day = DateTime.utc(2027, 1, 1);
  test('concurrent reservations cannot exceed daily or monthly limit', () async {
    final store = _Store();
    final first = AiSpendingBudget(store: store);
    final second = AiSpendingBudget(store: store);
    await first.setLimits(daily: 100, monthly: 150);
    final results = await Future.wait(List.generate(10, (i) async {
      try { return await (i.isEven ? first : second).reserve(30, now: day); }
      catch (_) { return null; }
    }));
    expect(results.whereType<String>().length, 3);
    await expectLater(first.reserve(61, now: day.add(const Duration(days: 1))), throwsStateError);
    expect(await first.reserve(60, now: day.add(const Duration(days: 1))), isNotEmpty);
  });
  test('reservation survives restart and only explicit reconciliation releases funds', () async {
    final store = _Store();
    final budget = AiSpendingBudget(store: store);
    await budget.setLimits(daily: 100, monthly: 100);
    final id = await budget.reserve(80, now: day);
    final restarted = AiSpendingBudget(store: store);
    await expectLater(restarted.reserve(21, now: day), throwsStateError);
    await restarted.reconcile(id, 25);
    expect(await restarted.reserve(75, now: day), isNotEmpty);
    await expectLater(restarted.reconcile(id, 0), throwsStateError);
  });
  test('storage failure, corrupt state and clock rollback fail closed', () async {
    final store = _Store();
    final budget = AiSpendingBudget(store: store);
    await budget.setLimits(daily: 100, monthly: 100);
    store.failWrites = true;
    await expectLater(budget.reserve(1, now: day), throwsStateError);
    store.failWrites = false;
    await budget.reserve(1, now: day);
    await expectLater(budget.reserve(1, now: day.subtract(const Duration(days: 1))), throwsStateError);
    store.data[AiSpendingBudget.storageKey] = '{';
    await expectLater(budget.reserve(1, now: day), throwsFormatException);
  });
  test('an actual charge above the reservation is not silently capped', () async {
    final budget = AiSpendingBudget(store: _Store());
    await budget.setLimits(daily: 100, monthly: 100);
    final id = await budget.reserve(20, now: day);
    await budget.reconcile(id, 110);
    await expectLater(budget.reserve(0, now: day), throwsStateError);
  });
}
