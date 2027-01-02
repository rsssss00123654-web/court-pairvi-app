import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/reminder_reconciler.dart';
import 'package:court_pairvi_register/ui/app_theme.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';

class _HangingStore implements SecureValueStore {
  @override
  Future<String?> read(String key) => Completer<String?>().future;
  @override
  Future<void> write(String key, String value) async {}
}
void main() {
  testWidgets('CP-002 stalled preferences fall back within two seconds', (tester) async {
    final appearance = AppAppearance(store: _HangingStore());
    var finished = false;
    unawaited(appearance.load().then((_) => finished = true));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(finished, isTrue);
    expect(appearance.mode.value, ThemeMode.system);
    expect(appearance.textSize.value, AppTextSize.normal);
  });
  test('CP-015 failure preserves desired IDs and continues before obsolete cancellation', () async {
    final now = DateTime.utc(2026);
    final calls = <String>[];
    final success = await ReminderReconciler.reconcile(
      desired: {1: now.add(const Duration(hours: 1)), 2: now.add(const Duration(hours: 2))},
      pendingIds: [1, 2, 3], enabled: true, nowUtc: now,
      schedule: (id, _) async { calls.add('schedule $id'); if (id == 1) throw StateError('transient'); },
      cancel: (id) async { calls.add('cancel $id'); },
    );
    expect(success, isFalse);
    expect(calls, ['schedule 1', 'schedule 2', 'cancel 3']);
  });
  test('CP-004 revoked permission cleans only supplied namespace; expired entries cancel', () async {
    final now = DateTime.utc(2026);
    final cancelled = <int>[];
    await ReminderReconciler.reconcile(desired: {1: now.subtract(const Duration(seconds: 1))},
      pendingIds: [1, 2], enabled: true, nowUtc: now,
      schedule: (_, _) async => fail('expired reminder scheduled'),
      cancel: (id) async { cancelled.add(id); });
    expect(cancelled, [1, 2]);
    cancelled.clear();
    await ReminderReconciler.reconcile(desired: {1: now.add(const Duration(hours: 1))},
      pendingIds: [1], enabled: false, nowUtc: now,
      schedule: (_, _) async => fail('permission was revoked'),
      cancel: (id) async { cancelled.add(id); });
    expect(cancelled, [1]);
  });
}
