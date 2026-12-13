import '../models/dak_record.dart';

/// Narrow allowlist: legal identities, dates, reminders, links, source
/// documents and finalized GD snapshots cannot change through quick edit.
class DakQuickEdit {
  static const labels = {'notes': 'टिप्पणी', 'information_text': 'सूचना'};

  static String value(DakRecord record, String key) => switch (key) {
    'notes' => record.notes,
    'information_text' => record.informationText,
    _ => throw ArgumentError('यह कॉलम त्वरित संपादन के लिए उपलब्ध नहीं है।'),
  };

  static int maxLength(String key) => switch (key) {
    'notes' => 5000,
    'information_text' => DakRecord.maxInformationLength,
    _ => throw ArgumentError('अमान्य कॉलम'),
  };

  static DakRecord apply(DakRecord record, String key, String value, String version) {
    if (value.length > maxLength(key)) {
      throw const FormatException('जानकारी बहुत लंबी है।');
    }
    final next = switch (key) {
      'notes' => record.copyWith(notes: value, updatedAt: version),
      'information_text' => record.copyWith(informationText: value, updatedAt: version),
      _ => throw ArgumentError('अमान्य कॉलम'),
    };
    next.validate();
    return next;
  }
}
