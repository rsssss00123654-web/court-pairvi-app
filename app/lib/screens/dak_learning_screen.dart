import 'package:flutter/material.dart';
import '../models/dak_record.dart';
import '../utils/dak_learning.dart';
import '../utils/dak_ocr_parser.dart';
import 'dak_widgets.dart';

class DakLearningScreen extends StatefulWidget {
  const DakLearningScreen({super.key, required this.category});
  final DakCategory category;
  @override
  State<DakLearningScreen> createState() => _DakLearningScreenState();
}

class _DakLearningScreenState extends State<DakLearningScreen> {
  DakLearning _rules = DakLearning.empty;
  late DakCategory _category;
  final _label = TextEditingController();
  final _heading = TextEditingController();
  String? _field;
  String _subject = '';
  bool _busy = true;
  @override
  void initState() {
    super.initState();
    _category = widget.category;
    _load();
  }
  Future<void> _load() async {
    try {
      final value = await DakLearning.load(requireAvailable: true);
      if (mounted) setState(() { _rules = value; _busy = false; });
    } catch (_) {
      if (mounted) dakMessage(context, 'सीखे नियम नहीं पढ़े जा सके। वापस जाकर पुनः खोलें।');
    }
  }
  @override
  void dispose() { _label.dispose(); _heading.dispose(); super.dispose(); }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try { await operation(); }
    on FormatException catch (e) { if (mounted) dakMessage(context, e.message); }
    catch (_) { if (mounted) dakMessage(context, 'नियम सुरक्षित नहीं हो सके।'); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _replace(DakLearning Function(DakLearning) transform) async {
    final next = await DakLearning.mutate(transform);
    if (mounted) setState(() => _rules = next);
  }
  Future<void> _add() => _run(() async {
    final field = _field;
    if (field == null) throw const FormatException('पहले कॉलम चुनें।');
    final label = _label.text;
    if (DakOcrParser.isBuiltInLabel(label)) {
      throw const FormatException('यह लेबल पहले से पहचान में है; उसका नियम नहीं बदला जाएगा।');
    }
    _rules.add(_category, label, field, subject: _subject);
    if (!await confirmDakAction(context, title: 'इस लेबल का अर्थ याद रखें?',
      message: '${_category.label} में “${label.trim()}” का अर्थ ${DakRecord.fieldLabels[field]} रहेगा। व्यक्तिगत नाम, पता या वास्तविक संख्या सुरक्षित न करें।',
      action: 'याद रखें')) return;
    await _replace((latest) => latest.add(_category, label, field, subject: _subject));
    if (mounted) _label.clear();
  });
  Future<void> _addHeading() => _run(() async {
    final heading = _heading.text.trim();
    final builtIn = DakOcrParser.categoriesIn(heading);
    if (builtIn.isNotEmpty) {
      throw const FormatException('यह शीर्षक पहले से पहचाना जाता है; मूल नियम नहीं बदलेंगे।');
    }
    _rules.addHeading(heading, _category);
    if (!await confirmDakAction(context, title: 'सामान्य डाक शीर्षक याद रखें?',
      message: 'इस छपे हुए शीर्षक की सटीक पहचान चुनी श्रेणी में होगी। अन्य श्रेणी से विरोध होने पर ऐप समीक्षा मांगेगा।',
      action: 'याद रखें')) return;
    // Reload to avoid overwriting changes from a different learning screen.
    await _replace((latest) => latest.addHeading(heading, _category));
    if (mounted) _heading.clear();
  });

  @override
  Widget build(BuildContext context) {
    final fields = (_subject.isEmpty ? _category.storageFieldKeys : _category.fieldsForSubject(_subject)).where(DakLearning.allowedFields.contains).toList();
    final scope = DakLearning.scopeKey(_category, _subject);
    final scopedRules = {...?_rules.typedRules[scope], ...?_rules.rules[scope]};
    return Scaffold(
      appBar: AppBar(title: const Text('OCR के सीखे नियम')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('स्वतः सीखना हमेशा सक्रिय है। सही जानकारी जाँचकर डाक सुरक्षित करें; सुरक्षित सामान्य नियम अगली ऑफलाइन पहचान में अपने आप लागू होंगे। यहाँ नियम देख, जोड़ या हटा सकते हैं।'),
        if (_busy) const LinearProgressIndicator(),
        DropdownButtonFormField<DakCategory>(
          value: _category, isExpanded: true,
          decoration: const InputDecoration(labelText: 'डाक श्रेणी'),
          items: [for (final c in DakCategory.values)
            DropdownMenuItem(value: c, child: Text(c.label, overflow: TextOverflow.ellipsis))],
          onChanged: _busy ? null : (c) {
            if (c != null) setState(() { _category = c; _field = null; _subject = ''; });
          }),
        if (DakLearning.subjectTypes(_category).isNotEmpty)
          DropdownButtonFormField<String>(
            value: _subject, isExpanded: true,
            decoration: const InputDecoration(labelText: 'पत्र प्रकार (सीखे नियम)'),
            items: [const DropdownMenuItem(value: '', child: Text('सामान्य श्रेणी')),
              for (final type in DakLearning.subjectTypes(_category))
                DropdownMenuItem(value: type, child: Text(type, overflow: TextOverflow.ellipsis))],
            onChanged: _busy ? null : (value) => setState(() { _subject = value ?? ''; _field = null; })),
        TextField(controller: _label, enabled: !_busy, maxLength: 48,
          decoration: const InputDecoration(labelText: 'अलग छपा सामान्य लेबल')),
        DropdownButtonFormField<String>(
          key: ValueKey(_category),
          value: fields.contains(_field) ? _field : null, isExpanded: true,
          decoration: const InputDecoration(labelText: 'इसका सही कॉलम'),
          items: [for (final key in fields)
            DropdownMenuItem(value: key, child: Text(DakRecord.fieldLabels[key]!))],
          onChanged: _busy ? null : (v) => setState(() => _field = v)),
        FilledButton(onPressed: _busy ? null : _add, child: const Text('लेबल याद रखें')),
        const Divider(),
        for (final entry in scopedRules.entries)
          ListTile(title: Text(entry.key), subtitle: Text(DakRecord.fieldLabels[entry.value]!),
            trailing: IconButton(tooltip: 'नियम हटाएँ', icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : () => _run(() => _replace((latest) => latest.remove(_category, entry.key, subject: _subject))))),
        if (_rules.courtsFor(_category).isNotEmpty) ...[
          const Divider(),
          const Text('सीखे न्यायालय नाम'),
          for (final entry in _rules.courtsFor(_category).entries)
            ListTile(title: Text(entry.key), subtitle: Text(entry.value),
              trailing: IconButton(tooltip: 'न्यायालय नियम हटाएँ', icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _run(() => _replace((latest) => latest.removeCourt(_category, entry.key))))),
        ],
        const Divider(),
        const Text('दस्तावेज़ शीर्षक की पहचान'),
        const Text('नया सामान्य छपा शीर्षक चुनकर ऊपर की श्रेणी से जोड़ें। केवल सटीक शीर्षक याद रखा जाएगा।'),
        TextField(controller: _heading, enabled: !_busy, maxLength: 80,
          decoration: const InputDecoration(labelText: 'सामान्य दस्तावेज़ शीर्षक')),
        FilledButton(onPressed: _busy ? null : _addHeading, child: const Text('शीर्षक याद रखें')),
        for (final entry in _rules.headingRules.entries.where((e) => e.value == _category.name))
          ListTile(title: Text(entry.key), subtitle: Text(_category.label),
            trailing: IconButton(tooltip: 'शीर्षक नियम हटाएँ', icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : () => _run(() async {
                await _replace((latest) => latest.removeHeading(entry.key));
              }))),
        Wrap(spacing: 8, children: [
          OutlinedButton(onPressed: _busy ? null : () => _run(() async {
            await (await DakLearning.load(requireAvailable: true)).backup();
            if (mounted) dakMessage(context, 'इसी डिवाइस पर नियमों की प्रति सुरक्षित हुई।');
          }), child: const Text('नियमों की स्थानीय प्रति')),
          OutlinedButton(onPressed: _busy ? null : () => _run(() async {
            final previous = await DakLearning.restoreBackup();
            if (!mounted) return;
            if (previous == null) { dakMessage(context, 'कोई स्थानीय प्रति नहीं है।'); return; }
            if (await confirmDakAction(context, title: 'सीखे नियम वापस लाएँ?',
              message: 'मौजूदा सीखे लेबल स्थानीय प्रति से बदलेंगे; डाक रिकॉर्ड नहीं बदलेंगे।',
              action: 'वापस लाएँ')) await _replace((_) => previous);
          }), child: const Text('प्रति से वापस लाएँ')),
          TextButton(onPressed: _busy ? null : () => _run(() async {
            if (await confirmDakAction(context, title: 'सभी सीखे लेबल हटाएँ?',
              message: 'मूल OCR नियम और डाक रिकॉर्ड सुरक्षित रहेंगे।', action: 'रीसेट'))
              await _replace((_) => DakLearning.empty);
          }), child: const Text('सीखे नियम रीसेट करें')),
        ]),
      ]),
    );
  }
}
