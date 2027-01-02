import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../services/backup_restore_file_service.dart';
import '../services/register_recovery_service.dart';
import '../utils/portable_backup_service.dart';

class RegisterRecoveryScreen extends StatefulWidget {
  const RegisterRecoveryScreen({super.key, required this.onRecovered});
  final VoidCallback onRecovered;
  @override
  State<RegisterRecoveryScreen> createState() => _RegisterRecoveryScreenState();
}

class _RegisterRecoveryScreenState extends State<RegisterRecoveryScreen> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  @override
  void dispose() { _password.dispose(); super.dispose(); }
  Future<void> _restore() async {
    if (_busy) return;
    final password = _password.text;
    final onRecovered = widget.onRecovered;
    setState(() { _busy = true; _error = null; });
    File? staged;
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.any,
          allowMultiple: false, withData: false, withReadStream: true);
      if (picked == null || !mounted) return;
      staged = await BackupRestoreFileService().stage(picked.files.single);
      if (!mounted) return;
      final inspection = await PortableBackupService.instance.inspect(staged, password);
      if (!mounted) return;
      final confirm = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('अलग रजिस्टर में Restore'),
        content: Text('केस: ${inspection.caseCount} • डाक: ${inspection.dakCount} • दस्तावेज: ${inspection.attachmentCount}\n'
            'पुराना रजिस्टर, दस्तावेज और कुंजियाँ सुरक्षित रहेंगे। सफल जाँच के बाद ऐप दोबारा खोलने पर नया रजिस्टर खुलेगा।'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द करें')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore करें'))],
      ));
      if (confirm != true || !mounted) return;
      await RegisterRecoveryService.restore(staged, password);
      if (mounted) _password.clear();
      // Publication has committed. Show completion even if the old route was disposed.
      onRecovered();
    } catch (_) {
      if (mounted) setState(() => _error = 'Restore पूरा नहीं हुआ। पुराना रजिस्टर सुरक्षित है। पासवर्ड, बैकअप और खाली जगह जाँचें।');
    } finally {
      try { if (staged != null && await staged.exists()) await staged.delete(); } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }
  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy, child: Scaffold(
    appBar: AppBar(title: const Text('बैकअप से रजिस्टर रिकवरी')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('सत्यापित पूर्ण बैकअप चुनें। मौजूदा रजिस्टर या उसकी audit history मिटाई नहीं जाएगी।'),
      TextField(controller: _password, obscureText: true, enabled: !_busy,
          decoration: const InputDecoration(labelText: 'बैकअप पासवर्ड')),
      if (_error != null) Text(_error!),
      FilledButton(onPressed: _busy ? null : _restore,
          child: Text(_busy ? 'Restore चल रहा है…' : 'बैकअप चुनें और जाँचें')),
    ]),
  ));
}
