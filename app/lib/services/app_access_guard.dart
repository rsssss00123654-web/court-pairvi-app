import 'package:flutter/material.dart';

import '../utils/secure_settings.dart';

/// Optional local attribution only. No authentication or access restriction.
class OperatorSettings extends ChangeNotifier {
  static final instance = OperatorSettings();
  static const storageKey = 'local_operator_label_v1';
  bool ready = false;
  String operatorLabel = '';

  Future<void> load() async {
    try {
      operatorLabel = cleanOperator(await SecureSettings.read(storageKey)
          .timeout(const Duration(seconds: 1)) ?? '');
    } catch (_) {}
    ready = true;
    notifyListeners();
  }

  static String cleanOperator(String raw) {
    final label = raw.trim();
    return label.length <= 80 && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(label) ? label : '';
  }

  Future<void> setOperator(String value) async {
    final cleaned = cleanOperator(value);
    if (cleaned != value.trim()) throw const FormatException('कर्मचारी नाम अमान्य है।');
    await SecureSettings.write(storageKey, cleaned);
    operatorLabel = cleaned;
    notifyListeners();
  }
}

class OperatorControls extends StatefulWidget {
  const OperatorControls({super.key});
  @override
  State<OperatorControls> createState()=>_OperatorControlsState();
}
class _OperatorControlsState extends State<OperatorControls> {
  final _settings=OperatorSettings.instance;
  bool _busy=false;
  Future<void> _run(Future<void> Function() job) async {
    if(_busy)return;
    setState(()=>_busy=true);
    try { await job(); }
    catch(_) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('कर्मचारी का नाम सुरक्षित नहीं हुआ।'))); }
    finally { if(mounted) setState(()=>_busy=false); }
  }
  @override
  Widget build(BuildContext context)=>ListenableBuilder(listenable:_settings,builder:(context,_)=>Column(children:[
    ListTile(title:const Text('वर्तमान कर्मचारी (स्व-घोषित)'),
      subtitle:Text(_settings.operatorLabel.isEmpty ? 'दर्ज नहीं' : _settings.operatorLabel),
      onTap:_busy||!_settings.ready ? null : () async {
        var value=_settings.operatorLabel;
        final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
          title:const Text('वर्तमान कर्मचारी'),
          content:TextFormField(initialValue:value,maxLength:80,onChanged:(v)=>value=v),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('सुरक्षित करें'))],
        ));
        if(mounted&&approved==true) await _run(()=>_settings.setOperator(value));
      }),
  ]));
}
