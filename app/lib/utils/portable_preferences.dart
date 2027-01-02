import 'dart:convert';

import '../models/officer_report_columns.dart';
import 'secure_settings.dart';
import '../services/case_parser_learning.dart';
import 'dak_learning.dart';
import 'dak_auto_learning.dart';
import 'gd_sentence_templates.dart';

/// Explicit, backwards-compatible allowlist. Credentials, operator identity,
/// device permissions and cloud activation must never migrate silently.
class PortablePreferences {
  static const keys = {
    'ui_theme_mode_v1', 'ui_text_size_v1', 'case_register_view_v2',
    'dak_register_view_v2', 'officer_report_columns_v1',
    'dak_gd_sentence_templates_v1',
    CaseParserLearning.storageKey, CaseParserLearning.pasteStorageKey,
    DakLearning.storageKey,
  };

  /// Both legacy duplicate fields and the preference map use this same
  /// allowlist. Old backups remain readable; unsafe aliases cannot bypass it.
  static String portableRules(String key, String raw) {
    if (key != DakLearning.storageKey) {
      return CaseParserLearning.validPortableRules(key, raw) ? raw : '{}';
    }
    final learned = DakLearning.decode(raw);
    Map<String, Map<String, String>> filtered(Map<String, Map<String, String>> source) => {
      for (final scope in source.entries) scope.key: {
        for (final rule in scope.value.entries)
          if (DakAutoLearning.safePortableLabel(rule.key, rule.value)) rule.key: rule.value,
      },
    };
    final filteredRules = DakLearning(filtered(learned.rules), courtAliases: learned.courtAliases,
        headingRules: learned.headingRules, typedRules: filtered(learned.typedRules));
    return DakLearning.decode(filteredRules.encode()).encode();
  }

  static bool valid(String key, Object? value) {
    if (!keys.contains(key) || value is! String || value.length > 100000) return false;
    if (key == 'ui_theme_mode_v1') return const {'system','light','dark'}.contains(value);
    if (key == 'ui_text_size_v1') return const {'small','normal','large','extraLarge'}.contains(value);
    if (key == CaseParserLearning.storageKey || key == CaseParserLearning.pasteStorageKey) {
      return CaseParserLearning.validPortableRules(key, value);
    }
    try {
      final decoded = jsonDecode(value);
      if (key == DakLearning.storageKey) {
        final learned = DakLearning.decode(value);
        if (!_sameJson(decoded, jsonDecode(learned.encode()))) return false;
        return [...learned.rules.values, ...learned.typedRules.values].every(
          (rules) => rules.entries.every(
            (entry) => DakAutoLearning.safePortableLabel(entry.key, entry.value)));
      }
      if (key == 'officer_report_columns_v1') {
        return decoded is List && decoded.length <= OfficerReportColumn.values.length &&
            decoded.every((v) => OfficerReportColumn.values.any((c) => c.name == v));
      }
      if (key == 'dak_gd_sentence_templates_v1') {
        return decoded is Map && decoded.length <= 30 && decoded.entries.every((e) =>
            e.key is String && (e.key as String).length <= 100 &&
            e.value is String && (e.value as String).length <= 2000);
      }
      return decoded is Map && decoded.keys.every((k) => const {'table','columns','widths','frozen'}.contains(k)) &&
          decoded['table'] is bool && decoded['columns'] is List &&
          (decoded['columns'] as List).length <= 80 &&
          (decoded['columns'] as List).every((v) => v is String && RegExp(r'^[a-z_]{1,64}$').hasMatch(v)) &&
          decoded['widths'] is Map && (decoded['widths'] as Map).length <= 80 &&
          (decoded['widths'] as Map).entries.every((e) => e.key is String &&
              e.value is num && (e.value as num).isFinite) &&
          decoded['frozen'] is String && (decoded['frozen'] as String).length <= 64;
    } catch (_) { return false; }
  }

  static bool _sameJson(Object? left, Object? right) {
    if (left is Map && right is Map) {
      return left.length == right.length && left.entries.every(
        (entry) => right.containsKey(entry.key) && _sameJson(entry.value, right[entry.key]));
    }
    if (left is List && right is List) {
      if (left.length != right.length) return false;
      for (var i = 0; i < left.length; i++) {
        if (!_sameJson(left[i], right[i])) return false;
      }
      return true;
    }
    return left == right;
  }

  static bool validMap(Object? raw) => raw is Map && raw.length <= keys.length &&
      raw.entries.every((e) => e.key is String && valid(e.key as String, e.value));

  static Future<Map<String,String>> capture({SecureValueStore? store}) async {
    final target = store ?? SecureSettings.valueStore;
    final result = <String,String>{};
    for (final key in keys) {
      try {
        final raw = await target.read(key).timeout(const Duration(seconds:1));
        if (raw != null && (key == DakLearning.storageKey ||
            key == CaseParserLearning.storageKey || key == CaseParserLearning.pasteStorageKey)) {
          final safe = portableRules(key, raw);
          if (valid(key, safe)) result[key] = safe;
        } else if (valid(key, raw)) { result[key] = raw!; }
      } catch (_) {}
    }
    return result;
  }

  static Future<void> restore(Object? raw, {SecureValueStore? store}) async {
    if (!validMap(raw)) return;
    final target = store ?? SecureSettings.valueStore;
    for (final entry in (raw as Map).entries) {
      try {
        final key = entry.key as String;
        final value = entry.value as String;
        if (key == CaseParserLearning.storageKey || key == CaseParserLearning.pasteStorageKey) {
          await CaseParserLearning.restoreIfMissing(key, value, store: target);
        } else if (key == DakLearning.storageKey) {
          await DakLearning.restoreIfMissing(DakLearning.decode(value), store: target);
        } else if (key == GdSentenceTemplates.storageKey) {
          await GdSentenceTemplates.restoreIfMissing(value, store: target);
        } else if (await target.read(key).timeout(const Duration(seconds:1)) == null) {
          await target.write(key, value).timeout(const Duration(seconds:1));
        }
      } catch (_) {}
    }
  }
}
