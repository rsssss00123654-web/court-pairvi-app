import 'dart:convert';

import '../utils/printed_ocr_parser.dart';
import 'person_details.dart';
import 'case_register_tools.dart';

/// Safe, read-only presentation of an audit event linked to one case.
///
/// Only allow-listed details are presented.
/// Raw payloads, entity IDs and unrelated audit details remain hidden.
class CaseAuditTimelineItem {
  final int id;
  final String label;
  final DateTime? occurredAt;
  final String detail;
  final bool hasOcrSources;

  const CaseAuditTimelineItem({
    required this.id,
    required this.label,
    required this.occurredAt,
    this.detail = '',
    this.hasOcrSources = false,
  });

  static const Map<String, String> _labels = {
    'case.created': 'मुकदमा रजिस्टर में जोड़ा गया',
    'case.updated': 'मुकदमे के रिकॉर्ड में बदलाव हुआ',
    'case.imported': 'मुकदमा आयात किया गया',
    'case.ocr_confirmed': 'OCR का स्रोत दर्ज हुआ',
    'case.transferred': 'मुकदमा दूसरे न्यायालय में स्थानांतरित किया गया',
    'case.reopened': 'निस्तारित मुकदमा कारण सहित फिर खोला गया',
    'case.archived': 'निस्तारित मुकदमा आर्काइव किया गया',
    'case.unarchived': 'मुकदमा आर्काइव से वापस लाया गया',
    'case.deleted': 'मुकदमा रीसायकल बिन में भेजा गया',
    'case.restored': 'मुकदमा रीसायकल बिन से Restore किया गया',
    'case.purged': 'मुकदमा स्थायी रूप से हटाया गया',
    'case.related_linked': 'संबंधित मुकदमे लिंक किए गए',
    'case.related_unlinked': 'संबंधित मुकदमों का लिंक हटाया गया',
    'accused.replaced': 'अभियुक्तों की सूची बदली गई',
    'witnesses.replaced': 'गवाहों की सूची बदली गई',
    'witness.created': 'गवाह जोड़ा गया',
    'witness.archived': 'साक्षी आर्काइव किया गया',
    'witness.restored': 'साक्षी वापस सक्रिय किया गया',
    'witness.purged': 'साक्षी स्थायी रूप से हटाया गया',
    'witness.updated': 'साक्षी की सामान्य स्थिति बदली गई',
    'witness.observation_recorded':
        'साक्षी की सुनवाई / परीक्षा का विवरण दर्ज हुआ',
    'witness.reminder_updated': 'साक्षी रिमाइंडर में बदलाव हुआ',
    'attachment.created': 'दस्तावेज़ संलग्न किया गया',
    'case_checklist.initialized': 'सुनवाई तैयारी चेकलिस्ट शुरू की गई',
    'case_checklist.item_added': 'तैयारी सूची में कार्य जोड़ा गया',
    'case_checklist.item_updated': 'तैयारी सूची की स्थिति बदली गई',
    'case_checklist.item_deleted': 'तैयारी सूची से कार्य हटाया गया',
  };

  factory CaseAuditTimelineItem.fromAuditEvent(Map<String, Object?> event) {
    final eventType = event['event_type'];
    final safeEventType = eventType is String ? eventType : '';
    final timestamp = event['occurred_at_utc'];
    Map<String, dynamic> details = const {};
    if (safeEventType == 'case.transferred' ||
        safeEventType == 'case.reopened' ||
        safeEventType == 'case.ocr_confirmed' ||
        _labels.containsKey(safeEventType)) {
      final encodedDetails = event['details_json'];
      if (encodedDetails is String) {
        try {
          final decoded = jsonDecode(encodedDetails);
          if (decoded is Map) {
            if (safeEventType == 'case.transferred' || safeEventType == 'case.reopened' ||
                safeEventType == 'case.ocr_confirmed') {
              details = Map<String,dynamic>.from(decoded);
            } else {
              details = {'operator_label':decoded['operator_label'],
                if (safeEventType == 'case.created' || safeEventType == 'case.updated')
                  'recognized_sources':decoded['recognized_sources']};
            }
          }
        } catch (_) {
          details = const {};
        }
      }
    }

    String safeValue(String key, {int maxLength = 500}) {
      final raw = details[key];
      if (raw is! String) return '';
      final clean = raw.trim();
      if (clean.length <= maxLength) return clean;
      return '${clean.substring(0, maxLength)}…';
    }

    String displayDate(String key) {
      final raw = safeValue(key, maxLength: 10);
      if (!CaseRegisterTools.validDate(raw)) return '';
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) return '';
      final day = parsed.day.toString().padLeft(2, '0');
      final month = parsed.month.toString().padLeft(2, '0');
      return '$day-$month-${parsed.year}';
    }

    var detail = '';
    if (safeEventType == 'case.transferred') {
      final lines = <String>[
        if (safeValue('from_court', maxLength: 120).isNotEmpty)
          'पुराना न्यायालय: ${safeValue('from_court', maxLength: 120)}',
        if (safeValue('to_court', maxLength: 120).isNotEmpty)
          'नया न्यायालय: ${safeValue('to_court', maxLength: 120)}',
        if (displayDate('transfer_date').isNotEmpty)
          'स्थानांतरण तारीख़: ${displayDate('transfer_date')}',
        if (safeValue('previous_disposal_status', maxLength: 120).isNotEmpty)
          'पूर्व निस्तारण: ${safeValue('previous_disposal_status', maxLength: 120)}',
        if (safeValue('previous_disposal_note').isNotEmpty)
          'पूर्व निस्तारण विवरण: ${safeValue('previous_disposal_note')}',
        if (safeValue('reason', maxLength: 1000).isNotEmpty)
          'कारण: ${safeValue('reason', maxLength: 1000)}',
      ];
      detail = lines.join('\n');
    } else if (safeEventType == 'case.reopened') {
      final lines = <String>[
        if (safeValue('previous_disposal_status', maxLength: 120).isNotEmpty)
          'पूर्व निस्तारण: ${safeValue('previous_disposal_status', maxLength: 120)}',
        if (safeValue('previous_disposal_note').isNotEmpty)
          'पूर्व निस्तारण विवरण: ${safeValue('previous_disposal_note')}',
        if (displayDate('reopened_date').isNotEmpty)
          'फिर खोलने की तारीख़: ${displayDate('reopened_date')}',
        if (safeValue('reason', maxLength: 1000).isNotEmpty)
          'कारण: ${safeValue('reason', maxLength: 1000)}',
      ];
      detail = lines.join('\n');
    }

    if (safeEventType == 'case.ocr_confirmed') {
      detail = _ocrDetail(details['fields']);
    }

    final recognized = details['recognized_sources'];
    if (recognized is Map) {
      final entries = <String>[];
      for (final field in recognized.entries.take(30)) {
        final value = field.value;
        if (value is! Map || !const {'text','ai','ecourts'}.contains(value['kind'])) continue;
        final evidence = value['evidence']?.toString() ?? '';
        final label = switch(value['kind']) {'ecourts'=>'eCourts', 'ai'=>'AI', _=>'टेक्स्ट'};
        entries.add('$label • ${field.key}: ${evidence.length > 500 ? evidence.substring(0,500) : evidence}');
      }
      if (entries.isNotEmpty) detail = [if(detail.isNotEmpty) detail, ...entries].join('\n');
    }

    final operator = safeValue('operator_label', maxLength:80);
    if (operator.isNotEmpty) detail = [if(detail.isNotEmpty) detail, 'कर्मचारी (स्व-घोषित): $operator'].join('\n');
    return CaseAuditTimelineItem(
      id: event['id'] is int ? event['id'] as int : 0,
      label: _labels[safeEventType] ?? 'रजिस्टर में बदलाव दर्ज हुआ',
      occurredAt: timestamp is String ? DateTime.tryParse(timestamp) : null,
      detail: detail,
      hasOcrSources: safeEventType == 'case.ocr_confirmed',
    );
  }

  static String _ocrDetail(Object? fields) {
    if (fields is! List) return '';
    const labels = {
      'value': '',
      'role': 'पद',
      'phone': 'मोबाइल',
      ...PersonDetails.labels,
    };
    String values(Object? raw) {
      if (raw is! Map) return '';
      return [
        for (final entry in labels.entries)
          if (raw[entry.key] case final String value)
            if (value.isNotEmpty)
              entry.value.isEmpty ? value : '${entry.value}: $value',
      ].join(' • ');
    }

    final sections = <String>[];
    for (final row in fields.whereType<Map>()) {
      final label = PrintedOcrParser.labels[row['field']];
      final document = row['document'];
      final page = row['page'];
      final line = row['line'];
      if (label == null || document is! String || page is! int || line is! int)
        continue;
      final rowNumber = row['person_row'];
      final accepted = values(row['accepted']);
      final saved = values(row['saved']);
      final previous = row['previous'];
      final reason = row['reason'];
      final confirmation = DateTime.tryParse(
        row['confirmed_at']?.toString() ?? '',
      );
      sections.add(
        [
          '${rowNumber is int ? '$label ($rowNumber)' : label} — $saved',
          'दस्तावेज़ SHA-256: $document',
          'पृष्ठ $page, पंक्ति $line',
          if (row['continuation'] case {
            'page': final int nextPage,
            'line': final int nextLine,
            'document': final String nextDocument,
          })
            'जारी स्रोत: पृष्ठ $nextPage, पंक्ति $nextLine • SHA-256: $nextDocument',
          if (confirmation != null)
            'पुष्टि: ${confirmation.toLocal().toString().substring(0, 16)}',
          if (previous is String && previous.isNotEmpty) 'पिछला मान: $previous',
          if (accepted != saved) 'OCR मान: $accepted',
          if (reason is String && reason.isNotEmpty) 'सुधार का कारण: $reason',
        ].join('\n'),
      );
    }
    return sections.join('\n\n');
  }

  String get timestampLabel {
    final value = occurredAt;
    if (value == null) return 'समय उपलब्ध नहीं';
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year.toString().padLeft(4, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day-$month-$year • $hour:$minute';
  }
}
