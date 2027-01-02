import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/witness_event.dart';

void main() {
  test('malformed persisted event types raise a recoverable format error', () {
    expect(() => WitnessEvent.decode('[{"kind":1}]'), throwsFormatException);
    expect(() => WitnessEvent.decode(
      '[{"kind":"attendance","status":"present","date":"2026-01-01","reason":"","hearing_id":"1"}]'),
      throwsFormatException);
  });
  test('presence does not imply examination completion', () {
    const attendance = WitnessEvent(kind: 'attendance', status: 'present',
        date: '2026-12-10', hearingId: 5);
    final events = WitnessEvent.decode(WitnessEvent.encode([attendance]));
    expect(events.single.hearingId, 5);
    expect(WitnessEvent.pendingState(events), 'unknown');
  });
  test('preserves multiple hearings and partial examination', () {
    const events = [
      WitnessEvent(kind: 'attendance', status: 'absent',
          date: '2026-12-09', hearingId: 4, reason: 'बीमार'),
      WitnessEvent(kind: 'attendance', status: 'present',
          date: '2026-12-10', hearingId: 5),
      WitnessEvent(kind: 'chief', status: 'partial',
          date: '2026-12-10', hearingId: 5),
    ];
    final restored = WitnessEvent.decode(WitnessEvent.encode(events));
    expect(restored.map((e) => e.hearingId), [4, 5, 5]);
    expect(WitnessEvent.pendingState(restored), 'pending');
    expect(WitnessEvent.pendingState(restored, archived: true), 'excluded');
  });
  test('rejects missing reason, invalid date and foreign case links', () {
    expect(() => const WitnessEvent(kind: 'attendance', status: 'absent',
        date: '2026-12-10', hearingId: 5).validate(), throwsFormatException);
    expect(() => const WitnessEvent(kind: 'summons', status: 'returned',
        date: '2026-12-10').validate(), throwsFormatException);
    expect(() => const WitnessEvent(kind: 'summons', status: 'returned',
        date: '2026-12-10', reason: 'तामील नहीं हो सका').validate(), returnsNormally);
    expect(WitnessEvent.validDate('2026-02-30'), isFalse);
    const events = [WitnessEvent(kind: 'cross', status: 'complete',
        date: '2026-12-10', hearingId: 5)];
    expect(() => WitnessEvent.validateLinks(events, 7, {5: 8}, {}),
        throwsFormatException);
  });
  test('summons status transitions follow the W04 lifecycle', () {
    expect(WitnessEvent.canTransitionSummons(null, 'issued'), isTrue);
    expect(WitnessEvent.canTransitionSummons(null, 'served'), isFalse);
    expect(WitnessEvent.canTransitionSummons('issued', 'service_pending'), isTrue);
    expect(WitnessEvent.canTransitionSummons('issued', 'served'), isTrue);
    expect(WitnessEvent.canTransitionSummons('service_pending', 'failed'), isTrue);
    expect(WitnessEvent.canTransitionSummons('served', 'returned'), isTrue);
    expect(WitnessEvent.canTransitionSummons('failed', 'issued'), isTrue);
    expect(WitnessEvent.canTransitionSummons('returned', 'issued'), isTrue);
    expect(WitnessEvent.canTransitionSummons('served', 'failed'), isFalse);
    expect(WitnessEvent.canTransitionSummons('returned', 'served'), isFalse);
    expect(WitnessEvent.canTransitionSummons('issued', 'invalid'), isFalse);
  });

  test('legacy history is unknown, not zero or complete', () {
    expect(WitnessEvent.pendingState(WitnessEvent.decode(null)), 'unknown');
  });  test('legacy history is unknown, not zero or complete', () {
    expect(WitnessEvent.pendingState(WitnessEvent.decode(null)), 'unknown');
  });
}
