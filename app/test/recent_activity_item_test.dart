import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/recent_activity_item.dart';

void main() {
  group('RecentActivityItem', () {
    test('maps known audit events to safe Hindi labels and local categories', () {
      final item = RecentActivityItem.fromAuditEvent({
        'id': 42,
        'event_type': 'hearing.created',
        'entity_type': 'hearing',
        'entity_id': 'case-private-123',
        'details_json': '{"case_name":"PRIVATE PERSON","note":"SECRET"}',
        'occurred_at_utc': '2026-12-09T06:30:00.000Z',
      });

      expect(item.id, 42);
      expect(item.label, 'सुनवाई दर्ज की गई');
      expect(item.category, 'hearing');
      expect(item.occurredAt, DateTime.utc(2026, 12, 9, 6, 30));
      expect(item.label, isNot(contains('PRIVATE')));
      expect(item.label, isNot(contains('SECRET')));
    });

    test('does not expose raw audit payload for unknown event types', () {
      final item = RecentActivityItem.fromAuditEvent({
        'id': 7,
        'event_type': 'unknown.private.event',
        'entity_type': 'case',
        'entity_id': 'private-id',
        'details_json': '{"case_name":"private name"}',
        'occurred_at_utc': '2026-12-09T06:30:00Z',
      });

      expect(item.label, 'रजिस्टर गतिविधि दर्ज हुई');
      expect(item.category, 'general');
      expect(item.label, isNot(contains('private')));
      expect(item.label, isNot(contains('unknown.private.event')));
    });

    test('maps draft lifecycle events without exposing draft contents', () {
      final created = RecentActivityItem.fromAuditEvent({
        'event_type': 'case_draft.created',
        'entity_type': 'case_draft',
        'entity_id': 'draft-private-id',
        'details_json': '{"parties":"PRIVATE PERSON","title":"SECRET"}',
      });
      final activated = RecentActivityItem.fromAuditEvent({
        'event_type': 'case_draft.activated',
        'entity_type': 'case_draft',
        'entity_id': 'draft-private-id',
        'details_json': '{"case_id":42}',
      });

      expect(created.label, 'मुकदमे का ड्राफ्ट बनाया गया');
      expect(created.category, 'case');
      expect(created.label, isNot(contains('PRIVATE')));
      expect(created.label, isNot(contains('SECRET')));
      expect(activated.label, 'ड्राफ्ट से सक्रिय मुकदमा बनाया गया');
      expect(activated.category, 'case');
    });

    test('handles missing or malformed timestamps without throwing', () {
      final missing = RecentActivityItem.fromAuditEvent({
        'event_type': 'case.created',
      });
      final malformed = RecentActivityItem.fromAuditEvent({
        'event_type': 'case.created',
        'occurred_at_utc': 'not-a-timestamp',
      });

      expect(missing.occurredAt, isNull);
      expect(malformed.occurredAt, isNull);
      expect(missing.timestampLabel, 'समय उपलब्ध नहीं');
      expect(malformed.timestampLabel, 'समय उपलब्ध नहीं');
    });

    test('keeps task lifecycle and backup events recognizable', () {
      final completed = RecentActivityItem.fromAuditEvent({
        'event_type': 'task.completed',
      });
      final restored = RecentActivityItem.fromAuditEvent({
        'event_type': 'backup.restored',
      });

      expect(completed.label, 'कार्य पूरा किया गया');
      expect(completed.category, 'task');
      expect(restored.label, 'बैकअप पुनर्स्थापित किया गया');
      expect(restored.category, 'backup');
    });
  });
}
