import 'package:flutter/material.dart';

import '../services/cloud_vision_ocr.dart';
import 'local_ocr_setup.dart';
import 'unified_ocr_settings.dart';

class CloudOcrSettingsScreen extends StatefulWidget {
  const CloudOcrSettingsScreen({super.key});

  @override
  State<CloudOcrSettingsScreen> createState() => _CloudOcrSettingsScreenState();
}

class _CloudOcrSettingsScreenState extends State<CloudOcrSettingsScreen> {
  final _key = TextEditingController();
  bool _busy = true, _saved = false, _visible = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final key = await CloudVisionSettings.readKey();
      if (mounted) setState(() => _saved = key != null);
    } catch (_) {
      _message('सुरक्षित स्टोरेज उपलब्ध नहीं है।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value) {
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await CloudVisionSettings.saveKey(_key.text);
      if (mounted) {
        _key.clear();
        setState(() {
          _saved = true;
          _visible = false;
        });
        _message('API Key सुरक्षित हुई। वास्तविक स्कैन से API कनेक्शन जाँचें।');
      }
    } on CloudOcrException catch (e) {
      _message(e.message);
    } catch (_) {
      _message('API Key सुरक्षित नहीं हो सकी।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await CloudVisionSettings.removeKey();
      if (mounted) {
        _key.clear();
        setState(() {
          _saved = false;
          _visible = false;
        });
        _message('API Key हटा दी गई।');
      }
    } catch (_) {
      _message('API Key नहीं हट सकी।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('दस्तावेज पहचान की सेटिंग्स')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const UnifiedOcrSettingsCard(),
        const SizedBox(height: 12),
        const LocalOcrSetup(),
        const SizedBox(height: 12),
        const Text(
          'Google Cloud Vision API (वैकल्पिक)। अपने Google Cloud project में Vision API और billing सक्षम करें। Key को केवल Vision API तक सीमित रखें तथा quota और खर्च की निगरानी करें।',
        ),
        const SizedBox(height: 12),
        Text(_saved ? 'API Key सुरक्षित है।' : 'API Key अभी सुरक्षित नहीं है।'),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          enabled: !_busy,
          obscureText: !_visible,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 128,
          keyboardType: TextInputType.visiblePassword,
          decoration: InputDecoration(
            labelText: 'नई Google Cloud API Key',
            suffixIcon: IconButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _visible = !_visible),
              tooltip: _visible ? 'API Key छिपाएँ' : 'API Key दिखाएँ',
              icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _busy ? null : _save,
          child: const Text('API Key सुरक्षित करें'),
        ),
        OutlinedButton(
          onPressed: _busy || !_saved ? null : _remove,
          child: const Text('API Key हटाएँ'),
        ),
        const SizedBox(height: 16),
        const Text(
          'केवल वैकल्पिक Cloud OCR के लिए इंटरनेट और आपकी अनुमति आवश्यक है। चुने हुए पृष्ठ Google के सर्वर पर जाते हैं और शुल्क लग सकता है। विभागीय अनुमति के बिना संवेदनशील रिकॉर्ड न भेजें। फोन में रखी API Key भी पूरी तरह चोरी-रोधी नहीं है।',
        ),
      ],
    ),
  );
}
