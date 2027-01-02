import 'dart:io';

import 'package:flutter/material.dart';

import '../services/app_update_service.dart';
import '../services/update_transfer.dart';

class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({super.key});

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  final AppUpdateService _service = AppUpdateService();

  UpdateCancellation? _cancellation;

  @override
  void dispose() {
    _cancellation?.cancel();
    super.dispose();
  }

  AppUpdateRelease? _release;
  File? _verifiedApk;
  bool _checking = false;
  bool _downloading = false;
  bool _installing = false;
  AppUpdateDownloadProgress? _progress;
  String? _message;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates(silent: true));
  }

  Future<void> _checkForUpdates({bool silent = false}) async {
    if (!mounted || _checking || _downloading || _installing) return;
    setState(() {
      _checking = true;
      _message = silent ? null : 'नए संस्करण की जाँच हो रही है...';
      _isError = false;
      _verifiedApk = null;
      _release = null;
    });

    final cancellation = _cancellation = UpdateCancellation();
    try {
      final release = await _service.checkForUpdate(cancellation: cancellation);
      if (!mounted) return;
      setState(() {
        _release = release;
        _checking = false;
        _message = release == null
            ? 'आपका ऐप नवीनतम उपलब्ध संस्करण पर है।'
            : 'नया संस्करण ${release.version} (Build ${release.buildNumber}) उपलब्ध है।';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _isError = true;
        _message = 'अपडेट जाँच नहीं हो सकी: $error';
      });
    }
  }

  Future<void> _downloadAndInstall() async {
    final release = _release;
    if (release == null || _checking || _downloading || _installing) return;

    final existingApk = _verifiedApk;
    if (existingApk != null) {
      await _openInstaller(existingApk, release);
      return;
    }

    setState(() {
      _downloading = true;
      _progress = null;
      _message = 'अपडेट APK डाउनलोड हो रही है...';
      _isError = false;
    });

    final cancellation = _cancellation = UpdateCancellation();
    try {
      final apk = await _service.downloadAndVerify(
        release,
        cancellation: cancellation,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      setState(() {
        _verifiedApk = apk;
        _downloading = false;
        _message = 'APK डाउनलोड और SHA-256 सत्यापन सफल।';
      });
      await _openInstaller(apk, release);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _isError = true;
        _message = 'अपडेट डाउनलोड/सत्यापन असफल: $error';
      });
    }
  }

  Future<void> _openInstaller(File apk, AppUpdateRelease release) async {
    if (_installing || !mounted) return;
    setState(() => _installing = true);
    try {
      final result = await _service.launchInstaller(apk, release);
      if (!mounted) return;
      setState(() {
        _message = result == AppUpdateInstallResult.permissionRequired
            ? 'Settings खुली है। “Allow from this source” चालू करें, फिर यहाँ लौटकर “इंस्टॉल करें” दबाएँ।'
            : 'Android Installer खुल गया है। अपडेट पूरा करने के लिए वहाँ Install की पुष्टि करें।';
        _isError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _message = 'Installer नहीं खुल सका: $error';
        _isError = true;
        // A missing or modified file must be downloaded again, not retried forever.
        if (error is FormatException || error is FileSystemException) {
          _verifiedApk = null;
        }
      });
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final progress = _progress;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.system_update_alt),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'ऐप अपडेट',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
                if (_checking)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'नया संस्करण उपलब्ध है या नहीं, यहाँ से जाँचें। डाउनलोड की गई APK इंस्टॉल करने से पहले SHA-256 से सत्यापित होगी।',
              style: TextStyle(fontSize: 12),
            ),
            if (release != null) ...[
              const SizedBox(height: 10),
              Text(
                'नया संस्करण: ${release.version}  •  Build ${release.buildNumber}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (release.releaseNotes.trim().isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  release.releaseNotes,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
            if (_downloading) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(value: progress?.fraction),
              if (progress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    progress.totalBytes > 0
                        ? '${_formatBytes(progress.receivedBytes)} / ${_formatBytes(progress.totalBytes)}'
                        : _formatBytes(progress.receivedBytes),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(
                _message!,
                style: TextStyle(
                  fontSize: 12,
                  color: _isError ? colorScheme.error : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _checking || _downloading || _installing
                      ? null
                      : () => _checkForUpdates(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('अपडेट जाँचें'),
                ),
                if (_downloading)
                  TextButton(onPressed: () => _cancellation?.cancel(), child: const Text('डाउनलोड रोकें')),
                if (release != null)
                  FilledButton.icon(
                    onPressed: _checking || _downloading || _installing ? null : _downloadAndInstall,
                    icon: Icon(
                      _verifiedApk == null
                          ? Icons.download
                          : Icons.install_mobile,
                    ),
                    label: Text(
                      _verifiedApk == null
                          ? 'डाउनलोड व इंस्टॉल करें'
                          : 'इंस्टॉल करें',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
