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
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }
  Future<void> _read() async {
    if (_reading) return;
    final source = _text.text;
    setState(() => _reading = true);
    final learned = await CaseParserLearning.read(store: widget.learningStore);
    if (!mounted) return;
    setState(() => _reading = false);
    final result = CaseTextEntry.parse(source, learned:learned);
    if (!result.canFill) {
      setState(() => _notice = result.warnings.isEmpty
        ? 'स्पष्ट जानकारी नहीं मिली। कॉलम के नाम सहित पाठ लिखें।'
        : result.warnings.join('\n'));
      return;
    }
    Navigator.pop(context,result);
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
      if(mounted) setState(()=>_notice='सीखे नियम हट गए।');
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
            onChanged: (_) { if (_notice.isNotEmpty) setState(() => _notice = ''); },
          ),
          TextButton(onPressed: _reading ? null : _resetRules, child: const Text('सीखे हुए नियम हटाएँ')),
          if (_notice.isNotEmpty) Text(_notice,
            key: const ValueKey('case-text-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('रद्द')),
      FilledButton(key: const ValueKey('case-text-parse'), onPressed: _reading ? null : _read,
        child: const Text('जानकारी पहचानें')),
    ],
  );
}
