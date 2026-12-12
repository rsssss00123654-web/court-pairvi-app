import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/chatgpt_plan_service.dart';
import '../services/pairvi_ai.dart';

class ChatGptPlanSettingsScreen extends StatefulWidget {
  const ChatGptPlanSettingsScreen({super.key});

  @override
  State<ChatGptPlanSettingsScreen> createState() => _ChatGptPlanSettingsScreenState();
}

class _ChatGptPlanSettingsScreenState extends State<ChatGptPlanSettingsScreen> {
  final _service = ChatGptPlanService.instance;
  List<ChatGptPlanProfile> _profiles = [];
  List<ChatGptPlanModel> _models = [];
  String? _id, _model;
  ChatGptPlanSelection? _saved;
  bool _busy = true, _verified = false;
  String _status = '';

  ChatGptPlanProfile? get _active {
    for (final profile in _profiles) {
      if (profile.id == _id) return profile;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      _profiles = await _service.profiles();
      _saved = await ChatGptPlanSelection.read();
      if (_active == null) {
        final saved = _saved;
        _id = saved != null && _profiles.any((p) => p.id == saved.id)
            ? saved.id : _profiles.isEmpty ? null : _profiles.first.id;
      }
    } catch (_) {
      _status = 'ChatGPT कनेक्शन सुरक्षित स्टोरेज से नहीं पढ़ा जा सका।';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '';
      _verified = false;
    });
    try {
      await action();
    } on ChatGptPlanException catch (error) {
      _status = error.message;
    } on PairviAiException catch (error) {
      _status = error.message;
    } catch (_) {
      _status = 'ChatGPT कार्य पूरा नहीं हुआ। फिर प्रयास करें।';
    } finally {
      await _reload();
    }
  }

  void _clearModels() {
    _models = [];
    _model = null;
    _verified = false;
  }

  Future<void> _signIn({String? id}) => _run(() async {
    _clearModels();
    _id = await _service.signIn(profileId: id);
    _profiles = await _service.profiles();
    _status = _active?.planEnabled == true
        ? 'आप पात्र AI अनुरोधों में अपना ChatGPT प्लान उपयोग कर सकते हैं।'
        : 'लॉगिन पूरा हुआ, लेकिन ChatGPT प्लान उपयोग की अनुमति उपलब्ध नहीं है।';
  });

  Future<void> _loadModels() => _run(() async {
    _clearModels();
    _models = await _service.models(_id!);
    final saved = _saved;
    _model = saved != null && saved.id == _id && _models.any((m) => m.slug == saved.model)
        ? saved.model : _models.isEmpty ? null : _models.first.slug;
    _status = _models.isEmpty ? 'कोई उपलब्ध मॉडल नहीं मिला।' : 'मॉडल सूची प्राप्त हुई।';
  });

  Future<void> _test() => _run(() async {
    await _service.testConnection(_id!, _model!);
    await _service.saveSelection(_id!, _model!);
    _verified = true;
    _status = 'परीक्षण सफल। ChatGPT अकाउंट और मॉडल Pairvi AI के लिए सुरक्षित हैं।';
  });

  Future<void> _signOut() => _run(() async {
    _clearModels();
    final revoked = await _service.signOut(_id!);
    _status = revoked
        ? 'ChatGPT कनेक्शन से लॉगआउट हो गया।'
        : 'फोन से टोकन हटा दिए गए। सर्वर पर अनुमति हटने की पुष्टि नहीं हुई; ChatGPT सेटिंग्स में ऐप डिस्कनेक्ट करें।';
  });

  Future<void> _manageUsage() async {
    try {
      if (await launchUrl(Uri.parse('https://chatgpt.com/settings/usage'),
          mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Do not show platform exceptions.
    }
    if (mounted) setState(() => _status = 'ब्राउज़र नहीं खुल सका। ChatGPT Settings → Usage खोलें।');
  }

  @override
  Widget build(BuildContext context) {
    final connected = _active?.connected == true;
    final enabled = _active?.planEnabled == true;
    return Scaffold(
      appBar: AppBar(title: const Text('ChatGPT प्लान')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('अपने ChatGPT अकाउंट से पात्र AI अनुरोध चलाएँ। यह वैकल्पिक प्रीव्यू है। आपके मौजूदा API Keys और Offline OCR नहीं बदलेंगे।'),
          const SizedBox(height: 12),
          if (_profiles.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey(_id),
              initialValue: _id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'ChatGPT कनेक्शन'),
              items: [
                for (final (index, profile) in _profiles.indexed)
                  DropdownMenuItem(
                    value: profile.id,
                    child: Text('Connection ${index + 1} ${profile.email}', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _busy ? null : (value) => setState(() {
                _id = value;
                _clearModels();
                _status = '';
              }),
            ),
          if (_saved != null)
            Text('Pairvi AI का सुरक्षित मॉडल: ${_saved!.model}'),
          if (_active != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(enabled
                  ? 'ChatGPT प्लान उपयोग की अनुमति है'
                  : connected ? 'लॉगिन है, प्लान उपयोग बंद है' : 'कनेक्शन लॉगआउट है'),
            ),
          FilledButton(
            key: const ValueKey('chatgpt.plan.signin'),
            onPressed: _busy ? null : () => _signIn(id: _id),
            child: const Text('Continue with ChatGPT'),
          ),
          if (_profiles.isNotEmpty)
            OutlinedButton(
              onPressed: _busy ? null : () => _signIn(),
              child: const Text('दूसरा ChatGPT अकाउंट जोड़ें'),
            ),
          OutlinedButton(
            onPressed: _busy || !enabled ? null : _loadModels,
            child: const Text('उपलब्ध मॉडल देखें'),
          ),
          if (_models.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey('models.${_id ?? ''}.${_models.length}'),
              initialValue: _model,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'ChatGPT मॉडल'),
              items: [
                for (final model in _models)
                  DropdownMenuItem(value: model.slug, child: Text(model.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _busy ? null : (value) => setState(() {
                _model = value;
                _verified = false;
              }),
            ),
          FilledButton(
            key: const ValueKey('chatgpt.plan.test'),
            onPressed: _busy || !enabled || _model == null ? null : _test,
            child: const Text('जाँचें और मॉडल सुरक्षित करें'),
          ),
          OutlinedButton(
            onPressed: _busy || !connected ? null : _signOut,
            child: const Text('लॉगआउट'),
          ),
          TextButton(
            onPressed: _manageUsage,
            child: const Text('Manage usage'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_verified) const Text('कनेक्शन परीक्षण सत्यापित है।'),
          if (_status.isNotEmpty)
            Semantics(liveRegion: true, child: Text(_status)),
          const SizedBox(height: 12),
          const Text('इस परीक्षण में कोई केस, डाक, फोटो, PDF या न्यायालय का रिकॉर्ड नहीं भेजा जाता। पात्रता, उपयोग सीमा और उपलब्ध मॉडल आपके ChatGPT अकाउंट पर निर्भर हैं। परीक्षण फोन की दैनिक AI सीमा में गिना जाता है।'),
          const Text('Pairvi AI → AI कार्यप्रणाली में ChatGPT चुनें। फोटो और PDF का समर्थन चुने हुए मॉडल पर निर्भर है। अन्य AI का चयन और अनुमति अलग रहेगी।'),
        ],
      ),
    );
  }
}
