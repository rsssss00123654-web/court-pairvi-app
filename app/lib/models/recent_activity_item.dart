import 'package:intl/intl.dart';

/// Privacy-safe presentation model for a single authenticated audit event.
///
/// Only the event category and timestamp are exposed to the dashboard. Entity
/// IDs and details_json are deliberately never copied into this model.
class RecentActivityItem {
  final int? id;
  final String label;
  final String category;
  final DateTime? occurredAt;

  const RecentActivityItem({
    required this.id,
    required this.label,
    required this.category,
    required this.occurredAt,
  });

  static const Map<String, String> _labels = {
    'case.created': 'मुकदमा जोड़ा गया',
    'case.updated': 'मुकदमे में बदलाव किया गया',
    'case.transferred': 'मुकदमा दूसरे न्यायालय में स्थानांतरित किया गया',
    'case.reopened': 'निस्तारित मुकदमा फिर खोला गया',
    'case.deleted': 'मुकदमा हटाया गया',
    'case.deleted_all': 'रजिस्टर के मुकदमे रीसायकल बिन में भेजे गए',
    'case.archived': 'निस्तारित मुकदमा आर्काइव किया गया',
    'case.unarchived': 'मुकदमा आर्काइव से वापस लाया गया',
    'case.restored': 'मुकदमा रीसायकल बिन से Restore किया गया',
    'case.purged': 'मुकदमा स्थायी रूप से हटाया गया',
    'case.imported': 'मुकदमा आयात किया गया',
    'case_draft.created': 'मुकदमे का ड्राफ्ट बनाया गया',
    'case_draft.updated': 'मुकदमे का ड्राफ्ट अपडेट किया गया',
    'case_draft.deleted': 'मुकदमे का ड्राफ्ट हटाया गया',
    'case_draft.activated': 'ड्राफ्ट से सक्रिय मुकदमा बनाया गया',
    'hearing.created': 'सुनवाई दर्ज की गई',
    'witness.created': 'गवाह जोड़ा गया',
    'witness.archived': 'साक्षी आर्काइव किया गया',
    'witness.restored': 'साक्षी वापस सक्रिय किया गया',
    'witness.purged': 'साक्षी स्थायी रूप से हटाया गया',
    'witness.updated': 'गवाह की जानकारी बदली गई',
    'witness.deleted': 'गवाह हटाया गया',
    'witnesses.replaced': 'गवाहों की सूची बदली गई',
    'accused.replaced': 'अभियुक्तों की सूची बदली गई',
    'attachment.created': 'दस्तावेज़ संलग्न किया गया',
    'attachment.deleted': 'दस्तावेज़ हटाया गया',
    'attachment.renamed': 'दस्तावेज़ का नाम बदला गया',
    'task.created': 'कार्य जोड़ा गया',
    'task.updated': 'कार्य में बदलाव किया गया',
    'task.completed': 'कार्य पूरा किया गया',
    'task.reopened': 'कार्य फिर से खोला गया',
    'task.deleted': 'कार्य हटाया गया',
    'backup.export': 'सुरक्षित बैकअप बनाया गया',
    'backup.restored': 'बैकअप पुनर्स्थापित किया गया',
    'export.csv': 'CSV निर्यात किया गया',
    'report.exported': 'रिपोर्ट निर्यात की गई',
    'settings.updated': 'सेटिंग्स बदली गईं',
  };

  static const Map<String, String> _categories = {
    'case': 'case',
    'case_draft': 'case',
    'hearing': 'hearing',
    'witness': 'witness',
    'witnesses': 'witness',
    'accused': 'witness',
    'attachment': 'document',
    'task': 'task',
    'backup': 'backup',
    'export': 'document',
    'report': 'document',
    'settings': 'settings',
  };

  factory RecentActivityItem.fromAuditEvent(Map<String, Object?> event) {
    final eventType = event['event_type'];
    final safeEventType = eventType is String ? eventType : '';
    final entityType = event['entity_type'];
    final safeEntityType = entityType is String ? entityType : '';
    final category = safeEventType.contains('.')
        ? safeEventType.split('.').first
        : safeEntityType;

    final rawTimestamp = event['occurred_at_utc'];
    final parsedTimestamp = rawTimestamp is String
        ? DateTime.tryParse(rawTimestamp)
        : null;

    return RecentActivityItem(
      id: event['id'] is int ? event['id'] as int : null,
      label: _labels[safeEventType] ?? 'रजिस्टर गतिविधि दर्ज हुई',
      category: _categories[category] ?? 'general',
      occurredAt: parsedTimestamp,
    );
  }

  String get timestampLabel {
    final timestamp = occurredAt;
    if (timestamp == null) return 'समय उपलब्ध नहीं';

    final local = timestamp.toLocal();
    return '${DateFormat('dd-MM-yyyy').format(local)} • ${DateFormat('HH:mm').format(local)}';
  }
}
