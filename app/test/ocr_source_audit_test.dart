import 'dart:convert';

import 'package:court_pairvi_register/models/case_audit_timeline_item.dart';
import 'package:court_pairvi_register/models/ocr_source_audit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = OcrSourceSelection(
    document: List.filled(64, 'a').join(),
    page: 2,
    line: 4,
    confirmedAt: DateTime.utc(2026, 12, 11, 10),
    accepted: const {'value': 'राम', 'relative_name': 'मोहन'},
    previous: 'पुराना मान',
  );

  test(
    'restoring a draft keeps document and the originally selected values',
    () {
      final restored = OcrSourceSelection.fromDraft(
        jsonDecode(jsonEncode(source.toDraft())),
      );
      expect(restored?.toDraft(), source.toDraft());
      expect(
        OcrSourceSelection.fromDraft({'document': '/path/to/source'}),
        isNull,
      );
    },
  );

  test('physical PDF pages above the selected-page limit survive audit restore', () {
    final restored = OcrSourceSelection.fromDraft({
      ...source.toDraft(),
      'page': 21,
      'continuation': {'document': source.document, 'page': 27, 'line': 1},
    });
    expect(restored?.page, 21);
    expect(restored?.continuation?['page'], 27);
    expect(OcrSourceSelection.fromDraft({...source.toDraft(), 'page': 0}), isNull);
  });

  test(
    'tracks edits to sourced person fields and keeps their row references',
    () {
      final unchanged = OcrFieldAudit(
        'witness',
        source,
        source.accepted,
        personRow: 1,
      );
      final corrected = OcrFieldAudit('witness', source, const {
        'value': 'राम',
        'relative_name': 'सोहन',
      }, personRow: 2);
      expect(unchanged.corrected, isFalse);
      expect(corrected.corrected, isTrue);
      expect(
        unchanged.toAudit(correctionReason: 'मूल पत्र देखा'),
        isNot(contains('reason')),
      );
      final entry = corrected.toAudit(correctionReason: 'मूल पत्र देखा');
      expect(entry['person_row'], 2);
      expect(entry['reason'], 'मूल पत्र देखा');
      expect(entry['accepted'], source.accepted);
    },
  );

  test('case history presents confirmed evidence and the final and previous values', () {
    final entry = OcrFieldAudit('thana', source, const {'value': 'नया मान'});
    final timeline = CaseAuditTimelineItem.fromAuditEvent({
      'event_type': 'case.ocr_confirmed',
      'details_json': jsonEncode({
        'fields': [
          entry.toAudit(
            previousValue: 'डेटाबेस मान',
            correctionReason: 'मूल पत्र देखा',
          ),
        ],
        'internal_path': '/private/input.pdf',
      }),
    });
    expect(timeline.detail, contains(source.document));
    expect(timeline.detail, contains('पृष्ठ 2, पंक्ति 4'));
    expect(timeline.detail, contains('डेटाबेस मान'));
    expect(timeline.detail, contains('नया मान'));
    expect(timeline.detail, contains('मूल पत्र देखा'));
    expect(timeline.detail, isNot(contains('/private/input.pdf')));
  });
}
