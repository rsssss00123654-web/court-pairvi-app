import 'dart:convert';

/// Safe, read-only presentation of an audit event linked to one case.
///
/// Only bounded, allow-listed C04 transfer/reopen details are presented.
/// Raw payloads, entity IDs and unrelated audit details remain hidden.
class CaseAuditTimelineItem {
  final int id;
  final String label;
  final DateTime? occurredAt;
  final String detail;

  const CaseAuditTimelineItem({
    required this.id,
    required this.label,
    required this.occurredAt,
    this.detail = '',
  });

  static const Map<String, String> _labels = {
    'case.created': 'मुकदमा रजिस्टर में जोड़ा गया',
    'case.updated': 'मुकदमे के रिकॉर्ड में बदलाव हुआ',
    'case.imported': 'मुकदमा आयात किया गया',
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
    'witness.observation_recorded': 'साक्षी की सुनवाई / परीक्षा का विवरण दर्ज हुआ',
    'witness.reminder_updated': 'साक्षी रिमाइंडर में बदलाव हुआ',
    'attachment.created': 'दस्तावेज़ संलग्न किया गया',
    'case_checklist.initialized': 'सुनवाई तैयारी चेकलिस्ट शुरू की गई',
    'case_checklist.item_added': 'तैयारी सूची में कार्य जोड़ा गया',
    'case_checklist.item_updated': 'तैयारी सूची की स्थिति बदली गई',
    'case_checklist.item_deleted': 'तैयारी सूची से कार्य हटाया गया',
  };

  factory CaseAuditTimelineItem.fromAuditEvent(
    Map<String, Object?> event,
  ) {
    final eventType = event['event_type'];
    final safeEventType = eventType is String ? eventType : '';
    final timestamp = event['occurred_at_utc'];
    Map<String, dynamic> details = const {};
    if (safeEventType == 'case.transferred' ||
        safeEventType == 'case.reopened') {
      final encodedDetails = event['details_json'];
      if (encodedDetails is String) {
        try {
          final decoded = jsonDecode(encodedDetails);
          if (decoded is Map) details = Map<String, dynamic>.from(decoded);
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
      if (raw.isEmpty) return '';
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

    return CaseAuditTimelineItem(
      id: event['id'] is int ? event['id'] as int : 0,
      label: _labels[safeEventType] ?? 'रजिस्टर में बदलाव दर्ज हुआ',
      occurredAt: timestamp is String ? DateTime.tryParse(timestamp) : null,
      detail: detail,
    );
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
