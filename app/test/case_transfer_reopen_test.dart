import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_audit_timeline_item.dart';

void main() {
  group('C04 transfer and reopen timeline entries', () {
    test('shows old court, new court, date, former outcome and transfer reason', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 12,
        'event_type': 'case.transferred',
        'occurred_at_utc': '2026-12-09T08:30:00.000Z',
        'entity_id': '71',
        'details_json': jsonEncode({
          'from_court': 'ACJM',
          'to_court': 'ASJ / ADJ',
          'transfer_date': '2026-12-09',
          'previous_disposal_status': 'दोषमुक्ति (Acquittal)',
          'previous_disposal_note': 'पुराना निर्णय',
          'reason': 'प्रशासनिक आदेश',
        }),
      });

      expect(item.label, 'मुकदमा दूसरे न्यायालय में स्थानांतरित किया गया');
      expect(item.detail, contains('पुराना न्यायालय: ACJM'));
      expect(item.detail, contains('नया न्यायालय: ASJ / ADJ'));
      expect(item.detail, contains('स्थानांतरण तारीख़: 09-12-2026'));
      expect(item.detail, contains('पूर्व निस्तारण: दोषमुक्ति (Acquittal)'));
      expect(item.detail, contains('पूर्व निस्तारण विवरण: पुराना निर्णय'));
      expect(item.detail, contains('कारण: प्रशासनिक आदेश'));
      expect(item.detail, isNot(contains('entity_id')));
    });

    test('does not normalize impossible historical dates', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'event_type': 'case.transferred',
        'details_json': jsonEncode({
          'transfer_date': '2026-02-30',
          'from_court': 'ACJM',
        }),
      });
      expect(item.detail, contains('ACJM'));
      expect(item.detail, isNot(contains('स्थानांतरण तारीख़')));
    });

    test('shows previous disposal and required reopen reason', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 13,
        'event_type': 'case.reopened',
        'occurred_at_utc': '2026-12-09T09:00:00.000Z',
        'details_json': jsonEncode({
          'previous_disposal_status': 'सज़ा (Conviction)',
          'previous_disposal_note': 'पूर्व दण्डादेश',
          'reopened_date': '2026-12-09',
          'reason': 'अपील आदेश के अनुपालन में',
        }),
      });

      expect(item.label, 'निस्तारित मुकदमा कारण सहित फिर खोला गया');
      expect(item.detail, contains('पूर्व निस्तारण: सज़ा (Conviction)'));
      expect(item.detail, contains('पूर्व निस्तारण विवरण: पूर्व दण्डादेश'));
      expect(item.detail, contains('फिर खोलने की तारीख़: 09-12-2026'));
      expect(item.detail, contains('कारण: अपील आदेश के अनुपालन में'));
    });

    test('does not expose arbitrary audit details for other event types', () {
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 14,
        'event_type': 'case.updated',
        'occurred_at_utc': '2026-12-09T09:10:00.000Z',
        'entity_id': '71',
        'details_json': jsonEncode({
          'reason': 'PRIVATE REASON',
          'parties': 'PRIVATE PARTY',
        }),
      });

      expect(item.detail, isEmpty);
      expect(item.label, 'मुकदमे के रिकॉर्ड में बदलाव हुआ');
    });

    test('bounds very long transfer reasons before display', () {
      final longReason = List<String>.filled(600, 'कारण').join();
      final item = CaseAuditTimelineItem.fromAuditEvent({
        'id': 15,
        'event_type': 'case.transferred',
        'occurred_at_utc': '2026-12-09T09:20:00.000Z',
        'details_json': jsonEncode({
          'from_court': 'ACJM',
          'to_court': 'ASJ',
          'transfer_date': '2026-12-09',
          'reason': longReason,
        }),
      });

      expect(item.detail.length, lessThan(1400));
      expect(item.detail, contains('…'));
    });
  });
}
