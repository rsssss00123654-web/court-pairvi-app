import '../models/dak_record.dart';
import 'dak_learning.dart';
import 'dak_ocr_parser.dart';
import 'dak_person_identity.dart';
import 'dak_paste_text.dart';
import 'paste_learning_label.dart';
import 'secure_settings.dart';
import 'smart_parser_core.dart';

/// Always-on, offline learning from a successfully reviewed/saved Dak.
/// It stores only bounded generic rules, never the source or extracted values.
/// A correction is reusable only when it has unique explicit source evidence.
class DakAutoLearning {
  static final _pending = Expando<Future<void>>();

  static bool _safeLabel(String raw, String key, {bool typed = false}) {
    if (!DakLearning.validRule(raw, key)) return false;
    const scalars = {'crime_no','case_no','appeal_no','sections','court_name'};
    if (!scalars.contains(key)) {
      // DakLearning.validRule accepts only its curated generic role labels.
      return true;
    }
    final label = SmartParserCore.label(raw);
    if (RegExp(r'[0-9०-९]').hasMatch(label)) return false;
    final words = {
      'अपराध','अपराधी','मुकदमा','मुकदमे','वाद','अपील','क्रमांक','क्रमांकः',
      'संख्या','संख्या:' ,'सं','नं','नंबर','नम्बर','क्रम','प्रकरण','केस',
      'धारा','धाराएं','धाराएँ','अन्तर्गत','अंतर्गत','न्यायालय','न्यायलय',
      'कोर्ट','का','की','के','नाम','अधिनियम','एफआईआर','मुअसं','मुअस',
      'crime','fir','case','appeal','no','number','court','section','sections','name',
      if (typed) ...{'संदर्भ','reference','ref'},
    };
    final tokens = label.split(RegExp(r'[\s.():/_-]+')).where((s) => s.isNotEmpty).toList();
    if (tokens.isEmpty || !tokens.every(words.contains)) return false;
    final anchors = switch (key) {
      'crime_no' => {'अपराध','एफआईआर','मुअसं','मुअस','crime','fir'},
      'case_no' => {'मुकदमा','मुकदमे','वाद','प्रकरण','केस','case'},
      'appeal_no' => {'अपील','appeal'},
      'sections' => {'धारा','धाराएं','धाराएँ','section','sections'},
      'court_name' => {'न्यायालय','न्यायलय','कोर्ट','court'},
      _ => <String>{},
    };
    return tokens.any(anchors.contains) &&
        !tokens.any((token) => const {'crime','fir','अपराध','एफआईआर','मुकदमा',
          'मुकदमे','वाद','case','अपील','appeal','धारा','section','sections',
          'न्यायालय','न्यायलय','court'}.contains(token) && !anchors.contains(token));
  }

  /// Portable backups may contain only the same generic label vocabulary
  /// as automatic learning, never arbitrary text from manually added rules.
  static bool safePortableLabel(String label, String key) =>
      _safeLabel(label, key, typed: true);

  static DakLearning infer(DakLearning current, DakRecord record, {String? source}) {
    final text = (source ?? record.sourceText).trim();
    if (text.isEmpty || text.length > DakRecord.maxSourceTextLength) return current;
    final category = record.category;
    final detected = DakOcrParser.parse(text, learning: current);
    if (detected.requiresDocumentSplit || detected.categories.length > 1 ||
        detected.categories.any((type) => type != category)) return current;
    final reviewed = DakOcrParser.parse(text, category: category, learning: current);
    if (reviewed.requiresDocumentSplit) return current;
    final allowed = category.fieldsForSubject(record.value('subject'))
        .where((key) => DakLearning.allowedFields.contains(key) &&
            (category == DakCategory.other || category.ocrFieldKeys.contains(key)))
        .toSet();
    if (allowed.isEmpty) return current;
    var next = current;
    var confirmedLabel = false;
    final explicit = RegExp(r'^([^:\n：]{2,48})[:：]\s*(.+)$');
    final entries = <String, List<String>>{};
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final match = explicit.firstMatch(line.trim());
      if (match == null) continue;
      final name = match[1]!.trim();
      final label = SmartParserCore.label(name);
      final value = match[2]!.trim();
      if (value.length > 500 || DakOcrParser.isBuiltInLabel(name)) continue;
      entries.putIfAbsent(label, () => []).add(value);
    }
    for (final entry in entries.entries) {
      // A repeated label may describe two people; never infer its mapping.
      if (entry.value.length != 1) continue;
      final value = entry.value.single;
      final matching = allowed.where((key) {
        final normalized = DakOcrParser.normalizeField(key, value);
        final saved = record.value(key);
        return normalized != null && saved.trim().isNotEmpty &&
            (normalized == DakOcrParser.normalizeField(key, saved) ||
                category.personIdentityLabels(record.value('subject')).containsKey(key) &&
                DakPersonIdentity.isBareNameOf(normalized, saved));
      }).toList();
      if (matching.length != 1) continue;
      final key = matching.single;
      if (!_safeLabel(entry.key, key)) continue;
      final prior = current.forCategory(category)[entry.key];
      if (prior != null && prior != key) continue;
      final recognized = DakOcrParser.labelledValues(entry.key + ': ' + value);
      if (recognized.any((item) => item.key != key)) continue;
      try {
        next = next.add(category, entry.key, key);
        confirmedLabel = true;
      } on FormatException { /* bounded/conflicting rule */ }
    }
    // A confirmed saved category may teach a previously unknown generic
    // heading, but cannot replace an existing built-in or learned category.
    final heading = text.split(RegExp(r'[\r\n]+')).first.trim();
    final confirmedFact = reviewed.fields.entries.any((entry) =>
        allowed.contains(entry.key) && entry.value.trim().isNotEmpty &&
        DakOcrParser.normalizeField(entry.key, entry.value) ==
            DakOcrParser.normalizeField(entry.key, record.value(entry.key))) ||
        confirmedLabel;
    if (category != DakCategory.other && confirmedFact &&
        DakLearning.validHeading(heading) &&
        DakOcrParser.categoriesIn(heading, learning: current).isEmpty) {
      try { next = next.addHeading(heading, category); } on FormatException { /* bounded/conflicting rule */ }
    }
    final oldCourt = reviewed.fields['court_name'];
    final newCourt = record.value('court_name');
    if (oldCourt != null && oldCourt.trim() != newCourt.trim() &&
        DakLearning.validCourtPair(oldCourt, newCourt)) {
      try { next = next.addCourt(category, oldCourt, newCourt); } on FormatException { /* preserve old rule */ }
    }
    return next;
  }

  /// Learn only from an edited or explicitly assigned field in a saved
  /// typed proposal. Existing OCR inference remains on its own path.
  static DakLearning inferTyped(
    DakLearning current,
    DakRecord record, {
    required String source,
    required Set<String> reviewedKeys,
  }) {
    if (source.isEmpty || source.length > DakRecord.maxSourceTextLength ||
        reviewedKeys.isEmpty) return current;
    final category = record.category;
    final letters = DakPasteText.letters(source, current);
    if (letters.length != 1) return current;
    final typed = letters.single.text;
    final proof = DakOcrParser.parse(typed, learning: current, typed: true, allowPasteRules: true);
    if (proof.requiresDocumentSplit ||
        proof.categories.any((candidate) => candidate != category)) return current;
    final active = category.fieldsForSubject(record.value('subject')).toSet();
    final pairs = DakPasteText.explicitPairs(source);
    final labels = <String, List<({String label, String value})>>{};
    for (final pair in pairs) {
      if (!PasteLearningLabel.canLearn(pair.label, value: pair.value)) continue;
      labels.putIfAbsent(DakLearning.labelKey(pair.label), () => []).add(pair);
    }
    var next = current;
    for (final key in reviewedKeys) {
      final value = record.value(key);
      if (!active.contains(key) || !DakLearning.allowedFields.contains(key) ||
          category != DakCategory.other && !category.ocrFieldKeys.contains(key) ||
          proof.fields.containsKey(key) || proof.conflictedFields.contains(key) ||
          value.trim().isEmpty) continue;
      final normalized = DakOcrParser.normalizeField(key, value);
      final matching = labels.entries.where((entry) => entry.value.any((pair) {
        final proposed = DakOcrParser.normalizeField(key, pair.value);
        return proposed != null && (proposed == normalized ||
            category.personIdentityLabels(record.value('subject')).containsKey(key) &&
              DakPersonIdentity.isBareNameOf(proposed, value));
      })).toList();
      if (matching.length != 1 || matching.single.value.length != 1) continue;
      final label = matching.single.key;
      if (DakPasteText.isKnownColumn(label) || !_safeLabel(label, key, typed: true)) continue;
      final prior = current.forTypedCategory(category)[label];
      if (prior != null && prior != key) continue;
      try {
        next = next.addTyped(category, label, key);
      } on FormatException { /* bounded and category-local */ }
    }
    return next;
  }

  /// Serial read-modify-write. A failed rule write never changes a saved
  /// record or prevents subsequent entry. No remote service is used.
  static Future<void> _update(DakLearning Function(DakLearning) transform,
      {SecureValueStore? store}) async {
    final target = store ?? SecureSettings.valueStore;
    Future<void> update() async {
      try {
        final latest = await DakLearning.load(store: target, requireAvailable: true);
        final next = transform(latest);
        if (next.encode() != latest.encode()) {
          await next.save(store: target).timeout(const Duration(seconds: 2));
        }
      } catch (_) { /* optional storage failure must not block the register */ }
    }
    final previous = _pending[target];
    final job = previous == null ? update() : previous.then((_) => update());
    _pending[target] = job;
    try { await job; }
    finally { if (identical(_pending[target], job)) _pending[target] = null; }
  }

  static Future<void> afterSave(DakRecord record, {String? source, SecureValueStore? store}) =>
      (source ?? record.sourceText).trim().isEmpty
          ? Future.value()
          : _update((current) => infer(current, record, source: source), store: store);

  static Future<void> afterTypedSave(DakRecord record, {
    required String source,
    required Set<String> reviewedKeys,
    SecureValueStore? store,
  }) => source.trim().isEmpty || reviewedKeys.isEmpty
      ? Future.value()
      : _update((current) => inferTyped(current, record,
          source: source, reviewedKeys: reviewedKeys), store: store);

  static Future<void> confirmedCourt(DakCategory category, String from, String to,
      {SecureValueStore? store}) =>
      !DakLearning.validCourtPair(from, to) || from.trim() == to.trim()
        ? Future.value()
        : _update((current) => current.addCourt(category, from, to), store: store);
}
