import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../utils/secure_settings.dart';

/// Optional device-credential gate. No PIN, password or biometric is stored
/// by this app: Android verifies its configured screen lock.
class AppAccessSettings extends ChangeNotifier {
  static final instance = AppAccessSettings();
  static const _lockKey = 'device_access_gate_v1';
  static const _screenKey = 'screen_privacy_v1';
  static const _operatorKey = 'local_operator_label_v1';
  static const _channel = MethodChannel('com.pairvi.register/app_security');
  final _auth = LocalAuthentication();
  bool enabled = false, screenshotProtection = false, ready = false;
  String operatorLabel = '';

  Future<void> load() async {
    ready = false;
    notifyListeners();
    try {
      enabled = await SecureSettings.read(_lockKey) == 'yes';
      screenshotProtection = await SecureSettings.read(_screenKey) == 'yes';
      operatorLabel = cleanOperator(await SecureSettings.read(_operatorKey) ?? '');
      if (screenshotProtection) await _applyScreenshot(true);
      else { try { await _applyScreenshot(false); } catch (_) {} }
      ready = true;
    } catch (_) { /* Do not bypass an unreadable configured gate. */ }
    notifyListeners();
  }

  static String cleanOperator(String raw) {
    final label = raw.trim();
    return label.length <= 80 && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(label) ? label : '';
  }

  Future<bool> authenticate() async {
    try {
      if (!await _auth.isDeviceSupported()) return false;
      return await _auth.authenticate(localizedReason:'कोर्ट पैरवी रजिस्टर खोलने के लिए पहचान सत्यापित करें',
          options: const AuthenticationOptions(biometricOnly:false, stickyAuth:true));
    } catch (_) { return false; }
  }

  Future<bool> setEnabled(bool value) async {
    if (!ready || !await authenticate()) return false;
    await SecureSettings.write(_lockKey,value ? 'yes' : 'no');
    enabled = value;
    notifyListeners();
    return true;
  }

  Future<void> _applyScreenshot(bool value) async {
    await _channel.invokeMethod<void>('setSecure',value);
  }

  Future<void> setScreenshot(bool value) async {
    if (!ready || enabled && !await authenticate()) return;
    await _applyScreenshot(value);
    await SecureSettings.write(_screenKey,value ? 'yes' : 'no');
    screenshotProtection = value;
    notifyListeners();
  }

  Future<void> setOperator(String value) async {
    final cleaned = cleanOperator(value);
    if (cleaned != value.trim()) throw const FormatException('कर्मचारी नाम अमान्य है।');
    if (enabled && !await authenticate()) return;
    await SecureSettings.write(_operatorKey,cleaned);
    operatorLabel = cleaned;
    notifyListeners();
  }
}

/// Keeps the Navigator mounted, but hides its content and blocks input until
/// the Android credential is verified on each return from the background.
class AppAccessGuard extends StatefulWidget {
  const AppAccessGuard({super.key, required this.child});
  final Widget child;
  @override
  State<AppAccessGuard> createState() => _AppAccessGuardState();
}

class _AppAccessGuardState extends State<AppAccessGuard> with WidgetsBindingObserver {
  final _settings = AppAccessSettings.instance;
  bool _locked = true, _checking = false, _wasEnabled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_changed);
    _settings.load();
  }
  void _changed() {
    if (!mounted) return;
    setState(() {
      if (!_settings.ready || _settings.enabled && !_wasEnabled) _locked = true;
      if (_settings.ready && !_settings.enabled) _locked = false;
      _wasEnabled = _settings.enabled;
    });
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_settings.enabled && !_checking &&
        (state == AppLifecycleState.paused || state == AppLifecycleState.hidden)) {
      if (mounted) setState(()=>_locked=true);
    }
  }
  Future<void> _unlock() async {
    if (_checking) return;
    setState(()=>_checking=true);
    final ok = await _settings.authenticate();
    if (mounted) setState(() { _checking=false; _locked=!ok; });
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_changed);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final blocked = _locked || !_settings.ready;
    return Stack(fit:StackFit.expand,children:[
      ExcludeSemantics(excluding:blocked, child: IgnorePointer(ignoring:blocked,
        child: Offstage(offstage:blocked, child:widget.child))),
      if(blocked) Material(color:Theme.of(context).colorScheme.surface,
        child:Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            const Icon(Icons.lock_outline,size:48),
            const SizedBox(height:12),
            Text(_settings.ready ? 'रजिस्टर सुरक्षित है' : 'सुरक्षा सेटिंग्स लोड करें'),
            const SizedBox(height:12),
            FilledButton(onPressed:_checking ? null : () async {
              if (!_settings.ready) await _settings.load(); else await _unlock();
            },child:Text(_settings.ready ? 'पहचान सत्यापित करें' : 'पुनः प्रयास करें')),
          ])))),
    ]);
  }
}

class AppAccessControls extends StatefulWidget {
  const AppAccessControls({super.key});
  @override
  State<AppAccessControls> createState()=>_AppAccessControlsState();
}
class _AppAccessControlsState extends State<AppAccessControls> {
  final _settings=AppAccessSettings.instance;
  bool _busy=false;
  Future<void> _run(Future<void> Function() job) async {
    if(_busy)return;
    setState(()=>_busy=true);
    try { await job(); }
    catch(_) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('सुरक्षा सेटिंग सुरक्षित नहीं हुई।'))); }
    finally { if(mounted) setState(()=>_busy=false); }
  }
  @override
  Widget build(BuildContext context)=>ListenableBuilder(listenable:_settings,builder:(context,_)=>Column(children:[
    SwitchListTile(title:const Text('डिवाइस PIN / फिंगरप्रिंट लॉक'),
      subtitle:const Text('Android की स्क्रीन लॉक पहचान का उपयोग करें।'),
      value:_settings.enabled,onChanged:!_settings.ready||_busy ? null : (value)=>_run(() async {
        if(!await _settings.setEnabled(value)) throw StateError('authentication failed');
      })),
    SwitchListTile(title:const Text('स्क्रीनशॉट सुरक्षा'),value:_settings.screenshotProtection,
      onChanged:!_settings.ready||_busy ? null : (value)=>_run(()=>_settings.setScreenshot(value))),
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
