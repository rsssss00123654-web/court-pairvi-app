import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_audit_timeline_item.dart';

void main() {
  group('CaseAuditTimelineItem', () {
    test('maps case events to allow-listed Hindi labels', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 12,
        'event_type': 'case.updated',
        'entity_id': 'private-case-id',
        'details_json': '{"case_name":"PRIVATE NAME","reason":"SECRET"}',
        'occurred_at_utc': '2026-12-09T06:30:00.000Z',
      });

      expect(item.id, 12);
      expect(item.label, 'मुकदमे के रिकॉर्ड में बदलाव हुआ');
      expect(item.label, isNot(contains('PRIVATE')));
      expect(item.label, isNot(contains('SECRET')));
    });

    test('maps linked document and witness events without exposing payload', () {
      final attachment = CaseAuditTimelineItem.fromAuditEvent({
        'id': 13,
        'event_type': 'attachment.created',
        'entity_id': 'attachment-private-id',
        'details_json': '{"case_id":5,"file_name":"sensitive.pdf"}',
      });
      final witness = CaseAuditTimelineItem.fromAuditEvent({
        'id': 14,
        'event_type': 'witness.created',
        'entity_id': 'witness-private-id',
        'details_json': '{"case_id":5,"name":"PRIVATE PERSON"}',
      });

      expect(attachment.label, 'दस्तावेज़ संलग्न किया गया');
      expect(witness.label, 'गवाह जोड़ा गया');
      expect(attachment.label, isNot(contains('sensitive.pdf')));
      expect(witness.label, isNot(contains('PRIVATE PERSON')));
    });

    test('checklist audit labels never expose task titles or payload details', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 16,
        'event_type': 'case_checklist.item_added',
        'entity_id': 'private-case-id',
        'details_json': '{"title":"PRIVATE CHECKLIST TEXT"}',
      });
      expect(item.label, 'तैयारी सूची में कार्य जोड़ा गया');
      expect(item.label, isNot(contains('PRIVATE')));
    });

    test('unknown event types use a generic label', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 15,
        'event_type': 'unknown.private.event',
        'details_json': '{"secret":"do not show"}',
      });

      expect(item.label, 'रजिस्टर में बदलाव दर्ज हुआ');
      expect(item.label, isNot(contains('unknown.private.event')));
      expect(item.label, isNot(contains('secret')));
    });

    test('malformed or missing timestamps are handled safely', () {
      final missing = CaseAuditTimelineItem.fromAuditEvent({'id': 1});
      final malformed = CaseAuditTimelineItem.fromAuditEvent({
        'id': 2,
        'occurred_at_utc': 'not-a-date',
      });

      expect(missing.occurredAt, isNull);
      expect(malformed.occurredAt, isNull);
      expect(missing.timestampLabel, 'समय उपलब्ध नहीं');
      expect(malformed.timestampLabel, 'समय उपलब्ध नहीं');
    });
  });
}
