/// Safe, read-only presentation of an audit event linked to one case.
///
/// Raw details_json, entity IDs and document/case names are intentionally
/// excluded so timeline rendering cannot disclose sensitive payloads.
class CaseAuditTimelineItem {
  final int id;
  final String label;
  final DateTime? occurredAt;

  const CaseAuditTimelineItem({
    required this.id,
    required this.label,
    required this.occurredAt,
  });

  static const Map<String, String> _labels = {
    'case.created': 'मुकदमा रजिस्टर में जोड़ा गया',
    'case.updated': 'मुकदमे के रिकॉर्ड में बदलाव हुआ',
    'case.imported': 'मुकदमा आयात किया गया',
    'accused.replaced': 'अभियुक्तों की सूची बदली गई',
    'witnesses.replaced': 'गवाहों की सूची बदली गई',
    'witness.created': 'गवाह जोड़ा गया',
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
    return CaseAuditTimelineItem(
      id: event['id'] is int ? event['id'] as int : 0,
      label: _labels[safeEventType] ?? 'रजिस्टर में बदलाव दर्ज हुआ',
      occurredAt: timestamp is String ? DateTime.tryParse(timestamp) : null,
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
