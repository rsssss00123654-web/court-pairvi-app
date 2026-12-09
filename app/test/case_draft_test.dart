import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_draft.dart';

void main() {
  group('CaseDraft', () {
    test('reads a versioned payload without creating an active case', () {
      final payload = {
        'version': 1,
        'fields': {'mukadmaNo': '12/2026', 'parties': 'राज्य बनाम परीक्षण'},
        'accused': [
          {'name': 'अभियुक्त 1', 'custody': 'ज़मानत पर'},
        ],
        'witnesses': <Map<String, Object?>>[],
      };
      final draft = CaseDraft.fromMap({
        'id': 9,
        'title': 'राज्य बनाम परीक्षण',
        'payload_json': jsonEncode(payload),
        'created_at_utc': '2026-12-09T05:00:00.000Z',
        'updated_at_utc': '2026-12-09T06:00:00.000Z',
      });

      expect(draft.id, 9);
      expect(draft.payload?['fields']['mukadmaNo'], '12/2026');
      expect(draft.payload?['accused'], hasLength(1));
      expect(draft.updatedAtUtc, '2026-12-09T06:00:00.000Z');
    });

    test('rejects malformed or unsupported payload versions safely', () {
      final malformed = CaseDraft.fromMap({
        'id': 1,
        'title': 'अपूर्ण ड्राफ्ट',
        'payload_json': '{not-json',
      });
      final unsupported = CaseDraft.fromMap({
        'id': 2,
        'title': 'अपूर्ण ड्राफ्ट',
        'payload_json': jsonEncode({'version': 2, 'fields': {}}),
      });
      final missingFields = CaseDraft.fromMap({
        'id': 3,
        'title': 'अपूर्ण ड्राफ्ट',
        'payload_json': jsonEncode({'version': 1}),
      });

      expect(malformed.payload, isNull);
      expect(unsupported.payload, isNull);
      expect(missingFields.payload, isNull);
    });
  });
}
