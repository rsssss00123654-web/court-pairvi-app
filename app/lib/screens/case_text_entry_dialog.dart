import 'package:flutter/material.dart';
import '../services/case_text_entry.dart';
import '../services/case_parser_learning.dart';
import '../utils/secure_settings.dart';

/// The paste box never uses a network service or writes to the database.
class CaseTextEntryDialog extends StatefulWidget {
  const CaseTextEntryDialog({super.key, this.learningStore});
  final SecureValueStore? learningStore;
  @override
  State<CaseTextEntryDialog> createState() => _CaseTextEntryDialogState();
}
class _CaseTextEntryDialogState extends State<CaseTextEntryDialog> {
  final _text = TextEditingController();
  String _notice = '';
  bool _reading = false;
  CaseTextResult? _preview;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }
  Future<void> _read({bool forcePreview = false}) async {
    if (_reading) return;
    var source = _text.text;
    setState(() => _reading = true);
    final learned = await CaseParserLearning.readPaste(store: widget.learningStore);
    if (!mounted) return;
    final records = CaseTextEntry.splitRecords(source, learned:learned);
    if (records.length > 1) {
      final selected = await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title: const Text('कौन-सा मुकदमा भरना है?'),
        children:[
          for (var i = 0; i < records.length; i++)
            SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,records[i]),
              child:Text('${i+1}. ${records[i].split('\n').take(3).join(' • ')}')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx),child:const Text('रद्द')),
        ],
      ));
      if (!mounted) return;
      if (selected == null) { setState(()=>_reading=false); return; }
      source = selected;
      _text.text = selected;
    }
    final result = CaseTextEntry.parse(source, learned:learned);
    if (result.canFill && result.teachable.isEmpty && !forcePreview) {
      Navigator.pop(context,result);
      return;
    }
    setState(() {
      _reading = false;
      _preview = result;
      _notice = result.canFill ? '' : (result.warnings.isEmpty
        ? 'स्पष्ट जानकारी नहीं मिली। नीचे उपलब्ध शीर्षक सिखाएँ या पाठ ठीक करें।'
        : result.warnings.join('\n'));
    });
  }

  Future<void> _teach(({String label, String value}) item) async {
    final key = await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text('“${item.label}” किस फ़ील्ड का शीर्षक है?'),
      children:[
        const Padding(padding:EdgeInsets.symmetric(horizontal:24),
          child:Text('केवल शीर्षक इस फोन में सीखा जाएगा, उसका मान नहीं।')),
        for (final field in CaseParserLearning.pasteFields.entries)
          if (CaseParserLearning.validPasteTarget(item.label,item.value,field.key))
            SimpleDialogOption(
              key:ValueKey('case-text-teach-field-${field.key}'),
              onPressed:()=>Navigator.pop(ctx,field.key),child:Text(field.value)),
        SimpleDialogOption(onPressed:()=>Navigator.pop(ctx),child:const Text('रद्द')),
      ],
    ));
    if (!mounted || key == null) return;
    setState(() => _reading = true);
    final saved = await CaseTextEntry.teach(item.label,item.value,key,
        store:widget.learningStore);
    if (!mounted) return;
    setState(() => _reading = false);
    if (saved) {
      await _read(forcePreview:true);
    } else {
      setState(() => _notice = 'यह शीर्षक नहीं सिखाया गया। मान या पुराने नियम की जाँच करें।');
    }
  }
  Future<void> _resetRules() async {
    final approved = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('सीखे हुए मुकदमा नियम हटाएँ?'),
      content:const Text('केवल स्थानीय Parser नियम हटेंगे। दर्ज मुकदमे सुरक्षित रहेंगे। सीखना फिर भी सक्रिय रहेगा।'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('नियम हटाएँ')),
      ]));
    if (!mounted || approved != true) return;
    setState(()=>_reading=true);
    try {
      await CaseParserLearning.reset(store: widget.learningStore);
      if(mounted) setState(() { _preview = null; _notice='सीखे नियम हट गए।'; });
    } catch (_) {
      if(mounted) setState(()=>_notice='नियम नहीं हटे। पुनः प्रयास करें।');
    } finally { if(mounted) setState(()=>_reading=false); }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('टेक्स्ट से मुकदमा भरें'),
    content: SizedBox(width: 520, child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('टेबल, Excel की कॉपी, सूची या पैराग्राफ पेस्ट करें। एक बार में एक मुकदमा दें। पहचान फोन पर होगी; भरने से पहले नतीजा जाँचें।'),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('case-text-input'), controller: _text,
            enabled: !_reading, minLines: 6, maxLines: 10, maxLength: CaseTextEntry.maxChars,
            keyboardType: TextInputType.multiline, textInputAction: TextInputAction.newline,
            decoration: const InputDecoration(
              border: OutlineInputBorder(), labelText: 'मुकदमे का पूरा विवरण',
              hintText: 'न्यायालय…, मुकदमा संख्या…, अपराध संख्या…, धारा…, थाना…, साक्षी…, तारीख पेशी…',
              alignLabelWithHint: true),
            onChanged: (_) { if (_preview != null || _notice.isNotEmpty) setState(() { _preview = null; _notice = ''; }); },
          ),
          if (_preview?.teachable.isNotEmpty == true) ...[
            const Text('कॉलम पहचानना सिखाएँ (वैकल्पिक):'),
            for (final item in _preview!.teachable)
              ListTile(
                title:Text(item.label),subtitle:Text(item.value),
                trailing:TextButton(
                  key:ValueKey('case-text-teach-${item.label}'),
                  onPressed: _reading ? null : () => _teach(item),
                  child:const Text('सिखाएँ'))),
          ],
          TextButton(onPressed: _reading ? null : _resetRules, child: const Text('सीखे हुए नियम हटाएँ')),
          if (_notice.isNotEmpty) Text(_notice,
            key: const ValueKey('case-text-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('रद्द')),
      if (_preview != null && _preview!.sourceText.isNotEmpty && !_preview!.blocked)
        TextButton(onPressed: _reading ? null : () => Navigator.pop(context,
          CaseTextResult(_preview!.proposal,_preview!.warnings,
            sourceText:_preview!.sourceText,requestAi:true)),
          child: const Text('AI से समीक्षा करें')),
      if (_preview?.canFill == true)
        FilledButton(key:const ValueKey('case-text-review-learned'),
          onPressed:_reading ? null : () => Navigator.pop(context,_preview),
          child:const Text('मिली जानकारी जाँचें'))
      else
        FilledButton(key: const ValueKey('case-text-parse'), onPressed: _reading ? null : _read,
          child: const Text('जानकारी पहचानें')),
    ],
  );
}
