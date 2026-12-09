import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/audit_trail_service.dart';

void main() {
  group('AuditTrailService', () {
    final key = List<int>.generate(32, (index) => index);

    test('accepts a correctly chained authenticated event', () async {
      const details = '{"field":"next_date"}';
      const time = '2026-12-09T00:00:00.000Z';
      final digest = await AuditTrailService.calculateDigest(
        key: key,
        id: 1,
        occurredAtUtc: time,
        eventType: 'case.updated',
        entityType: 'case',
        entityId: '12',
        detailsJson: details,
        previousDigest: 'GENESIS',
      );
      final rows = <Map<String, Object?>>[
        {
          'id': 1,
          'occurred_at_utc': time,
          'event_type': 'case.updated',
          'entity_type': 'case',
          'entity_id': '12',
          'details_json': details,
          'previous_digest': 'GENESIS',
          'digest': digest,
        },
      ];

      expect(
        await AuditTrailService.verifyRows(
          rows,
          encodedKey: base64UrlEncode(key),
        ),
        isTrue,
      );
    });

    test('rejects changed details, a broken link, or a skipped sequence', () async {
      final digest = await AuditTrailService.calculateDigest(
        key: key,
        id: 1,
        occurredAtUtc: '2026-12-09T00:00:00.000Z',
        eventType: 'case.created',
        entityType: 'case',
        entityId: '7',
        detailsJson: '{}',
        previousDigest: 'GENESIS',
      );
      final original = <String, Object?>{
        'id': 1,
        'occurred_at_utc': '2026-12-09T00:00:00.000Z',
        'event_type': 'case.created',
        'entity_type': 'case',
        'entity_id': '7',
        'details_json': '{}',
        'previous_digest': 'GENESIS',
        'digest': digest,
      };

      final changed = Map<String, Object?>.from(original)
        ..['details_json'] = '{"changed":true}';
      final brokenLink = Map<String, Object?>.from(original)
        ..['previous_digest'] = 'incorrect';
      final skipped = Map<String, Object?>.from(original)..['id'] = 2;

      for (final rows in [
        [changed],
        [brokenLink],
        [skipped],
      ]) {
        expect(
          await AuditTrailService.verifyRows(
            rows,
            encodedKey: base64UrlEncode(key),
          ),
          isFalse,
        );
      }
    });

    test('rejects an invalid or non-256-bit backup key', () async {
      expect(
        await AuditTrailService.verifyRows(
          <Map<String, Object?>>[],
          encodedKey: 'not-a-key',
        ),
        isFalse,
      );
      expect(
        await AuditTrailService.verifyRows(
          <Map<String, Object?>>[],
          encodedKey: base64UrlEncode([1, 2, 3]),
        ),
        isFalse,
      );
    });
  });
}
