import 'dart:convert';
import '../models/dak_record.dart';
import 'secure_settings.dart';

/// Bounded, category-local generic field labels, never extracted field values.
class DakLearning {
  const DakLearning(this.rules);
  final Map<String, Map<String, String>> rules;
  static const empty = DakLearning({});
  static const storageKey = 'dak_learned_labels_v1';
  static const backupKey = 'dak_learned_labels_backup_v1';
  static const allowedFields = {
    'crime_no', 'case_no', 'appeal_no', 'sections', 'court_name',
  };

  static String labelKey(String value) => value.trim().toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');

  static bool validLabel(String value) {
    final label = labelKey(value);
    return label.length >= 2 && label.length <= 48 &&
      RegExp(r'^[a-z\u0900-\u097f .()_-]+$').hasMatch(label) &&
      !RegExp(r'[१-९]').hasMatch(label) &&
      RegExp(r'सं|नं|न्याय|धार|मुकद|अपराध|अपील|case|crime|fir|court|section|appeal|number|\bno\b').hasMatch(label);
  }

  Map<String, String> forCategory(DakCategory category) =>
      rules[category.name] ?? const {};

  static DakLearning decode(String? raw) {
    if (raw == null || raw.length > 16000) return empty;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return empty;
      final result = <String, Map<String, String>>{};
      var count = 0;
      for (final category in DakCategory.values) {
        final values = data[category.name];
        if (values is! Map) continue;
        final aliases = <String, String>{};
        for (final entry in values.entries) {
          final key = entry.key;
          final field = entry.value;
          if (key is String && field is String && validLabel(key) &&
              allowedFields.contains(field) && category.fieldKeys.contains(field) &&
              count < 80) {
            aliases[labelKey(key)] = field;
            count++;
          }
        }
        if (aliases.isNotEmpty) result[category.name] = Map.unmodifiable(aliases);
      }
      return DakLearning(Map.unmodifiable(result));
    } catch (_) { return empty; }
  }

  String encode() => jsonEncode(rules);

  DakLearning add(DakCategory category, String label, String field) {
    final key = labelKey(label);
    if (!validLabel(key) || !allowedFields.contains(field) ||
        !category.fieldKeys.contains(field)) {
      throw const FormatException('केवल सामान्य कॉलम का लेबल याद रखें, नाम/पता या वास्तविक संख्या नहीं।');
    }
    final existing = forCategory(category)[key];
    if (existing != null && existing != field) {
      throw const FormatException('इस लेबल का दूसरा अर्थ सुरक्षित है। पहले पुराना नियम हटाएँ।');
    }
    final next = <String, Map<String,String>>{
      for (final entry in rules.entries) entry.key: Map.of(entry.value),
    };
    next.putIfAbsent(category.name, () => {})[key] = field;
    if (next.values.fold<int>(0, (n, m) => n + m.length) > 80) {
      throw const FormatException('अधिकतम 80 सीखने के नियम रख सकते हैं।');
    }
    return DakLearning.decode(jsonEncode(next));
  }

  DakLearning remove(DakCategory category, String label) {
    final next = <String, Map<String,String>>{
      for (final entry in rules.entries) entry.key: Map.of(entry.value),
    };
    next[category.name]?.remove(label);
    return DakLearning.decode(jsonEncode(next));
  }

  static Future<DakLearning> load() async {
    try { return decode(await SecureSettings.read(storageKey)); }
    catch (_) { return empty; }
  }

  Future<void> save() => SecureSettings.write(storageKey, encode());
  Future<void> backup() => SecureSettings.write(backupKey, encode());
  static Future<DakLearning?> restoreBackup() async {
    final raw = await SecureSettings.read(backupKey);
    return raw == null ? null : decode(raw);
  }
}
