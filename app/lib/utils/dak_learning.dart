import 'parser_learning_queue.dart';
import 'universal_parser_labels.dart';
import 'dart:convert';
import '../models/dak_record.dart';
import 'secure_settings.dart';
import 'dak_court_match.dart';
import 'smart_parser_core.dart';

/// Bounded, category-local generic field labels, never extracted field values.
class DakLearning {
  const DakLearning(this.rules, {this.courtAliases = const {}, this.headingRules = const {}, this.typedRules = const {}});
  final Map<String, Map<String, String>> rules;
  final Map<String, Map<String, String>> courtAliases;
  final Map<String, String> headingRules;
  final Map<String, Map<String, String>> typedRules;
  static const empty = DakLearning({});
  static const maxRules = 256;
  static const maxEncodedLength = 64000;
  static final _writes = ParserLearningQueue();
  static const storageKey = 'dak_learned_labels_v1';
  static const backupKey = 'dak_learned_labels_backup_v1';
  static const _courtKey = '_confirmed_court_aliases';
  static const _headingKey = '_confirmed_document_headings';
  static const _typedKey = '_typed_paste_labels';
  static const allowedFields = {
    'crime_no', 'case_no', 'appeal_no', 'sections', 'court_name', 'next_date',
    'applicant_name', 'recipient_name', 'opponent_name',
    'accused_name', 'surety_name', 'father_name', 'address', 'opponent_address',
  };

  // Only generic role headings, not names, addresses or per-case facts.
  static const _roleLabels = <String, String>{
    'प्रार्थना करने वाले का नाम': 'applicant_name',
    'याची का नाम': 'applicant_name',
    'निवेदक का नाम': 'applicant_name',
    'समन प्राप्तकर्ता का नाम': 'recipient_name',
    'प्रतिवादी का पूरा पता': 'opponent_address',
    'जमानत दार के नाम': 'surety_name',
    'साक्षीगण के नाम': 'recipient_name',
    'नोटिस प्राप्तकर्ता का नाम': 'recipient_name',
    'प्रतिवादीगण के नाम': 'opponent_name',
    'विपक्षीगण के नाम': 'opponent_name',
    'प्रतिवादीगण का पता': 'opponent_address',
    'अभियुक्तगण के नाम': 'accused_name',
    'प्रतिभू का नाम': 'surety_name',
    'पिता श्री का नाम': 'father_name',
    'आवेदिका का पूरा नाम': 'applicant_name',
    'साक्षी का पूर्ण नाम': 'recipient_name',
    'नोटिस प्राप्तकर्ता का पूरा नाम': 'recipient_name',
    'अभियुक्त का पूर्ण नाम': 'accused_name',
    'पूर्ण निवास पता': 'address',
    'स्थायी निवास का पता': 'address',
  };
  static const _scalarFields = {
    'crime_no', 'case_no', 'appeal_no', 'sections', 'court_name',
  };

  static bool validRule(String label, String field) {
    final key = labelKey(label);
    if (field == 'next_date') return UniversalParserLabels.safeHearingLabel(key);
    if (UniversalParserLabels.safeHearingLabel(key)) return false;
    final role = _roleLabels[key];
    return role != null ? role == field
        : _scalarFields.contains(field) && validLabel(key);
  }

  static String labelKey(String value) => SmartParserCore.label(value);

  static bool validLabel(String value) {
    final label = labelKey(value);
    if (_roleLabels.containsKey(label)) return true;
    return label.length >= 2 && label.length <= 48 &&
      RegExp(r'^[a-z\u0900-\u097f .()_-]+$').hasMatch(label) &&
      !RegExp(r'[१-९]').hasMatch(label) &&
      RegExp(r'सं|नं|न्याय|धार|मुकद|अपराध|अपील|case|crime|fir|court|section|appeal|number|\bno\b').hasMatch(label);
  }


  static List<String> subjectTypes(DakCategory category) => switch (category) {
    DakCategory.other => [...DakRecord.knownOtherTypes, ...DakRecord.vehicleTypes],
    DakCategory.vehicleRelease => DakRecord.vehicleTypes,
    _ => const [],
  };

  static String scopeKey(DakCategory category, [String subject = '']) {
    final type = DakRecord.letterSubjectType(subject);
    return subjectTypes(category).contains(type) ? '${category.name}:$type' : category.name;
  }

  static String sourceSubject(DakCategory category, String text) {
    final types = text.split(RegExp(r'[\r\n]+')).take(14)
        .map(DakRecord.letterSubjectType).whereType<String>()
        .where(subjectTypes(category).contains).toSet();
    return types.singleOrNull ?? '';
  }

  static bool _allowsScopeField(DakCategory category, String scope, String field) =>
      scope == category.name ? category.storageFieldKeys.contains(field)
          : category.fieldsForSubject(scope.substring(category.name.length + 1)).contains(field);

  static Map<String, DakCategory> get _scopes => {
    for (final category in DakCategory.values) category.name: category,
    for (final category in DakCategory.values)
      for (final type in subjectTypes(category)) scopeKey(category, type): category,
  };

  Map<String, String> forCategory(DakCategory category, {String subject = ''}) =>
      {...?rules[category.name], ...?rules[scopeKey(category, subject)]};

  Map<String, String> forTypedCategory(DakCategory category, {String subject = ''}) =>
      {...?typedRules[category.name], ...?rules[category.name],
       ...?typedRules[scopeKey(category, subject)], ...?rules[scopeKey(category, subject)]};

  static DakLearning decode(String? raw) {
    if (raw == null || raw.length > maxEncodedLength) return empty;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return empty;
      final result = <String, Map<String, String>>{};
      var count = 0;
      for (final scope in _scopes.entries) {
        final category = scope.value;
        final values = data[scope.key];
        if (values is! Map) continue;
        final aliases = <String, String>{};
        for (final entry in values.entries) {
          final key = entry.key;
          final field = entry.value;
          if (key is String && field is String && validRule(key, field) &&
              allowedFields.contains(field) && _allowsScopeField(category, scope.key, field) &&
              count < maxRules) {
            aliases[labelKey(key)] = field;
            count++;
          }
        }
        if (aliases.isNotEmpty) result[scope.key] = Map.unmodifiable(aliases);
      }
      final courtRules = <String, Map<String, String>>{};
      final rawCourts = data[_courtKey];
      if (rawCourts is Map) {
        var count = 0;
        for (final category in DakCategory.values) {
          if (!category.fieldKeys.contains('court_name')) continue;
          final entries = rawCourts[category.name];
          if (entries is! Map) continue;
          final aliases = <String,String>{};
          for (final entry in entries.entries) {
            final from = entry.key, to = entry.value;
            if (from is String && to is String && validCourtPair(from,to) && count < 40) {
              aliases[labelKey(from)] = to.trim();
              count++;
            }
          }
          if (aliases.isNotEmpty) courtRules[category.name] = Map.unmodifiable(aliases);
        }
      }
      final headings = <String, String>{};
      final rawHeadings = data[_headingKey];
      if (rawHeadings is Map) {
        for (final entry in rawHeadings.entries) {
          final key = entry.key, value = entry.value;
          if (key is String && value is String && validHeading(key) &&
              DakCategory.values.any((c) => c.name == value) &&
              headings.length < 40) {
            headings[labelKey(key)] = value;
          }
        }
      }
      final typed = <String, Map<String, String>>{};
      final rawTyped = data[_typedKey];
      if (rawTyped is Map) {
        var count = result.values.fold<int>(0, (n, rules) => n + rules.length);
        for (final scope in _scopes.entries) {
          final category = scope.value;
          final aliases = rawTyped[scope.key];
          if (aliases is! Map) continue;
          final scoped = <String, String>{};
          for (final entry in aliases.entries) {
            final label = entry.key, field = entry.value;
            if (label is String && field is String && validRule(label, field) &&
                allowedFields.contains(field) && _allowsScopeField(category, scope.key, field) &&
                !((result[scope.key] ?? const <String, String>{}).containsKey(labelKey(label))) &&
                count < maxRules) {
              scoped[labelKey(label)] = field;
              count++;
            }
          }
          if (scoped.isNotEmpty) typed[scope.key] = Map.unmodifiable(scoped);
        }
      }
      return DakLearning(Map.unmodifiable(result), courtAliases: Map.unmodifiable(courtRules),
          headingRules: Map.unmodifiable(headings), typedRules: Map.unmodifiable(typed));
    } catch (_) { return empty; }
  }

  String encode() => jsonEncode({...rules,
    if (courtAliases.isNotEmpty) _courtKey: courtAliases,
    if (headingRules.isNotEmpty) _headingKey: headingRules,
    if (typedRules.isNotEmpty) _typedKey: typedRules,
  });

  /// Restrict learned headings to generic court vocabulary. Do not allow an
  /// arbitrary string containing a name/address merely because it includes
  /// one legal word. No case numbers or dates are accepted.
  static bool validHeading(String raw) {
    final value = labelKey(raw);
    if (value.length < 5 || value.length > 80 ||
        !RegExp(r'^[a-z\u0900-\u0963\u0970-\u097f .()/-]+$').hasMatch(value) ||
        RegExp(r'[0-9०-९]').hasMatch(value)) return false;
    const words = {
      'प्रार्थना','पत्र','आवेदन','वास्ते','हेतु','बाबत','सूचना','आत्मसमर्पण',
      'आत्म','समर्पण','जमानत','अग्रिम','जमानतदार','प्रतिभू','सत्यापन',
      'समन','सम्मन','साक्षी','गवाह','अभियुक्त','वादी','नोटिस','वारंट','अधिपत्र',
      'गिरफ्तारी','गैर','जमानती','वाहन','रिलीज','रिलीज़','अवमुक्त','अवमुक्ति',
      'रिहाई','सुपुर्दगी','मोबाइल','फोन','आदेश','पर्चा','फैसला','निर्णय',
      'प्रगति','आख्या','रिपोर्ट','तलवाना','मृत्यु','उच्च','न्यायालय',
      'आपराधिक','अपील','मध्यस्थता','केन्द्र','केंद्र','मीडिएशन','सेन्टर',
      'सेंटर','की','का','के','और','प्राप्त','जारी','संबंधित','अनुपालन',
      'अंतर्गत','अन्तर्गत','प्रेषण','तामील','विशेष','अनुरोध','application',
      'notice','witness','summons','accused','arrest','warrant','bailable',
      'non','nbw','bw','surety','verification','vehicle','release','order',
      'surrender','bail','anticipatory','mediation','centre','center','high',
      'court','appeal','report','judgment','decision','adr',
    };
    final tokens = value.split(RegExp(r'[ .()/-]+')).where((t) => t.isNotEmpty).toList();
    return tokens.length >= 2 && tokens.length <= 12 && tokens.every(words.contains) &&
        tokens.any(const {'पत्र','आवेदन','सूचना','समन','सम्मन','नोटिस',
          'वारंट','अधिपत्र','आदेश','फैसला','आख्या','सत्यापन','अपील',
          'application','notice','summons','warrant','verification','order',
          'appeal','report','judgment','decision'}.contains);
  }

  DakCategory? categoryForHeading(String heading) {
    final id = headingRules[labelKey(heading)];
    return DakCategory.values.where((c) => c.name == id).firstOrNull;
  }

  DakLearning addHeading(String heading, DakCategory category) {
    final key = labelKey(heading);
    if (!validHeading(key)) throw const FormatException(
        'केवल सामान्य न्यायालयी शीर्षक रखें; नाम, पता और संख्या नहीं।');
    final existing = categoryForHeading(key);
    if (existing != null && existing != category) throw const FormatException(
        'पहले पुराने शीर्षक का नियम हटाएँ।');
    final next = {...headingRules, key: category.name};
    if (next.length > 40) throw const FormatException('अधिकतम 40 शीर्षक नियम रखें।');
    return DakLearning.decode(jsonEncode({...rules, _typedKey: typedRules, _courtKey: courtAliases, _headingKey: next}));
  }

  DakLearning removeHeading(String heading) {
    final next = Map<String,String>.of(headingRules)..remove(labelKey(heading));
    return DakLearning.decode(jsonEncode({...rules, _typedKey: typedRules, _courtKey: courtAliases, _headingKey: next}));
  }

  static bool validCourt(String value) {
    final normalized = DakCourtMatch.key(value);
    return RegExp(r'^(?:cjm|acjm|adj|asj|dj|jm|cj|ftc|adr|सीजे|न्यायिकमजिस्ट्रेट)\d{0,3}$')
      .hasMatch(normalized);
  }

  static bool validCourtPair(String from, String to) {
    if (!validCourt(from) || !validCourt(to) || from.length > 48 || to.length > 48) return false;
    return DakCourtMatch.key(from) == DakCourtMatch.key(to);
  }

  Map<String,String> courtsFor(DakCategory category) =>
    courtAliases[category.name] ?? const {};

  String courtValue(DakCategory category, String raw) =>
    courtsFor(category)[labelKey(raw)] ?? raw;

  DakLearning addCourt(DakCategory category, String from, String to) {
    if (!category.fieldKeys.contains('court_name') || !validCourtPair(from,to)) {
      throw const FormatException('केवल समान न्यायालय की सामान्य वर्तनी याद रखी जा सकती है।');
    }
    final key = labelKey(from);
    final next = <String,Map<String,String>>{
      for (final entry in courtAliases.entries) entry.key: Map.of(entry.value),
    };
    final map = next.putIfAbsent(category.name, () => {});
    if (map.containsKey(key) && map[key] != to.trim()) {
      throw const FormatException('पहले पुराने न्यायालय नियम को हटाएँ।');
    }
    map[key] = to.trim();
    if (next.values.fold<int>(0, (n,m) => n + m.length) > 40) {
      throw const FormatException('अधिकतम 40 न्यायालय नियम रख सकते हैं।');
    }
    return DakLearning.decode(jsonEncode({...rules, _typedKey: typedRules, _courtKey:next, _headingKey: headingRules}));
  }

  DakLearning removeCourt(DakCategory category,String from) {
    final next = <String,Map<String,String>>{
      for (final entry in courtAliases.entries) entry.key: Map.of(entry.value),
    };
    next[category.name]?.remove(labelKey(from));
    return DakLearning.decode(jsonEncode({...rules, _typedKey: typedRules, _courtKey:next, _headingKey: headingRules}));
  }

  DakLearning add(DakCategory category, String label, String field, {String subject = ''}) {
    final scope = scopeKey(category, subject);
    final key = labelKey(label);
    if (!validRule(key, field) || !allowedFields.contains(field) ||
        !_allowsScopeField(category, scope, field)) {
      throw const FormatException('केवल सामान्य कॉलम का लेबल याद रखें, नाम/पता या वास्तविक संख्या नहीं।');
    }
    final existing = rules[scope]?[key] ?? typedRules[scope]?[key];
    if (existing != null && existing != field) {
      throw const FormatException('इस लेबल का दूसरा अर्थ सुरक्षित है। पहले पुराना नियम हटाएँ।');
    }
    final next = <String, Map<String,String>>{
      for (final entry in rules.entries) entry.key: Map.of(entry.value),
    };
    next.putIfAbsent(scope, () => {})[key] = field;
    if (next.values.fold<int>(0, (n, m) => n + m.length) +
        typedRules.values.fold<int>(0, (n, m) => n + m.length) > maxRules) {
      throw const FormatException('अधिकतम 256 सीखने के नियम रख सकते हैं।');
    }
    final encoded = jsonEncode({...next, _typedKey: typedRules, _courtKey:courtAliases, _headingKey: headingRules});
    if (encoded.length > maxEncodedLength) throw const FormatException('सीखने के नियमों की सीमा पूरी है।');
    return DakLearning.decode(encoded);
  }

  DakLearning addTyped(DakCategory category, String label, String field, {String subject = ''}) {
    final scope = scopeKey(category, subject);
    final key = labelKey(label);
    if (!validRule(key, field) || !allowedFields.contains(field) ||
        !_allowsScopeField(category, scope, field)) {
      throw const FormatException('इस कॉलम का सामान्य पेस्ट लेबल सुरक्षित नहीं किया जा सकता।');
    }
    final existing = rules[scope]?[key] ?? typedRules[scope]?[key];
    if (existing != null && existing != field) {
      throw const FormatException('इस लेबल का दूसरा अर्थ पहले से सुरक्षित है।');
    }
    if (existing == field) return this;
    final next = <String, Map<String, String>>{
      for (final entry in typedRules.entries) entry.key: Map.of(entry.value),
    };
    next.putIfAbsent(scope, () => {})[key] = field;
    if (next.values.fold<int>(0, (n, m) => n + m.length) +
        rules.values.fold<int>(0, (n, m) => n + m.length) > maxRules) {
      throw const FormatException('अधिकतम 256 सीखने के नियम रख सकते हैं।');
    }
    final encoded = jsonEncode({...rules, _typedKey: next,
      _courtKey: courtAliases, _headingKey: headingRules});
    if (encoded.length > maxEncodedLength) {
      throw const FormatException('सीखने के नियमों की सीमा पूरी है।');
    }
    return DakLearning.decode(encoded);
  }

  DakLearning remove(DakCategory category, String label, {String subject = ''}) {
    final scope = scopeKey(category, subject);
    final next = <String, Map<String,String>>{
      for (final entry in rules.entries) entry.key: Map.of(entry.value),
    };
    next[scope]?.remove(labelKey(label));
    final typed = <String, Map<String, String>>{
      for (final entry in typedRules.entries) entry.key: Map.of(entry.value),
    };
    typed[scope]?.remove(labelKey(label));
    if (typed[scope]?.isEmpty == true) typed.remove(scope);
    return DakLearning.decode(jsonEncode({...next, _typedKey: typed, _courtKey:courtAliases, _headingKey: headingRules}));
  }

  /// Learning is optional, never a prerequisite for offline data entry.
  /// A stalled native store must not keep a draft busy indefinitely.
  /// Mutations require a readable store so existing rules cannot be lost.
  static Future<DakLearning> load({SecureValueStore? store,
      bool requireAvailable = false}) async {
    try {
      return decode(await (store ?? SecureSettings.valueStore).read(storageKey)
        .timeout(const Duration(seconds: 2)));
    } catch (_) {
      if (requireAvailable) rethrow;
      return empty;
    }
  }

  /// One serialized read-modify-write path for automatic and manual edits.
  static Future<DakLearning> mutate(DakLearning Function(DakLearning) transform,
      {SecureValueStore? store}) async {
    final target = store ?? SecureSettings.valueStore;
    late DakLearning result;
    Future<void> work() async {
      final current = await load(store: target, requireAvailable: true);
      result = transform(current);
      if (result.encode() != current.encode()) {
        await result.save(store: target);
      }
    }
    await _writes.run(target, work, timeout: const Duration(seconds: 4));
    return result;
  }

  static Future<void> restoreIfMissing(DakLearning rules, {SecureValueStore? store}) {
    final target = store ?? SecureSettings.valueStore;
    return _writes.run(target, () async {
      if (await target.read(storageKey).timeout(const Duration(seconds: 2)) == null) {
        await rules.save(store: target);
      }
    }, timeout: const Duration(seconds: 4));
  }

  Future<void> save({SecureValueStore? store}) =>
      (store ?? SecureSettings.valueStore).write(storageKey, encode());
  Future<void> backup() => SecureSettings.write(backupKey, encode());
  static Future<DakLearning?> restoreBackup() async {
    final raw = await SecureSettings.read(backupKey);
    return raw == null ? null : decode(raw);
  }
}
