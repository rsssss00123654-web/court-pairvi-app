import 'dart:convert';

import '../models/dak_record.dart';
import 'gd_text_builder.dart';
import 'secure_settings.dart';
import 'parser_learning_queue.dart';

/// Operator-owned sentence templates, kept locally in the protected store.
/// Each line is an optional clause: missing placeholders omit that line.
/// No code evaluation, network, database mutation or invented source values.
class GdSentenceTemplates {
  static const storageKey = 'dak_gd_sentence_templates_v1';
  static const maxTemplateLength = 2000;
  static const _maxEncodedLength = 100000;
  static final _writes = ParserLearningQueue();
  static final _slot = RegExp(r'\{([a-z_]+)\}');

  static String key(DakRecord record) {
    final type = DakRecord.letterSubjectType(record.value('subject'));
    return type == null ? record.category.name : '${record.category.name}:$type';
  }

  static String _identitySlot(String role) =>
      '${role.substring(0, role.length - '_name'.length)}_identity';

  static Set<String> fields(DakRecord record) => {
    'letter_type',
    if (record.personIdentityKeys.isNotEmpty ||
        record.activeFieldKeys.any(DakRecord.personFieldKeys.contains)) 'person_details',
    for (final role in record.personIdentityKeys) _identitySlot(role),
    ...record.activeFieldKeys.where((key) => key != 'witness_phone'),
  };

  static String starter(DakRecord record) => [
    '{letter_type}',
    for (final key in record.activeFieldKeys)
      if (!DakRecord.personFieldKeys.contains(key) && key != 'subject' && key != 'witness_phone')
        '${DakRecord.fieldLabels[key]} {$key}',
    if (fields(record).contains('person_details')) '{person_details}',
  ].join('\n');

  static void validate(DakRecord record, String template) {
    if (template.trim().isEmpty || template.length > maxTemplateLength ||
        template.split('\n').length > 30) {
      throw const FormatException('टेम्पलेट 1 से 30 पंक्तियों और 2,000 अक्षरों तक रखें।');
    }
    final slots = _slot.allMatches(template).map((m) => m.group(1)!).toSet();
    final residue = template.replaceAll(_slot, '');
    if (residue.contains('{') || residue.contains('}') ||
        slots.isEmpty || !fields(record).containsAll(slots)) {
      throw const FormatException('केवल इस पत्र प्रकार के उपलब्ध {field} टोकन प्रयोग करें।');
    }
  }

  static String render(DakRecord record, String template) {
    validate(record, template);
    String value(String key) {
      if (key == 'letter_type') return record.letterTypeLabel;
      if (key == 'person_details') return record.personDetails;
      for (final role in record.personIdentityKeys) {
        if (_identitySlot(role) == key) return record.personIdentity(role);
        if (role == key) return record.personNamesOnly(role);
      }
      final text = record.value(key).trim();
      if (key != 'next_date' || text.isEmpty) return text;
      if (!DakRecord.validDate(text)) return '';
      return '${text.substring(8,10)}-${text.substring(5,7)}-${text.substring(0,4)}';
    }
    final lines = <String>[];
    for (final raw in template.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final matches = _slot.allMatches(line).toList();
      if (matches.any((m) => value(m.group(1)!).isEmpty)) continue;
      final rendered = line.replaceAllMapped(_slot, (m) => value(m.group(1)!));
      if (rendered.trim().isNotEmpty) lines.add(rendered);
    }
    final text = lines.join(', ').trim();
    final result = text.isEmpty || text.endsWith('।') ? text : '$text।';
    if (result.length > DakRecord.maxInformationLength) {
      throw const FormatException('तैयार GD विवरण बहुत लंबा है।');
    }
    return result;
  }

  static Future<Map<String, String>> _read(SecureValueStore store) async {
    final raw = await store.read(storageKey).timeout(const Duration(seconds: 2));
    if (raw == null) return {};
    if (raw.length > _maxEncodedLength) throw const FormatException('टेम्पलेट संग्रह अमान्य है।');
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded.length > 30 ||
        decoded.entries.any((e) => e.key is! String || e.value is! String ||
            (e.value as String).length > maxTemplateLength)) {
      throw const FormatException('टेम्पलेट संग्रह अमान्य है।');
    }
    return Map<String,String>.from(decoded);
  }

  static Future<String?> load(DakRecord record, {SecureValueStore? store}) async {
    try {
      final text = (await _read(store ?? SecureSettings.valueStore))[key(record)];
      if (text != null) validate(record, text);
      return text;
    } catch (_) {
      // Optional local settings must not prevent normal GD preparation.
      return null;
    }
  }

  static Future<void> save(DakRecord record, String? template, {SecureValueStore? store}) async {
    final target = store ?? SecureSettings.valueStore;
    await _writes.run(target, () async {
      final all = await _read(target); // do not overwrite unreadable settings
      if (template == null) {
        all.remove(key(record));
      } else {
        validate(record, template);
        all[key(record)] = template;
      }
      if (all.length > 30) throw const FormatException('अधिकतम 30 पत्र टेम्पलेट रखें।');
      final encoded = jsonEncode(all);
      if (encoded.length > _maxEncodedLength) {
        throw const FormatException('टेम्पलेट संग्रह बहुत लंबा है। कुछ पुराने टेम्पलेट हटाएँ।');
      }
      await target.write(storageKey, encoded);
    }, timeout: const Duration(seconds: 4));
  }

  /// Called only with the validated portable template preference.
  static Future<void> restoreIfMissing(String raw, {SecureValueStore? store}) {
    final target = store ?? SecureSettings.valueStore;
    return _writes.run(target, () async {
      if (await target.read(storageKey).timeout(const Duration(seconds: 2)) == null) {
        await target.write(storageKey, raw);
      }
    }, timeout: const Duration(seconds: 4));
  }

  /// Batch preview reads protected preferences once. Existing approved
  /// information is authoritative, including its original whitespace.
  static Future<Map<int, String>> prepareSources(Iterable<DakRecord> records,
      {SecureValueStore? store}) async {
    final items = records.where((record) => record.id != null).toList();
    Map<String, String> all = const {};
    if (items.any((record) => record.informationText.trim().isEmpty)) {
      try {
        all = await _read(store ?? SecureSettings.valueStore);
      } catch (_) {
        // Unavailable optional preferences cannot block the source picker.
      }
    }
    final result = <int, String>{};
    for (final record in items) {
      if (record.informationText.trim().isNotEmpty) {
        result[record.id!] = GdTextBuilder.information(record);
        continue;
      }
      final template = all[key(record)];
      String? prepared;
      if (template != null) {
        try {
          final text = render(record, template);
          if (text.isNotEmpty) prepared = text;
        } on FormatException {
          // An old template may contain a field removed in a newer version.
        }
      }
      result[record.id!] = prepared ?? GdTextBuilder.fromFields(record);
    }
    return result;
  }

  /// Explicit generation always uses the saved template if one is valid.
  /// Already reviewed information is never rewritten in the background.
  static Future<String> prepare(DakRecord record, {SecureValueStore? store}) async {
    final template = await load(record, store: store);
    if (template != null) {
      try {
        final text = render(record, template);
        if (text.isNotEmpty) return text;
      } on FormatException {
        // Invalid or oversized custom output must not block normal reporting.
      }
    }
    return GdTextBuilder.fromFields(record);
  }
}
