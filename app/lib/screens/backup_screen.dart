// The backup screen keeps user-facing Hindi messages readable; string-style lints are
// intentionally not enforced here. Async context use is guarded with mounted checks.
// ignore_for_file: prefer_interpolation_to_compose_strings

import 'dart:convert';
import 'dart:io';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../database/database_helper.dart';
import '../utils/portable_backup_service.dart';
import '../utils/full_backup.dart';
import '../utils/health_check_service.dart';
import '../models/case_model.dart';
import '../models/pairvi_task.dart';
import '../utils/constants.dart';
import '../utils/notification_helper.dart';
import '../utils/pdf_report_helper.dart';
import '../widgets/app_update_card.dart';

class BackupScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  const BackupScreen({super.key, required this.onDataChanged});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  TimeOfDay _alertTime = const TimeOfDay(hour: 8, minute: 0);
  bool _healthCheckRunning = false;
  List<HealthCheckItem>? _healthCheckResults;
  DateTime? _healthCheckedAt;
  int _backupRetentionCount = 3;
  int _localBackupCount = 0;
  String? _lastBackupSuccess;
  String? _lastBackupError;

  @override
  void initState() {
    super.initState();
    _loadBackupPreferences();
  }

  Future<void> _loadBackupPreferences() async {
    try {
      final service = PortableBackupService.instance;
      await service.cleanupTemporaryFiles();
      final count = await service.retentionCount();
      final backups = await service.localBackups();
      final lastSuccess = await service.lastSuccessfulBackupAt();
      final lastError = await service.lastBackupErrorAt();
      if (mounted) {
        setState(() {
          _backupRetentionCount = count;
          _localBackupCount = backups.length;
          _lastBackupSuccess = lastSuccess;
          _lastBackupError = lastError;
        });
      }
    } catch (_) {
      // Backup screen remains usable with the default retention count.
    }
  }


  String _formatBackupTimestamp(String? value) {
    final parsed = DateTime.tryParse(value ?? '');
    return parsed == null
        ? 'उपलब्ध नहीं'
        : parsed.toLocal().toString().split('.').first;
  }

  Future<void> _shareExistingBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final files = await PortableBackupService.instance.localBackups();
      if (files.isEmpty) {
        _snack('कोई verified स्थानीय backup copy उपलब्ध नहीं है।');
        return;
      }
      if (!mounted) return;
      final selected = await showDialog<File>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('स्थानीय encrypted backup चुनें'),
          content: SizedBox(
            width: double.maxFinite,
            height: 300,
            child: ListView(
              children: files.map((file) => ListTile(
                leading: const Icon(Icons.lock_outline),
                title: Text(file.uri.pathSegments.last),
                subtitle: const Text('Verified encrypted local copy'),
                onTap: () => Navigator.pop(dialogContext, file),
              )).toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('बंद करें'),
            ),
          ],
        ),
      );
      if (!mounted || selected == null) return;
      await Share.shareXFiles(
        [XFile(selected.path)],
        subject: 'कोर्ट पैरवी रजिस्टर – encrypted backup copy',
        text: 'यह password-protected verified backup है। इसे सुरक्षित off-device स्थान पर रखें और पासवर्ड अलग सुरक्षित रखें।',
      );
    } catch (_) {
      _snack('स्थानीय backup share नहीं हो सका।');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _loadBackupPreferences();
      }
    }
  }

  Future<void> _exportCsv() async {
    setState(() => _busy = true);
    try {
      final cases = await DatabaseHelper.instance.getAllCases();
      if (cases.isEmpty) { _snack('कोई केस उपलब्ध नहीं है।'); return; }
      await DatabaseHelper.instance.recordAuditEvent(
        eventType: 'export.csv',
        entityType: 'backup',
        details: {'case_count': cases.length, 'format': 'csv'},
      );
      final rows = <List<dynamic>>[CaseModel.csvHeaders, ...cases.map((c) => c.toCsvRow())];
      final csvText = '\uFEFF${const ListToCsvConverter().convert(rows)}';
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/court_pairvi_register_${AppConstants.todayYmd()}.csv');
      await file.writeAsString(csvText, encoding: utf8);
      await Share.shareXFiles([XFile(file.path)], subject: 'कोर्ट पैरवी रजिस्टर बैकअप');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }


  Future<List<PairviTask>> _getPendingReminderTasksForRestore() async {
    const pageSize = 500;
    final eligibleTasks = <PairviTask>[];
    var offset = 0;

    // Keep reading pages until every restored task has been considered.
    while (true) {
      final page = await DatabaseHelper.instance.getPairviTasks(
        limit: pageSize,
        offset: offset,
      );
      eligibleTasks.addAll(
        page.where(
          (task) =>
              task.id != null && !task.isDone && task.reminderAtUtc != null,
        ),
      );
      if (page.length < pageSize) break;
      offset += page.length;
    }
    return eligibleTasks;
  }

  Future<void> _fullBackup(bool restore) async {
    String password = '';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(restore ? 'एन्क्रिप्टेड बैकअप Restore' : 'एन्क्रिप्टेड पूर्ण बैकअप'),
        content: TextField(
          obscureText: true,
          onChanged: (value) => password = value,
          decoration: const InputDecoration(
            labelText: 'पासवर्ड (कम से कम 12 अक्षर)',
            helperText: 'Restore के लिए वही पासवर्ड डालें जो बैकअप बनाते समय रखा था।',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द करें')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('जारी रखें')),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    if (password.length < 12) {
      _snack('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
      return;
    }

    setState(() => _busy = true);
    File? stagedRestoreFile;
    try {
      if (restore) {
        FilePickerResult? picked;
        try {
          // Android document providers do not consistently expose custom
          // extensions as a selectable MIME type. Open the system picker for
          // any document, then enforce the .pairvi extension ourselves.
          picked = await FilePicker.platform.pickFiles(
            type: FileType.any,
            allowMultiple: false,
            // Android document providers may return content:// URIs.
            // Read bytes so the selected backup can be staged locally.
            withData: true,
          );
        } catch (error) {
          if (mounted) {
            _snack('Android फ़ाइल चयन नहीं खुल सका: $error');
          }
          return;
        }
        if (!mounted || picked == null || picked.files.isEmpty) return;

        final selected = picked.files.single;
        // Do not trust provider-reported filenames/extensions. Android cloud
        // providers may omit or rewrite extensions; inspect() authenticates
        // the actual encrypted backup format before any restore is applied.
        File selectedFile;
        final selectedBytes = selected.bytes;
        if (selectedBytes != null && selectedBytes.isNotEmpty) {
          final tempDirectory = await getTemporaryDirectory();
          stagedRestoreFile = File(tempDirectory.path + '/pairvi_restore_' + DateTime.now().microsecondsSinceEpoch.toString() + '.pairvi');
          await stagedRestoreFile!.writeAsBytes(selectedBytes, flush: true);
          selectedFile = stagedRestoreFile!;
        } else {
          final selectedPath = selected.path;
          if (selectedPath == null || selectedPath.isEmpty) {
            _snack('फ़ाइल चुनी गई, लेकिन Android से उसका डेटा नहीं मिल सका। फ़ाइल को Downloads में सेव करके दोबारा चुनें।');
            return;
          }
          selectedFile = File(selectedPath);
          if (!await selectedFile.exists()) {
            _snack('चुनी गई backup फ़ाइल पढ़ी नहीं जा सकी। उसे Downloads में सेव करके फिर चुनें।');
            return;
          }
        }
        final destinationEmpty = await FullBackup.isRegisterEmpty();
        if (!destinationEmpty) {
          _snack('इस डिवाइस का रजिस्टर खाली नहीं है या attachment recovery लंबित है। पहले verified backup लें; मौजूदा रिकॉर्ड overwrite नहीं किए जाएँगे।');
          return;
        }
        final inspection = await PortableBackupService.instance.inspect(
          selectedFile,
          password,
        );
        if (!mounted) return;
        final confirmRestore = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('बैकअप सत्यापित हो गया'),
            content: Text(
              'केस: ${inspection.caseCount}\n'
              'सुनवाई: ${inspection.hearingCount}\n'
              'गवाह: ${inspection.witnessCount}\n'
              'अभियुक्त: ${inspection.accusedCount}\n'
              'अटैचमेंट: ${inspection.attachmentCount}\n'
              'कार्य: ${inspection.taskCount}\n'
              'Audit events: ${inspection.auditEventCount}\n\n'
              'यह Restore केवल खाली रजिस्टर में होगा। आगे बढ़ने पर डेटा इस डिवाइस में जोड़ा जाएगा।',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('रद्द करें'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Restore की पुष्टि करें'),
              ),
            ],
          ),
        );
        if (!mounted || confirmRestore != true) return;
        await PortableBackupService.instance.restore(selectedFile, password);
        if (!mounted) return;
        widget.onDataChanged();

        final reminderTasks = await _getPendingReminderTasksForRestore();
        var remindersReady = true;
        if (reminderTasks.isNotEmpty) {
          final notificationsAllowed =
              await NotificationHelper.requestNotificationPermission();
          if (notificationsAllowed) {
            for (final task in reminderTasks) {
              try {
                final scheduled = await NotificationHelper.scheduleTaskReminder(
                  taskId: task.id!,
                  taskTitle: task.title,
                  reminderAtUtc: DateTime.parse(task.reminderAtUtc!),
                );
                if (!scheduled) remindersReady = false;
              } catch (_) {
                remindersReady = false;
              }
            }
          } else {
            remindersReady = false;
          }
        }

        _snack(!remindersReady
            ? 'बैकअप Restore हो गया। कुछ कार्य रिमाइंडर फिर से सेट नहीं हो सके; Notification अनुमति और समय जाँचें।'
            : reminderTasks.isEmpty
                ? 'एन्क्रिप्टेड बैकअप Restore हो गया। कोई लंबित कार्य रिमाइंडर नहीं था।'
                : 'एन्क्रिप्टेड बैकअप Restore हो गया और कार्य रिमाइंडर फिर से सेट हो गए।');
      } else {
        final file = await PortableBackupService.instance.export(password);
        if (!mounted) return;
        await Share.shareXFiles(
          [XFile(file.path)],
          subject: 'कोर्ट पैरवी रजिस्टर – एन्क्रिप्टेड पूर्ण बैकअप',
          text: 'इस बैकअप में सक्रिय केस, अधूरे ड्राफ्ट, आरोपी, गवाह, सुनवाई इतिहास, तैयारी चेकलिस्ट और अटैचमेंट पासवर्ड से सुरक्षित हैं। पासवर्ड अलग सुरक्षित रखें।',
        );
        await _loadBackupPreferences();
      }
    } catch (error) {
      _snack('बैकअप / Restore असफल: $error');
    } finally {
      final staged = stagedRestoreFile;
      if (staged != null) {
        try {
          if (await staged.exists()) await staged.delete();
        } catch (_) {
          // Startup cleanup retries stale restore work files.
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importCsv() async {
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );
      if (!mounted || picked == null || picked.files.isEmpty ||
          picked.files.single.path == null) {
        return;
      }

      final raw = await File(picked.files.single.path!).readAsString(encoding: utf8);
      final clean = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
      final rows = const CsvToListConverter().convert(clean);

      if (rows.length < 2) {
        _snack('CSV खाली है या उसमें केस रिकॉर्ड नहीं हैं।');
        return;
      }

      final headers = rows.first
          .map((value) => value.toString().trim().toLowerCase())
          .toList();

      const requiredHeaders = [
        'thana', 'mukadma_no', 'crime_no', 'year', 'sections',
        'parties', 'court_name', 'case_stage', 'next_date',
      ];

      if (headers.toSet().length != headers.length ||
          requiredHeaders.any((name) => !headers.contains(name))) {
        _snack('यह CSV इस ऐप के बैकअप प्रारूप से मेल नहीं खाती।');
        return;
      }

      final importedCases = <CaseModel>[];
      for (int i = 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.every((value) => value.toString().trim().isEmpty)) continue;

        if (row.length < headers.length) {
          throw FormatException('CSV की पंक्ति ${i + 1} अधूरी है।');
        }

        final data = <String, dynamic>{};
        for (int j = 0; j < headers.length; j++) {
          data[headers[j]] = row[j].toString().trim();
        }

        // Never reuse database IDs from an external CSV file.
        data.remove('id');
        importedCases.add(CaseModel.fromMap(data));
      }

      if (importedCases.isEmpty) {
        _snack('CSV में कोई वैध केस रिकॉर्ड नहीं मिला।');
        return;
      }

      final count = await DatabaseHelper.instance.importCases(importedCases);

      widget.onDataChanged();
      _snack(
        '$count केस इम्पोर्ट हुए। CSV में केवल केस विवरण होते हैं; '
        'गवाह, आरोपी, सुनवाई इतिहास और अटैचमेंट शामिल नहीं होते।',
      );
    } catch (e) {
      _snack('CSV इम्पोर्ट नहीं हुआ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportPdf(String mode) async {
    setState(() => _busy = true);
    try {
      List<CaseModel> list;
      String title;
      if (mode == 'today') {
        list = await DatabaseHelper.instance.getFilteredCases(dateFrom: AppConstants.todayYmd(), dateTo: AppConstants.todayYmd());
        title = 'Today Cause List';
      } else if (mode == 'week') {
        list = await DatabaseHelper.instance.getFilteredCases(dateFrom: AppConstants.todayYmd(), dateTo: AppConstants.addDaysYmd(7));
        title = 'Next 7 Days Cause List';
      } else {
        list = await DatabaseHelper.instance.getFilteredCases(fileCategory: 'Operation Conviction');
        title = 'Operation Conviction Progress';
      }
      await DatabaseHelper.instance.recordAuditEvent(
        eventType: 'report.exported',
        entityType: 'report',
        details: {'format': 'pdf', 'mode': mode, 'case_count': list.length},
      );
      await PdfReportHelper.generateAndShareReport(title: title, cases: list);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runHealthChecks() async {
    if (_healthCheckRunning) return;
    setState(() => _healthCheckRunning = true);
    try {
      final results = await HealthCheckService.instance.runChecks();
      if (!mounted) return;
      setState(() {
        _healthCheckResults = results;
        _healthCheckedAt = DateTime.now();
      });
    } catch (_) {
      _snack('स्वास्थ्य जाँच पूरी नहीं हो सकी। ऐप दोबारा खोलकर प्रयास करें।');
    } finally {
      if (mounted) setState(() => _healthCheckRunning = false);
    }
  }

  Widget _buildHealthCheckRow(HealthCheckItem item) {
    final scheme = Theme.of(context).colorScheme;
    final Color color;
    final IconData icon;
    final String status;
    switch (item.status) {
      case HealthCheckStatus.healthy:
        color = Colors.green.shade700;
        icon = Icons.check_circle_outline;
        status = 'ठीक';
        break;
      case HealthCheckStatus.warning:
        color = Colors.orange.shade800;
        icon = Icons.warning_amber_rounded;
        status = 'चेतावनी';
        break;
      case HealthCheckStatus.problem:
        color = scheme.error;
        icon = Icons.error_outline;
        status = 'समस्या';
        break;
    }

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(item.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$status: ${item.detail}'),
          if (item.status != HealthCheckStatus.healthy)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                'क्या करें: ${item.action}',
                style: TextStyle(color: color, fontWeight: FontWeight.w500),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHealthCheckCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'रजिस्टर स्वास्थ्य जाँच (S07)',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 5),
            const Text(
              'डेटाबेस, केस लिंक, encrypted फ़ाइलें, बैकअप की उम्र और खाली जगह जाँचें। जाँच केवल पढ़ती है; डेटा अपने-आप repair या delete नहीं होता।',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _healthCheckRunning ? null : _runHealthChecks,
              icon: _healthCheckRunning
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.health_and_safety_outlined),
              label: Text(_healthCheckRunning ? 'जाँच जारी है...' : 'स्वास्थ्य जाँच चलाएँ'),
            ),
            if (_healthCheckResults != null) ...[
              const Divider(),
              Text(
                'अंतिम जाँच: ${_healthCheckedAt!.toLocal().toString().split('.').first}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              ..._healthCheckResults!.map(_buildHealthCheckRow),
            ],
          ],
        ),
      ),
    );
  }

  void _snack(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const AppUpdateCard(),
        const SizedBox(height: 10),
        _buildHealthCheckCard(),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('वन-क्लिक PDF रिपोर्ट (Cause List / Progress)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8, runSpacing: 8,
                  children: [
                    FilledButton(onPressed: _busy ? null : () => _exportPdf('today'), child: const Text('आज की कॉज़-लिस्ट PDF')),
                    OutlinedButton(onPressed: _busy ? null : () => _exportPdf('week'), child: const Text('7 दिन की सूची PDF')),
                    OutlinedButton(onPressed: _busy ? null : () => _exportPdf('op'), child: const Text('Operation Conviction PDF')),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('दैनिक सुबह का अलर्ट (Local Notification)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(context: context, initialTime: _alertTime);
                        if (!mounted) return;
                        if (t != null) setState(() => _alertTime = t);
                      },
                      child: Text('समय: ${_alertTime.format(context)}'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        final alertTime = _alertTime;
                        final alertTimeLabel = alertTime.format(context);
                        final sum = await DatabaseHelper.instance.getDashboardSummary();
                        if (!mounted) return;
                        try {
                          final scheduled = await NotificationHelper.scheduleDailyMorningReminder(
                            hour: alertTime.hour, minute: alertTime.minute,
                            todayCaseCount: sum.todayCount,
                          );
                          if (!mounted) return;
                          if (scheduled) {
                            await DatabaseHelper.instance.recordAuditEvent(
                              eventType: 'settings.updated',
                              entityType: 'setting',
                              entityId: 'daily_notification',
                              details: {
                                'hour': alertTime.hour,
                                'minute': alertTime.minute,
                              },
                            );
                          }
                          _snack(scheduled
                              ? 'सुबह $alertTimeLabel का दैनिक अलर्ट सेट हो गया।'
                              : 'नोटिफ़िकेशन अनुमति नहीं मिली। फ़ोन की Settings में अनुमति दें।');
                        } catch (e) {
                          if (mounted) _snack('अलर्ट सेट नहीं हुआ: $e');
                        }
                      },
                      child: const Text('अलर्ट सेट करें'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('पासवर्ड-सुरक्षित पूर्ण बैकअप', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 5),
                const Text(
                  'इसमें केस, सुनवाई, गवाह, आरोपी, कार्य, audit history और attachments शामिल हैं। नया बैकअप Tink Streaming AEAD से एन्क्रिप्ट होता है और उसकी key आपके पासवर्ड से सुरक्षित रहती है। पुराने encrypted backup भी Restore किए जा सकते हैं। Restore से पहले integrity जाँच और डेटा preview दिखेगा; Restore केवल खाली रजिस्टर में होगा।',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(child: Text('स्थानीय verified backup copies')),
                    DropdownButton<int>(
                      value: _backupRetentionCount,
                      items: const [1, 2, 3, 5, 10]
                          .map((count) => DropdownMenuItem<int>(
                                value: count,
                                child: Text('$count'),
                              ))
                          .toList(),
                      onChanged: _busy
                          ? null
                          : (value) async {
                              if (value == null) return;
                              try {
                                await PortableBackupService.instance
                                    .setRetentionCount(value);
                                if (mounted) {
                                  setState(() => _backupRetentionCount = value);
                                  _snack('अब $value verified backup copies रखी जाएँगी।');
                                }
                              } catch (_) {
                                _snack('Backup retention setting बदली नहीं जा सकी।');
                              }
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'स्थानीय copies: $_localBackupCount / $_backupRetentionCount',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'अंतिम सफल backup: ${_formatBackupTimestamp(_lastBackupSuccess)}',
                  style: const TextStyle(fontSize: 12),
                ),
                if (_lastBackupError != null && _lastBackupError!.isNotEmpty)
                  Text(
                    'अंतिम backup त्रुटि: ${_formatBackupTimestamp(_lastBackupError)}',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _fullBackup(false),
                  icon: const Icon(Icons.backup),
                  label: const Text('एन्क्रिप्टेड बैकअप बनाएँ व शेयर करें'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _fullBackup(true),
                  icon: const Icon(Icons.restore),
                  label: const Text('एन्क्रिप्टेड बैकअप Restore करें'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _shareExistingBackup,
                  icon: const Icon(Icons.share),
                  label: const Text('पुरानी स्थानीय backup copy शेयर करें'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('केस CSV एक्सपोर्ट / इम्पोर्ट', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text(
                  'इस CSV में केवल केस विवरण आते हैं। गवाह, आरोपी, सुनवाई इतिहास और अटैचमेंट शामिल नहीं होते। इम्पोर्ट पुराने डेटा को नहीं मिटाता।',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(onPressed: _busy ? null : _exportCsv, icon: const Icon(Icons.download), label: const Text('CSV एक्सपोर्ट व शेयर करें')),
                OutlinedButton.icon(onPressed: _busy ? null : _importCsv, icon: const Icon(Icons.upload_file), label: const Text('CSV इम्पोर्ट करें')),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
