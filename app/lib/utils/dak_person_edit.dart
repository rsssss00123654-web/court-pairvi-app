import '../models/dak_record.dart';
import 'dak_person_identity.dart';

/// A labelled editor of existing role fields, not a new database column.
/// Omitted roles keep their old values; empty labelled roles clear explicitly.
class DakPersonEdit {
  /// An explicit edit targets one displayed role. Keeping an old component
  /// in the combined text also keeps its original stored value. Omitting a
  /// component clears it only if the role projection previously displayed it.
  /// Unknown ownership is left unchanged.
  static Map<String, String> editIdentity(
    DakRecord record,
    String role,
    String text,
  ) {
    final subject = record.value('subject');
    if (!record.category.personIdentityLabels(subject).containsKey(role))
      return const {};
    final value = text.trim();
    final previous = record.personIdentity(role);
    if (value == previous.trim()) return const {};
    return {
      role: value,
      for (final key in record.category.personComponentKeys(subject))
        if (record.category.personLegacyOwner(key, subject) == role &&
            record.value(key).trim().isNotEmpty &&
            DakPersonIdentity.coversLegacyComponent(previous, record.value(key)) &&
            !DakPersonIdentity.coversLegacyComponent(value, record.value(key)))
          key: '',
    };
  }

  static List<String> keys(DakCategory category, {String subject = ''}) => [
    for (final key in DakRecord.personFieldKeys)
      if (category.fieldsForSubject(subject).contains(key)) key,
  ];

  static String label(DakCategory category, String key) =>
      category == DakCategory.application1734 && key == 'applicant_name'
      ? 'प्रार्थी'
      : DakRecord.fieldLabels[key]!;

  static String format(DakCategory category, Map<String, String> fields) => [
    for (final key in keys(category, subject: fields['subject'] ?? ''))
      '${label(category, key)}: ${fields[key] ?? ''}',
  ].join('\n');

  static Map<String, String> parse(
    DakCategory category,
    String text, {
    String subject = '',
  }) {
    if (text.length > 24000) {
      throw const FormatException('नाम एवं पता बहुत लंबा है।');
    }
    final labels = {
      for (final key in keys(category, subject: subject))
        label(category, key): key,
    };
    final result = <String, String>{};
    String? current;
    for (final line
        in text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
      final match = RegExp(r'^\s*([^:：]+)[:：](.*)$').firstMatch(line);
      final name = match?.group(1)?.trim();
      final key = name == null ? null : labels[name];
      if (key != null) {
        if (result.containsKey(key)) {
          throw FormatException(
            '$name दो बार लिखा है। एक ही खाने में पूरा विवरण लिखें।',
          );
        }
        current = key;
        result[key] = match!.group(2)!.trimLeft();
      } else if (name != null &&
          (DakRecord.personFieldKeys.any(
                (k) => DakRecord.fieldLabels[k] == name,
              ) ||
              name == 'प्रार्थी')) {
        throw FormatException('$name इस पत्र प्रकार में उपलब्ध नहीं है।');
      } else if (current != null) {
        result[current] = '${result[current]}\n$line';
      } else if (line.trim().isNotEmpty) {
        throw const FormatException(
          'पहले संबंधित भूमिका का लेबल लिखें, जैसे प्रार्थी: नाम।',
        );
      }
    }
    for (final key in result.keys.toList()) {
      final value = result[key]!.trim();
      final limit =
          key.contains('address') ||
              key == 'opponent_name' ||
              key == 'recipient_name'
          ? 2000
          : 500;
      if (value.length > limit) {
        throw FormatException('${label(category, key)} बहुत लंबा है।');
      }
      result[key] = value;
    }
    return result;
  }
}
