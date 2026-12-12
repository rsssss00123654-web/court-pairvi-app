import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/chatgpt_plan_service.dart';
import '../services/pairvi_ai.dart';

/// Exercises the settings flow without a browser or storage platform channel.
/// Production actions delegate to the single existing ChatGPT service.
class ChatGptPlanSettingsActions {
  const ChatGptPlanSettingsActions({
    required this.profiles, required this.readSelection,
    required this.signIn, required this.models,
    required this.testAndSaveSelection, required this.signOut,
  });
  final Future<List<ChatGptPlanProfile>> Function() profiles;
  final Future<ChatGptPlanSelection?> Function() readSelection;
  final Future<String> Function({String? profileId}) signIn;
  final Future<List<ChatGptPlanModel>> Function(String) models;
  final Future<ChatGptPlanSelection> Function(String, String) testAndSaveSelection;
  final Future<bool> Function(String) signOut;

  static final live = ChatGptPlanSettingsActions(
    profiles: ChatGptPlanService.instance.profiles,
    readSelection: () => ChatGptPlanSelection.read(),
    signIn: ChatGptPlanService.instance.signIn,
    models: ChatGptPlanService.instance.models,
    testAndSaveSelection: ChatGptPlanService.instance.testAndSaveSelection,
    signOut: ChatGptPlanService.instance.signOut,
  );
}

class ChatGptPlanSettingsScreen extends StatefulWidget {
  const ChatGptPlanSettingsScreen({super.key, this.actions});
  final ChatGptPlanSettingsActions? actions;
  @override
  State<ChatGptPlanSettingsScreen> createState() => _ChatGptPlanSettingsScreenState();
}

class _ChatGptPlanSettingsScreenState extends State<ChatGptPlanSettingsScreen> {
  List<ChatGptPlanProfile> _profiles = [];
  List<ChatGptPlanModel> _models = [];
  String? _id, _model;
  ChatGptPlanSelection? _saved;
  bool _busy = true, _verified = false, _error = false;
  bool _selectionKnown = false, _openingUsage = false;
  String _status = '';
  ChatGptPlanSettingsActions get _actions => widget.actions ?? ChatGptPlanSettingsActions.live;

  ChatGptPlanProfile? _profile(String? id) {
    for (final profile in _profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }
  ChatGptPlanProfile? get _active => _profile(_id);
  bool get _canChooseModel => _active?.connected == true && _active?.planEnabled == true;
  bool get _canTest => !_busy && _selectionKnown && _canChooseModel && _id != null &&
      _model != null && _models.any((model) => model.slug == _model);
  bool get _unsavedSelection => _selectionKnown && _id != null &&
      (_saved == null || _saved!.id != _id || (_model != null && _saved!.model != _model));

  String _accountLabel(ChatGptPlanProfile profile) {
    final number = _profiles.indexOf(profile) + 1;
    return profile.email.isEmpty ? 'अकाउंट $number' : 'अकाउंट $number • ${profile.email}';
  }

  @override
  void initState() { super.initState(); _loadInitial(); }

  Future<void> _readStored({bool restoreSelection = false}) async {
    final profiles = await _actions.profiles();
    final saved = await _actions.readSelection();
    if (!mounted) return;
    _profiles = List.unmodifiable(profiles);
    _saved = saved;
    _selectionKnown = true;
    if (restoreSelection) {
      _id = saved != null && _profile(saved.id) != null ? saved.id : null;
      _model = _id == null ? null : saved!.model;
      _models = [];
    } else if (_id != null && _profile(_id) == null) {
      _id = null;
      _model = null;
      _models = [];
      _verified = false;
    }
  }

  Future<void> _loadInitial() async {
    try {
      await _readStored(restoreSelection: true);
    } catch (_) {
      _selectionKnown = false;
      _error = true;
      _status = 'ChatGPT कनेक्शन और सुरक्षित चयन नहीं पढ़ा जा सका। फिर प्रयास करें।';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() { _busy = true; _status = ''; _verified = false; _error = false; });
    try {
      await action();
    } on ChatGptPlanException catch (error) {
      _status = error.message; _error = true;
    } on PairviAiException catch (error) {
      _status = error.message; _error = true;
    } catch (_) {
      _status = 'ChatGPT कार्य पूरा नहीं हुआ। फिर प्रयास करें।'; _error = true;
    } finally {
      if (mounted && _error) {
        _verified = false;
        try {
          // A failed operation can have changed storage. Read its real state
          // without replacing the operator's current unsaved account/model.
          await _readStored();
        } catch (_) {
          _saved = null; _selectionKnown = false;
          if (_id != null && _profile(_id) == null) {
            _id = null;
            _model = null;
            _models = [];
          }
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearModels() {
    _models = [];
    _model = _saved != null && _saved!.id == _id ? _saved!.model : null;
    _verified = false;
  }
  void _chooseAccount(String? value) {
    if (_busy || value == _id) return;
    setState(() { _id = value; _clearModels(); _status = ''; _error = false; });
  }
  void _chooseModel(String? value) {
    if (_busy || value == _model) return;
    setState(() { _model = value; _verified = false; _status = ''; _error = false; });
  }

  Future<void> _signIn({String? id}) => _run(() async {
    final selected = await _actions.signIn(profileId: id);
    if (!mounted) return;
    _id = selected;
    await _readStored();
    if (!mounted) return;
    _clearModels();
    if (_active == null || !_active!.connected) {
      throw const PairviAiException('ChatGPT लॉगिन सुरक्षित होने की पुष्टि नहीं हुई। फिर प्रयास करें।', code: PairviAiErrorCode.storage);
    }
    _status = _active!.planEnabled
        ? 'लॉगिन पूरा है। उपलब्ध मॉडल चुनकर जाँचें और सुरक्षित करें।'
        : 'लॉगिन पूरा है; इस अकाउंट में ChatGPT प्लान उपयोग की अनुमति उपलब्ध नहीं है।';
  });

  Future<void> _loadModels() {
    final id = _id;
    if (_busy || id == null || !_canChooseModel) return Future.value();
    final selected = _model;
    return _run(() async {
      final models = await _actions.models(id);
      if (!mounted) return;
      _models = List.unmodifiable(models);
      final saved = _saved;
      _model = models.any((model) => model.slug == selected) ? selected : null;
      if (models.isEmpty) {
        _status = 'इस अकाउंट के लिए कोई उपलब्ध मॉडल नहीं मिला।';
      } else if (saved != null && saved.id == id && !models.any((model) => model.slug == saved.model)) {
        _status = 'सुरक्षित मॉडल इस सूची में उपलब्ध नहीं है। दूसरा मॉडल चुनकर जाँचें और सुरक्षित करें।';
      } else {
        _status = 'मॉडल सूची मिली। अपना चयन जाँचकर सुरक्षित करें।';
      }
    });
  }

  Future<void> _test() {
    if (!_canTest) return Future.value();
    final id = _id!, model = _model!;
    return _run(() async {
      final tested = await _actions.testAndSaveSelection(id, model);
      if (!mounted) return;
      final saved = await _actions.readSelection();
      if (!mounted) return;
      if (tested.id != id || tested.model != model || saved == null || !saved.sameAs(tested)) {
        throw const PairviAiException('जाँच के बाद अकाउंट और मॉडल सुरक्षित होने की पुष्टि नहीं हुई। फिर प्रयास करें।', code: PairviAiErrorCode.storage);
      }
      _saved = saved; _selectionKnown = true; _verified = true;
      _status = 'जाँच सफल। चुना अकाउंट और मॉडल Pairvi AI के लिए सुरक्षित हैं।';
    });
  }

  Future<void> _signOut() {
    final id = _id;
    if (_busy || id == null) return Future.value();
    return _run(() async {
      final revoked = await _actions.signOut(id);
      if (!mounted) return;
      await _readStored();
      if (!mounted) return;
      _clearModels();
      _status = revoked
          ? 'ChatGPT कनेक्शन से लॉगआउट हो गया।'
          : 'फोन से टोकन हट गए। सर्वर पर अनुमति हटने की पुष्टि नहीं हुई; ChatGPT सेटिंग्स में ऐप डिस्कनेक्ट करें।';
    });
  }

  Future<void> _manageUsage() async {
    if (_busy || _openingUsage) return;
    setState(() => _openingUsage = true);
    try {
      if (await launchUrl(Uri.parse('https://chatgpt.com/settings/usage'), mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Browser/platform details can contain account information.
    } finally {
      if (mounted) setState(() => _openingUsage = false);
    }
    if (mounted) setState(() {
      _error = true;
      _status = 'ब्राउज़र नहीं खुल सका। ChatGPT Settings → Usage खोलें।';
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    final savedAccount = _profile(_saved?.id);
    return Scaffold(
      appBar: AppBar(title: const Text('ChatGPT प्लान')),
      body: ListView(
        key: const ValueKey('chatgpt.plan.scroll'),
        padding: const EdgeInsets.all(16),
        children: [
          const Text('अपने ChatGPT अकाउंट का उपलब्ध मॉडल चुनें। जाँच सफल होने पर उसे Pairvi AI के लिए सुरक्षित करें।'),
          const SizedBox(height: 12),
          if (_selectionKnown)
            Card(key: const ValueKey('chatgpt.plan.saved'), child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Pairvi AI का सुरक्षित चयन', style: Theme.of(context).textTheme.titleMedium),
                if (_saved == null) const Text('अभी कोई ChatGPT अकाउंट और मॉडल सुरक्षित नहीं है।')
                else ...[
                  Text('अकाउंट: ${savedAccount == null ? 'यह कनेक्शन अब उपलब्ध नहीं है' : _accountLabel(savedAccount)}'),
                  Text('मॉडल: ${_saved!.model}'),
                  if (savedAccount != null && !savedAccount.connected) const Text('इस सुरक्षित अकाउंट में दोबारा लॉगिन करें।'),
                ],
              ]),
            )),
          if (!_selectionKnown && !_busy)
            OutlinedButton(key: const ValueKey('chatgpt.plan.reload'), onPressed: () => _run(() => _readStored(restoreSelection: true)), child: const Text('सुरक्षित चयन फिर पढ़ें')),
          const SizedBox(height: 12),
          if (_profiles.isNotEmpty)
            DropdownButtonFormField<String>(
              key: const ValueKey('chatgpt.plan.account'),
              initialValue: _id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'ChatGPT अकाउंट'),
              hint: const Text('अकाउंट चुनें'),
              items: [for (final profile in _profiles)
                DropdownMenuItem(value: profile.id, child: Text(_accountLabel(profile), maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _busy ? null : _chooseAccount,
            ),
          if (active != null)
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(
              active.planEnabled && active.connected ? 'इस अकाउंट में ChatGPT प्लान उपयोग की अनुमति है।'
                : active.connected ? 'लॉगिन है; प्लान उपयोग की अनुमति उपलब्ध नहीं है।' : 'इस अकाउंट में लॉगिन करें।',
            )),
          FilledButton(key: const ValueKey('chatgpt.plan.signin'), onPressed: _busy ? null : () => _signIn(id: _id), child: const Text('Continue with ChatGPT')),
          if (_profiles.isNotEmpty)
            OutlinedButton(key: const ValueKey('chatgpt.plan.add-account'), onPressed: _busy ? null : () => _signIn(), child: const Text('दूसरा ChatGPT अकाउंट जोड़ें')),
          const SizedBox(height: 8),
          OutlinedButton(key: const ValueKey('chatgpt.plan.models'), onPressed: _busy || !_canChooseModel ? null : _loadModels, child: const Text('उपलब्ध मॉडल देखें')),
          if (_models.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const ValueKey('chatgpt.plan.model'),
              initialValue: _model,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'ChatGPT मॉडल'),
              hint: const Text('मॉडल चुनें'),
              items: [for (final model in _models)
                DropdownMenuItem(value: model.slug, child: Text(model.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _busy ? null : _chooseModel,
            ),
          ],
          if (_unsavedSelection)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('यह नया चयन अभी सुरक्षित नहीं है।', key: ValueKey('chatgpt.plan.unsaved'))),
          const SizedBox(height: 8),
          FilledButton(key: const ValueKey('chatgpt.plan.test'), onPressed: _canTest ? _test : null, child: const Text('जाँचें और मॉडल सुरक्षित करें')),
          const Text('जाँच में छोटा काल्पनिक निर्देश भेजा जाता है और यह फोन की दैनिक AI सीमा में गिना जाता है।'),
          const SizedBox(height: 8),
          OutlinedButton(key: const ValueKey('chatgpt.plan.signout'), onPressed: _busy || active?.connected != true ? null : _signOut, child: const Text('लॉगआउट')),
          TextButton(onPressed: _busy || _openingUsage ? null : _manageUsage, child: const Text('Manage usage')),
          if (_busy) const LinearProgressIndicator(),
          if (_verified) const Text('जाँच सफल और चयन सुरक्षित है।', key: ValueKey('chatgpt.plan.verified')),
          if (_status.isNotEmpty)
            Semantics(liveRegion: true, child: Text(_status, key: const ValueKey('chatgpt.plan.status'), style: TextStyle(color: _error ? Theme.of(context).colorScheme.error : null))),
          const SizedBox(height: 12),
          const Text('सुरक्षित करने के बाद Pairvi AI → AI कार्यप्रणाली में ChatGPT चुनें। मॉडल और उपयोग सीमा आपके ChatGPT अकाउंट पर निर्भर हैं।'),
        ],
      ),
    );
  }
}
