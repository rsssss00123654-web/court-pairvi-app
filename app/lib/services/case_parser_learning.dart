import '../utils/parser_learning_queue.dart';
import 'dart:developer' as developer;
import 'dart:convert';

import '../utils/secure_settings.dart';
import '../utils/universal_parser_labels.dart';
import '../utils/flexible_paste_text.dart';
import '../utils/paste_learning_label.dart';
import '../utils/smart_parser_core.dart';
import '../utils/printed_ocr_parser.dart';
import 'pairvi_ai.dart';

/// Always-on, local learning of generic scalar labels. Never stores values,
/// names, source documents or case identities. A saved record is the teacher.
class CaseParserLearning {
  static const storageKey = 'case_learned_labels_v1';
  static const maxRules = 256;
  static const pasteStorageKey = 'case_explicit_paste_labels_v1';
  // Identity of people, contacts, prose, and dispatch/cognizance dates are
  // deliberately not teachable by an arbitrary heading.
  static const pasteFields = <String,String>{
    'case_no':'मुकदमा संख्या','crime_no':'अपराध संख्या','year':'अपराध वर्ष',
    'sections':'धारा','next_date':'तारीख पेशी','court':'न्यायालय','thana':'मुकदमे का थाना',
  };
  // A restricted vocabulary makes role learning safe; values, addresses
  // and identities are never part of the persisted label dictionary.
  static const _personRoleLabels = <String,String>{
    'गवाह का पूर्ण नाम':'witness', 'गवाह का पूरा नाम':'witness',
    'साक्षी का पूरा नाम':'witness', 'साक्षी का सम्पूर्ण नाम':'witness',
    'full witness name':'witness','name of witness':'witness',
    'अभियुक्त का पूरा नाम':'accused','अभियुक्त का सम्पूर्ण नाम':'accused',
    'आरोपी का पूर्ण नाम':'accused','full accused name':'accused',
    'name of accused':'accused',
  };
  static String? genericPersonRole(String label) =>
      _personRoleLabels[SmartParserCore.label(label)];

  // Tokenization must preserve these complete headings even before teaching.
  // Exposing the labels does not make them autofill aliases.
  static Iterable<String> get genericPersonLabels => _personRoleLabels.keys;

  static const _labelWords = {
    'तिथि','दिनांक','तारीख','पेशी','सुनवाई','दिवस','दिन','दिनांकित','नियत',
    'अगली','अगला','अग्रिम','अदालत','कोर्ट','न्यायालय','थाना','पुलिस','स्टेशन','पंजीकृत',
    'मुकदमा','मुकदमे','वाद','केस','अपराध','एफआईआर','एफ','आई','आर','धारा','धाराएँ','धाराएं',
    'अधिनियम','वर्ष','साल','संख्या','क्रमांक','क्रम','सं','नं','नंबर','नम्बर','न०','सं०',
    'का','की','के','में','निर्धारित','तक','लागू','संबंधित','सुनवाईयोग्य',
    'date','next','hearing','listing','case','docket','fir','crime','year','section',
    'sections','number','no','calendar','court','police','station','statute','act',
    'scheduled','registered','for','of','the','reference','ref','day',
  };
  static bool safePasteLabel(String label, String value) =>
      PasteLearningLabel.canLearn(label,value:value) &&
      label.toLowerCase().split(RegExp(r'[^\p{L}\p{M}०]+',unicode:true))
          .where((word) => word.isNotEmpty).every(_labelWords.contains) &&
      RegExp(r'तिथि|दिनांक|तारीख|दिनांकित|पेशी|सुनवाई|दिवस|मुकदमा|वाद|अपराध|धारा|वर्ष|संख्या|नंबर|क्रमांक|न्यायालय|अदालत|कोर्ट|थाना|पुलिस स्टेशन|'
        r'\b(?:date|hearing|listing|case|docket|fir|year|section|sections|number|calendar|court|police station)\b',
        caseSensitive:false).hasMatch(label) &&
      !RegExp(r'साक्षी|अभियुक्त|गवाह|नाम|जमानतदार|आवेदक|विपक्षी|मोबाइल|फोन|पता|'
        r'\b(?:witness|name|accused|phone|mobile|address|pno|surety)\b',
        caseSensitive:false).hasMatch(label);

  /// Automatic teaching requires a single semantic field, not just an
  /// incidental matching number. A user may explicitly teach other generic
  /// labels in the review dialog, subject to the existing validation.
  static String? semanticTarget(String label) {
    if (UniversalParserLabels.historicalHearingLabel(label)) return null;
    final text = SmartParserCore.label(label);
    final targets = <String>{};
    bool has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(text);
    if (has(r'थाना|पुलिस\s*स्टेशन|\bpolice station\b')) targets.add('thana');
    if (has(r'न्यायालय|अदालत|कोर्ट|\bcourt\b')) targets.add('court');
    if (has(r'धारा|अधिनियम|\b(?:section|sections|statute|act)\b')) targets.add('sections');
    if (has(r'वर्ष|साल|\byear\b')) targets.add('year');
    final crime = has(r'अपराध|एफ\s*आई\s*आर|\b(?:crime|fir)\b');
    final caseNo = has(r'मुकदमा|मुकदमे|वाद|केस|\b(?:case|docket)\b');
    final date = has(r'तिथि|दिनांक|तारीख|दिवस|दिन|\b(?:date|day)\b');
    final hearing = has(r'पेशी|सुनवाई|अगली|अग्रिम|नियत|\b(?:hearing|listing|next|scheduled)\b');
    if (date && hearing) targets.add('next_date');
    if (!date && !targets.contains('year') && !targets.contains('court') &&
        !targets.contains('thana') && !targets.contains('sections')) {
      if (crime) targets.add('crime_no');
      if (caseNo) targets.add('case_no');
    }
    return targets.length == 1 ? targets.single : null;
  }

  static bool confirmsSaved(String key, String raw, Map<String,String> saved) {
    final value = normalize(key, raw);
    return value != null && (saved[key]?.trim().isNotEmpty ?? false) &&
        _matchesSaved(key, value, saved);
  }

  static bool validPasteTarget(String label, String sample, String key) {
    if (!pasteFields.containsKey(key) || !safePasteLabel(label,sample) ||
        field(label) != null ||
        FlexiblePasteText.isUncertain(sample) ||
        RegExp(r'\s+(?:या|or)\s+',caseSensitive:false).hasMatch(sample) ||
        normalize(key,sample) == null) return false;
    if (key == 'court') {
      return RegExp(r'न्यायालय|अदालत|कोर्ट|\bcourt\b',caseSensitive:false).hasMatch(label);
    }
    if (key == 'thana') {
      return RegExp(r'थाना|पुलिस स्टेशन|\bpolice station\b',caseSensitive:false).hasMatch(label);
    }
    return true;
  }

  static Map<String,String> _pasteRules(String? raw) {
    if (raw == null || raw.length > 64000) return {};
    try {
      final entries = jsonDecode(raw);
      if (entries is! Map) return {};
      return {
        for (final e in entries.entries.take(maxRules))
          if (e.key is String && e.value is String &&
              (safePasteLabel(e.key as String,'0') && pasteFields.containsKey(e.value) ||
              genericPersonRole(e.key as String) == e.value))
            SmartParserCore.label(e.key as String): e.value as String,
      };
    } catch (_) { return {}; }
  }

  static bool validPortableRules(String key, String raw) {
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map) return false;
      final valid = key == pasteStorageKey ? _pasteRules(raw)
          : key == storageKey ? decode(raw) : const <String,String>{};
      return parsed.length == valid.length &&
          parsed.entries.every((entry) => valid[entry.key] == entry.value);
    } catch (_) { return false; }
  }

  static Future<Map<String,String>> readPaste({SecureValueStore? store}) async {
    final legacy = await read(store:store);
    try {
      final value = await (store ?? SecureSettings.valueStore)
          .read(pasteStorageKey).timeout(const Duration(seconds:1));
      return {...legacy,..._pasteRules(value)};
    } catch (_) { return legacy; }
  }

  /// An explicit user selection, never a guess based on a matching value.
  /// The sample is only used to check that the chosen target can parse it.
  static Future<bool> teachPaste(String label, String sample, String key,
      {SecureValueStore? store}) async {
    final canonical = SmartParserCore.label(label);
    if (!validPasteTarget(canonical,sample,key)) return false;
    return _writePasteRule(canonical,key,store:store);
  }

  static Future<bool> teachReviewedRole(String label, String name,
      Iterable<String> savedNames, {SecureValueStore? store}) async {
    final role = genericPersonRole(label);
    if (role == null || name.trim().isEmpty ||
        !RegExp(r'^[A-Za-zऀ-ॣ॰-ॿ .]{2,120}$').hasMatch(name.trim()) ||
        FlexiblePasteText.isUncertain(name)) return false;
    String key(String value) => SmartParserCore.label(value);
    if (savedNames.where((saved) => key(saved) == key(name)).length != 1) return false;
    return _writePasteRule(SmartParserCore.label(label),role,store:store);
  }

  static Future<bool> _writePasteRule(String canonical,String key,
      {SecureValueStore? store}) async {
    final target = store ?? SecureSettings.valueStore;
    var saved = false;
    try {
      await _enqueue(target, () async {
        final data = _pasteRules(await target.read(pasteStorageKey)
            .timeout(const Duration(seconds:1)));
        final matching = data.keys.where((existing) =>
            FlexiblePasteText.labelKey(existing) == FlexiblePasteText.labelKey(canonical)).toList();
        if (matching.any((existing) => data[existing] != key)) return;
        for (final existing in matching) { data.remove(existing); }
        data[canonical] = key;
        while (data.length > maxRules) { data.remove(data.keys.first); }
        await target.write(pasteStorageKey,jsonEncode(data));
        saved = true;
      });
    } catch (_) { return false; }
    return saved;
  }

  static String? pasteField(String raw, Map<String,String> learned) {
    if (UniversalParserLabels.historicalHearingLabel(raw)) return null;
    final wanted = FlexiblePasteText.labelKey(raw);
    final exact = labels[SmartParserCore.label(raw)];
    if (exact != null && exact != 'chargesheet_date') return exact;
    final matches = {for (final e in learned.entries)
      if (FlexiblePasteText.labelKey(e.key) == wanted &&
          (pasteFields.containsKey(e.value) && safePasteLabel(e.key,'0') ||
          genericPersonRole(e.key) == e.value)) e.value};
    return matches.length > 1 ? null : matches.singleOrNull ?? field(raw,learned);
  }
  static const labels = <String,String>{
    ...UniversalParserLabels.commonFields,
    'मुकदमा संख्या':'case_no', 'वाद संख्या':'case_no', 'case number':'case_no',
    'अपराध संख्या':'crime_no', 'crime number':'crime_no',
    'अपराध वर्ष':'year', 'cnr संख्या':'cnr', 'cnr नंबर':'cnr',
    'धाराएँ':'sections', 'sections':'sections',
    'तारीख पेशी':'next_date', 'अग्रिम तिथि':'next_date', 'नियत तिथि':'next_date',
    'अगली पेशी':'next_date', 'next hearing date':'next_date',
    'आरोप पत्र प्रेषित दिनांक':'chargesheet_date', 'आरोपपत्र प्रेषित दिनांक':'chargesheet_date',
    'charge sheet dispatch date':'chargesheet_date',
    'न्यायालय संज्ञान दिनांक':'cognizance_date', 'संज्ञान दिनांक':'cognizance_date',
    'cognizance date':'cognizance_date', 'आरोप गठन दिनांक':'charge_date',
    'charge frame date':'charge_date',
  };
  static final _writes = ParserLearningQueue();

  // Explicit, bounded labels only. Never infer a key from a value.
  static String? field(String raw, [Map<String,String> learned = const {}]) {
    final label = SmartParserCore.label(raw);
    if (UniversalParserLabels.historicalHearingLabel(label)) return null;
    if (UniversalParserLabels.isDispatchDateLabel(label)) return 'chargesheet_date';
    if (!RegExp(r'^[a-z\u0900-\u0963\u0970-\u097f ]{5,48}$').hasMatch(label)) return null;
    final key = SmartParserCore.uniqueLabel(label, labels);
    if (key == 'chargesheet_date') return null;
    if (key == null) return null;
    return learned[label] == key ? learned[label] : key;
  }

  static String? normalize(String key, String raw) {
    if (key.endsWith('_date')) {
      return SmartParserCore.isoDate(raw, shortYear: key == 'next_date');
    }
    if (key == 'case_no' || key == 'crime_no') {
      final number = SmartParserCore.caseNumber(raw);
      return number;
    }
    if (key == 'sections' && !RegExp(r'[0-9०-९]').hasMatch(raw)) return null;
    return PairviAiRegistry.normalize(key,raw);
  }

  static ({String label, String value})? explicit(String line, [Map<String,String> learned = const {}]) {
    var text = line.replaceAll('**','').trim();
    if (text.startsWith('|') && text.endsWith('|')) {
      text = text.substring(1,text.length-1);
      final parts = text.split('|');
      if (parts.length == 2) return (label: parts[0].trim(), value: parts[1].trim());
      return null;
    }
    final match = RegExp(r'^([^:：]{1,48})[:：]\s*(.+)$').firstMatch(text);
    if (match != null) return (label: match[1]!.trim(),value: match[2]!.trim());
    // Once confirmed, the same generic label also works without a colon.
    final normalized = SmartParserCore.label(text);
    final keys = learned.keys.toList()..sort((a,b) => b.length.compareTo(a.length));
    for (final key in keys) {
      if ((field(key) != learned[key] && genericPersonRole(key) != learned[key]) || !normalized.startsWith(key + ' ')) continue;
      final prefix = RegExp('^' + key.split(' ').map(RegExp.escape).join(r'\s+') + r'\s+',
          caseSensitive:false).firstMatch(text);
      if (prefix != null) return (label:key,value:text.substring(prefix.end).trim());
    }
    return null;
  }

  static Map<String,String> decode(String? raw) {
    if (raw == null || raw.length > 64000) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final item in decoded.entries.take(maxRules))
          if (item.key is String && item.value is String &&
              field(item.key as String) == item.value)
            item.key as String: item.value as String,
      };
    } catch (_) { return {}; }
  }

  static Future<void> reset({SecureValueStore? store}) async {
    final target = store ?? SecureSettings.valueStore;
    await _enqueue(target, () async {
      await target.write(storageKey,'{}');
      await target.write(pasteStorageKey,'{}');
    });
  }

  static Future<Map<String,String>> read({SecureValueStore? store}) async {
    try {
      final raw = await (store ?? SecureSettings.valueStore).read(storageKey)
          .timeout(const Duration(seconds: 1));
      return decode(raw);
    } catch (_) { return {}; }
  }

  /// Learn only unique, generic near-label variants whose source value equals
  /// the final saved value. Conflicting or unrecognized labels are ignored.
  static Map<String,String> infer(Iterable<String> sources, Map<String,String> saved) {
    final matches = <String,Set<String>>{};
    final values = <String,Set<String>>{};
    for (final source in sources.take(20)) {
      if (source.length > 30000) continue;
      for (final line in source.split('\n').take(1000)) {
        final pair = explicit(line);
        if (pair == null) continue;
        final label = SmartParserCore.label(pair.label);
        final key = field(label);
        if (key == null || labels.containsKey(label)) continue;
        final value = normalize(key,pair.value);
        if (value == null) continue;
        matches.putIfAbsent(label, () => <String>{}).add(key);
        values.putIfAbsent(label, () => <String>{}).add(value);
      }
    }
    return {
      for (final entry in matches.entries.take(maxRules))
        if (entry.value.length == 1 && values[entry.key]!.length == 1 &&
            _matchesSaved(entry.value.single, values[entry.key]!.single,saved))
          entry.key: entry.value.single,
    };
  }

  static bool _matchesSaved(String key,String source,Map<String,String> saved) {
    if (key == 'crime_no' && source.contains('/')) {
      final parsed = CaseFormParser.crime(source);
      return parsed != null && parsed.year != null &&
          SmartParserCore.canonicalNumber(parsed.serial) == SmartParserCore.canonicalNumber(saved[key] ?? '') && parsed.year == saved['year'];
    }
    if (key == 'case_no' || key == 'crime_no') {
      return SmartParserCore.canonicalNumber(saved[key] ?? '') == SmartParserCore.canonicalNumber(source);
    }
    return normalize(key,saved[key] ?? '') == source;
  }

  static Future<void> remember(Iterable<String> sources, Map<String,String> saved,
      {SecureValueStore? store}) {
    return _rememberRules(infer(sources,saved),store:store);
  }

  static Future<void> rememberBatch(Iterable<({List<String> sources, Map<String,String> saved})> rows,
      {SecureValueStore? store}) {
    final additions = <String,String>{};
    for (final row in rows.take(200)) {
      additions.addAll(infer(row.sources,row.saved));
    }
    return _rememberRules(additions,store:store);
  }

  static Future<void> _rememberRules(Map<String,String> additions,{SecureValueStore? store}) {
    if (additions.isEmpty) return Future<void>.value();
    final target = store ?? SecureSettings.valueStore;
    return _enqueue(target, () async {
      final raw = await target.read(storageKey).timeout(const Duration(seconds:1));
      final current = decode(raw);
      current.addAll(additions);
      while (current.length > maxRules) { current.remove(current.keys.first); }
      await target.write(storageKey,jsonEncode(current));
    }).catchError((Object _) {
      developer.log('CASE_LEARNING_WRITE_FAILED', name: 'pairvi.parser');
    });
  }

  /// Restore must use the same queue as learning edits; a native write may
  /// still be in flight even if the caller has stopped waiting for it.
  static Future<void> restoreIfMissing(String key, String raw, {SecureValueStore? store}) {
    if (!const {storageKey, pasteStorageKey}.contains(key) ||
        !validPortableRules(key, raw)) return Future<void>.value();
    final target = store ?? SecureSettings.valueStore;
    return _enqueue(target, () async {
      if (await target.read(key).timeout(const Duration(seconds: 1)) == null) {
        await target.write(key, raw);
      }
    });
  }

  static Future<void> _enqueue(SecureValueStore target, Future<void> Function() work) =>
      _writes.run(target, work, timeout: const Duration(seconds: 3));

  /// Fallback candidates are review-only, preserve page and line evidence,
  /// and only supplement fields absent in the original OCR parser.
  static List<OcrCandidate> supplements(Map<int,List<String>> pages,
      Iterable<OcrCandidate> original, Map<String,String> learned) {
    final existing = original.map((c) => c.key).toSet();
    final output = <OcrCandidate>[];
    for (final page in pages.entries) {
      if (page.value.isEmpty || page.value.any((text) => text.length > 30000)) continue;
      // Recover the same explicit fact from several independent readings
      // only if every reading agrees. A divergent value stays unresolved.
      final first = page.value.first;
      final lines = first.split('\n');
      for (var i = 0; i < lines.length && i < 1000; i++) {
        final pair = explicit(lines[i],learned);
        if (pair == null) continue;
        final key = field(pair.label,learned);
        if (key == null || existing.contains(key)) continue;
        final value = normalize(key,pair.value);
        if (value == null) continue;
        if (page.value.length > 1 && !page.value.skip(1).every((reading) {
          final values = <String>{};
          for (final line in reading.split('\n').take(1000)) {
            final other = explicit(line,learned);
            if (other == null || field(other.label,learned) != key) continue;
            final normalized = normalize(key,other.value);
            if (normalized != null) values.add(normalized);
          }
          return values.length == 1 && values.single == value;
        })) continue;
        if (output.length >= maxRules) return output;
        output.add(OcrCandidate(key,value,lines[i],i+1,page:page.key,
          alternative:true, sourceType:'explicit_label_fallback'));
      }
    }
    return output;
  }
}


/// Translates a combined FIR identifier into the existing serial/year fields
/// without changing the raw OCR or AI evidence.
class CaseFormParser {
  static ({String serial, String? year})? crime(String raw) {
    final normalized = SmartParserCore.caseNumber(raw);
    if (normalized == null) return null;
    final pieces = normalized.split('/');
    if (pieces.length == 1) return (serial:pieces.first,year:null);
    final year = pieces.last;
    return (serial:pieces.first,year:year.length == 4 ? year : null);
  }

  /// Distinct unambiguous court identifiers on different pages require separate scans.
  static bool multipleCases(Iterable<OcrCandidate> source) {
    for (final key in const ['cnr','case_no','crime_no','year']) {
      final pages = <int,Set<String>>{};
      for (final row in source.where((c)=>c.key==key && !c.superseded)) {
        final value = switch(key) {
          'cnr' => SmartParserCore.cnr(row.value),
          'case_no' => SmartParserCore.canonicalNumber(row.value),
          'crime_no' => SmartParserCore.canonicalNumber(row.value)?.split('/').first,
          _ => CaseParserLearning.normalize(key,row.value),
        };
        if (value != null) pages.putIfAbsent(row.page,()=> <String>{}).add(value);
      }
      if (pages.values.where((v)=>v.length==1).map((v)=>v.single).toSet().length>1) return true;
    }
    return false;
  }

  static List<OcrCandidate> ocrFields(Iterable<OcrCandidate> source) {
    final rows = source.toList();
    final output = <OcrCandidate>[];
    OcrCandidate copy(OcrCandidate c,String key,String value) => OcrCandidate(
      key,value,c.rawLine,c.line,page:c.page,alternative:c.alternative,
      sourceType:c.sourceType,superseded:c.superseded,
      continuedPage:c.continuedPage,continuedLine:c.continuedLine);
    for (final row in rows) {
      if (row.key != 'crime_no') { output.add(row); continue; }
      final parsed = crime(row.value);
      if (parsed == null) continue;
      output.add(copy(row,'crime_no',parsed.serial));
      if (parsed.year != null && !rows.any((c) => c.key == 'year' &&
          c.value == parsed.year && c.page == row.page && c.line == row.line)) {
        output.add(copy(row,'year',parsed.year!));
      }
    }
    return output;
  }

  /// Returns null for a conflicting or malformed FIR identity, never picks
  /// between the year in the identifier and a separately supplied year.
  static PairviAiCase? proposal(PairviAiCase source) {
    final raw = source.value('crime_no');
    if (raw.isEmpty) return source;
    final parsed = crime(raw);
    if (parsed == null) return null;
    final year = source.value('year');
    if (year.isNotEmpty && parsed.year != null && year != parsed.year) return null;
    return PairviAiCase([
      for (final item in source.fields)
        if (item.key == 'crime_no')
          PairviAiValue('crime_no',parsed.serial,item.evidence,item.page)
        else item,
      if (year.isEmpty && parsed.year != null)
        PairviAiValue('year',parsed.year!,source.fields.firstWhere((v) => v.key == 'crime_no').evidence,
          source.fields.firstWhere((v) => v.key == 'crime_no').page),
    ],source.people);
  }
}
