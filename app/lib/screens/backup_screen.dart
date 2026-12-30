// The backup screen keeps user-facing Hindi messages readable; string-style lints are
// intentionally not enforced here. Async context use is guarded with mounted checks.
// ignore_for_file: prefer_interpolation_to_compose_strings

import 'dart:convert';
import '../services/register_recovery_service.dart';
import 'register_recovery_screen.dart';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../database/database_helper.dart';
import '../utils/portable_backup_service.dart';
import '../services/backup_restore_file_service.dart';
import '../services/case_spreadsheet_import.dart';
import '../services/witness_reminder_service.dart';
import '../models/officer_report_columns.dart';
import '../services/officer_table_export.dart';
import 'officer_report_column_picker.dart';
import 'case_import_review_screen.dart';
import 'package:flutter/foundation.dart';
import '../utils/full_backup.dart';
import '../utils/register_csv_codec.dart';
import '../utils/health_check_service.dart';
import '../models/case_model.dart';
import '../models/pairvi_task.dart';
import '../utils/constants.dart';
import '../utils/notification_helper.dart';
import '../utils/officer_report_pdf.dart';
import 'package:printing/printing.dart';
import '../widgets/app_update_card.dart';
import '../ui/app_actions.dart';
import '../ui/app_choices.dart';

class BackupScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  final VoidCallback? onRegisterReplaced;
  const BackupScreen({super.key, required this.onDataChanged, this.onRegisterReplaced});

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
              children: files
                  .map(
                    (file) => ListTile(
                      leading: const Icon(Icons.lock_outline),
                      title: Text(file.uri.pathSegments.last),
                      subtitle: const Text('Verified encrypted local copy'),
                      onTap: () => Navigator.pop(dialogContext, file),
                    ),
                  )
                  .toList(),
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
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/court_pairvi_register_${DateTime.now().microsecondsSinceEpoch}.csv');
      final output = file.openWrite(encoding: utf8);
      var caseCount = 0;
      try {
        output.write('\uFEFF');
        output.writeln(const ListToCsvConverter().convert([
          [...CaseModel.csvHeaders, RegisterCsvCodec.markerHeader],
        ]));
        final db = await DatabaseHelper.instance.database;
        await db.transaction((txn) async {
          var lastId = 0;
          String? lastDate;
          while (true) {
            final after = lastDate == null ? '' : ' AND (next_date > ? OR (next_date = ? AND id < ?))';
            final page = await txn.query(DatabaseHelper.tableCases,
                where: 'archived_at_utc IS NULL AND deleted_at_utc IS NULL$after',
                whereArgs: lastDate == null ? null : [lastDate, lastDate, lastId],
                orderBy: 'next_date ASC, id DESC', limit: 128);
            if (page.isEmpty) break;
            for (final row in page) {
              final item = CaseModel.fromMap(row);
              output.writeln(const ListToCsvConverter().convert([
                [...item.toCsvRow().map(RegisterCsvCodec.encode), RegisterCsvCodec.markerValue],
              ]));
              caseCount++;
            }
            await output.flush();
            lastId = page.last['id'] as int;
            lastDate = page.last['next_date'] as String;
          }
        });
        await output.flush();
      } catch (_) {
        await output.close();
        if (await file.exists()) await file.delete();
        rethrow;
      }
      await output.close();
      if (caseCount == 0) {
        await file.delete();
        _snack('कोई केस उपलब्ध नहीं है।');
        return;
      }
      await DatabaseHelper.instance.recordAuditEvent(eventType: 'export.csv',
          entityType: 'backup', details: {'case_count': caseCount, 'format': 'csv'});
      await Share.shareXFiles([
        XFile(file.path),
      ], subject: 'कोर्ट पैरवी रजिस्टर बैकअप');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportSelectedTable({required bool xlsx}) async {
    if(_busy)return;
    setState(()=>_busy=true);
    try{
      final cases=await DatabaseHelper.instance.getAllCases();
      if(!mounted)return;
      if(cases.isEmpty){_snack('कोई केस उपलब्ध नहीं है।');return;}
      final columns=await Navigator.of(context).push<Set<OfficerReportColumn>>(
        MaterialPageRoute(builder:(_)=>OfficerReportColumnPicker(selected:OfficerReportColumns.defaults)));
      if(!mounted||columns==null||columns.isEmpty)return;
      final records=await OfficerReportRecord.load(cases:cases,columns:columns,
        loadAccused:DatabaseHelper.instance.getAccused,
        loadWitnesses:(id)=>DatabaseHelper.instance.getWitnesses(id));
      final format=xlsx?'xlsx':'csv';
      final bytes=xlsx?OfficerTableExport.xlsx(records,columns):OfficerTableExport.csv(records,columns);
      final dir=await getApplicationDocumentsDirectory();
      final file=File('${dir.path}/pairvi_selected_${AppConstants.todayYmd()}.$format');
      await file.writeAsBytes(bytes,flush:true);
      await DatabaseHelper.instance.recordAuditEvent(eventType:'report.exported',entityType:'report',
        details:{'format':format,'case_count':cases.length,'columns':columns.map((c)=>c.name).toList()});
      if(!mounted)return;
      await Share.shareXFiles([XFile(file.path)],subject:'कोर्ट पैरवी रजिस्टर');
    }catch(_){
      _snack('चुनी हुई तालिका साझा नहीं हो सकी।');
    }finally{
      if(mounted)setState(()=>_busy=false);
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

  // Keep restore/export entry points stable; verification shares the bounded
  // picker and authenticated inspection, but never writes into the register.
  Future<void> _fullBackup(bool restore) => _backupOperation(restore);

  Future<void> _backupOperation(bool restore, {bool verifyOnly = false}) async {
    String password = '';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          verifyOnly ? 'बैकअप की जाँच' : restore ? 'एन्क्रिप्टेड बैकअप Restore' : 'एन्क्रिप्टेड पूर्ण बैकअप',
        ),
        content: TextField(
          obscureText: true,
          onChanged: (value) => password = value,
          decoration: const InputDecoration(
            labelText: 'पासवर्ड (कम से कम 12 अक्षर)',
            helperText:
                'Restore के लिए वही पासवर्ड डालें जो बैकअप बनाते समय रखा था।',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('जारी रखें'),
          ),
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
      if (restore || verifyOnly) {
        FilePickerResult? picked;
        try {
          // Android document providers do not consistently expose custom
          // extensions as a selectable MIME type. Open the system picker for
          // any document; authenticated content inspection validates the file.
          picked = await FilePicker.platform.pickFiles(
            type: FileType.any,
            allowMultiple: false,
            // Stream the document to app-private storage. Never materialize a
            // potentially large backup as one in-memory byte array.
            withData: false,
            withReadStream: true,
          );
        } catch (error) {
          if (mounted) {
            _snack('Android फ़ाइल चयन नहीं खुल सका: $error');
          }
          return;
        }
        if (!mounted || picked == null || picked.files.isEmpty) return;

        final selected = picked.files.single;
        // Android may return a content:// document with no filesystem path.
        // Stage it through a bounded stream, without loading all bytes in RAM.
        stagedRestoreFile = await BackupRestoreFileService(
          maxBytes: PortableBackupService.maxContainerBytes,
        ).stage(selected);
        final selectedFile = stagedRestoreFile;
        final destinationEmpty = verifyOnly || await FullBackup.isRegisterEmpty();
        if (!destinationEmpty) {
          if (!mounted) return;
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
            RegisterRecoveryScreen(onRecovered: widget.onRegisterReplaced ?? widget.onDataChanged)));
          return;
        }
        final inspection = await PortableBackupService.instance.inspect(
          selectedFile,
          password,
        );
        if (!mounted) return;
        if (verifyOnly) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('बैकअप की जाँच सफल'),
              content: Text('पासवर्ड और उपलब्ध अखंडता जाँच सफल।\n'
                'केस: ${inspection.caseCount} • डाक: ${inspection.dakCount}\n'
                'दस्तावेज: ${inspection.attachmentCount} • GD: ${inspection.gdReportCount}\n\n'
                'जीवित रजिस्टर नहीं बदला गया। पूरा restore परीक्षण नहीं हुआ है।'),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx),
                child: const Text('ठीक है'))],
            ),
          );
          return;
        }
        final confirmRestore = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('बैकअप सत्यापित हो गया'),
            content: Text(
              'केस: ${inspection.caseCount}\n'
              'सुनवाई: ${inspection.hearingCount}\n'
              'गवाह: ${inspection.witnessCount}\n'
              'अभियुक्त: ${inspection.accusedCount}\n'
              'अटैचमेंट (कुल): ${inspection.attachmentCount}\n'
              'डाक: ${inspection.dakCount}\n'
              'डाक दस्तावेज: ${inspection.dakAttachmentCount}\n'
              'डाक ड्राफ्ट: ${inspection.dakDraftCount}\n'
              'ड्राफ्ट के मूल दस्तावेज: ${inspection.dakSourceCount}\n'
              'GD रिपोर्ट: ${inspection.gdReportCount}\n'
              'GD स्रोत सूचनाएँ: ${inspection.gdItemCount}\n'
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
        await RegisterRecoveryService.restore(selectedFile, password);
        if (widget.onRegisterReplaced != null) {
          widget.onRegisterReplaced!();
          return;
        }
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

        _snack(
          !remindersReady
              ? 'बैकअप Restore हो गया। कुछ कार्य रिमाइंडर फिर से सेट नहीं हो सके; Notification अनुमति और समय जाँचें।'
              : reminderTasks.isEmpty
              ? 'एन्क्रिप्टेड बैकअप Restore हो गया। कोई लंबित कार्य रिमाइंडर नहीं था।'
              : 'एन्क्रिप्टेड बैकअप Restore हो गया और कार्य रिमाइंडर फिर से सेट हो गए।',
        );
      } else {
        final file = await PortableBackupService.instance.export(password);
        if (!mounted) return;
        _snack('बैकअप बन गया और अखंडता जाँची गई। पूर्ण restore परीक्षण नहीं हुआ।');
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
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'xls', 'xlsx', 'docx'],
        allowMultiple: false,
      );
      if (!mounted || picked == null || picked.files.isEmpty ||
          picked.files.single.path == null) return;
      final selected = picked.files.single;
      final file = File(selected.path!);
      if (await file.length() > CaseSpreadsheetImport.maxBytes) {
        _snack('अधिकतम 8 MB की फ़ाइल चुनें।');
        return;
      }
      final bytes = await file.readAsBytes();
      final extension = selected.extension?.toLowerCase() ?? '';
      final preview = await compute(_decodeCaseSpreadsheet,
          (bytes: bytes, extension: extension));
      if (!mounted) return;

      final existing = await DatabaseHelper.instance.spreadsheetImportExistingCases();
      if (!mounted) return;
      final reviewed = await Navigator.of(context).push<List<CaseImportRow>>(
        MaterialPageRoute(builder: (_) => CaseImportReviewScreen(
          preview: preview, existing: existing)),
      );
      if (!mounted || reviewed == null || reviewed.isEmpty) return;
      final result = await DatabaseHelper.instance.importReviewedSpreadsheet(
        reviewed, source: extension,
      );
      if (!mounted) return;
      widget.onDataChanged();
      try { await WitnessReminderService.reconcile(); } catch (_) { /* Existing explicit schedules retry on app refresh. */ }
      if(!mounted)return;
      _snack('${result.inserted} नए, ${result.updated} अपडेट, '
          '${result.unchanged} अपरिवर्तित। ${result.witnesses} गवाह, '
          '${result.accused} अभियुक्त, ${result.drafts} ड्राफ्ट जुड़े।');
      if (result.issues.isNotEmpty) {
        await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('Import में समीक्षा आवश्यक'),
          content: SizedBox(width: double.maxFinite, child: ListView(
            shrinkWrap: true,
            children: result.issues.map((s) => ListTile(title: Text(s))).toList(),
          )),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ठीक'))],
        ));
      }
    } on FormatException catch(e) {
      _snack('Import: ${e.message}');
    } catch (_) {
      _snack('फ़ाइल से मुकदमे नहीं जुड़े। CSV UTF-8 या वैध XLS/XLSX/DOCX जाँचें; पुराना डेटा सुरक्षित है।');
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
        list = await DatabaseHelper.instance.getFilteredCases(
          dateFrom: AppConstants.todayYmd(),
          dateTo: AppConstants.todayYmd(),
          hearingReviewOnly: true,
        );
        title = 'आज की पेशी';
      } else if (mode == 'week') {
        list = await DatabaseHelper.instance.getFilteredCases(
          dateFrom: AppConstants.todayYmd(),
          dateTo: AppConstants.addDaysYmd(7),
          hearingReviewOnly: true,
        );
        title = 'अगले 7 दिन की पेशी';
      } else {
        list = await DatabaseHelper.instance.getFilteredCases(
          fileCategory: 'Operation Conviction',
        );
        title = 'Operation Conviction प्रगति';
      }
      if(!mounted)return;
      if(list.isEmpty){_snack('कोई केस उपलब्ध नहीं है।');return;}
      final columns=await Navigator.of(context).push<Set<OfficerReportColumn>>(
        MaterialPageRoute(builder:(_)=>OfficerReportColumnPicker(
          selected:const {
            OfficerReportColumn.serial,OfficerReportColumn.courtName,
            OfficerReportColumn.caseNo,OfficerReportColumn.crimeNo,
            OfficerReportColumn.sections,OfficerReportColumn.parties,
            OfficerReportColumn.stage,OfficerReportColumn.nextDate,
            OfficerReportColumn.remarks,
          })));
      if(!mounted||columns==null||columns.isEmpty)return;
      final records=await OfficerReportRecord.load(cases:list,columns:columns,
        loadAccused:DatabaseHelper.instance.getAccused,
        loadWitnesses:(id)=>DatabaseHelper.instance.getWitnesses(id));
      final bytes=await OfficerReportPdf.build(records:records,columns:columns,
        reportDate:AppConstants.formatDisplayDate(AppConstants.todayYmd()),title:title);
      if(!mounted)return;
      await DatabaseHelper.instance.recordAuditEvent(
        eventType:'report.exported',entityType:'report',
        details:{'format':'pdf','mode':mode,'case_count':list.length,
          'columns':columns.map((c)=>c.name).toList()},
      );
      if(!mounted)return;
      await Printing.sharePdf(bytes:bytes,filename:'pairvi_${mode}_${AppConstants.todayYmd()}.pdf');
    } catch(_) {
      _snack('PDF रिपोर्ट तैयार नहीं हुई।');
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
              style: TextStyle(fontSize: 14),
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
              label: Text(
                _healthCheckRunning
                    ? 'जाँच जारी है...'
                    : 'स्वास्थ्य जाँच चलाएँ',
              ),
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
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(canPop: !_busy, child: ListView(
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
                const Text(
                  'सूची की PDF बनाएँ',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _busy ? null : () => _exportPdf('today'),
                      child: const Text('आज की पेशी की PDF'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _exportPdf('week'),
                      child: const Text('7 दिन की सूची PDF'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _exportPdf('op'),
                      child: const Text('Operation Conviction PDF'),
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
                const Text(
                  'सुबह का रिमाइंडर',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: context,
                          initialTime: _alertTime,
                        );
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
                        final sum = await DatabaseHelper.instance
                            .getDashboardSummary();
                        if (!mounted) return;
                        try {
                          final scheduled =
                              await NotificationHelper.scheduleDailyMorningReminder(
                                hour: alertTime.hour,
                                minute: alertTime.minute,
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
                          _snack(
                            scheduled
                                ? 'सुबह $alertTimeLabel का दैनिक अलर्ट सेट हो गया।'
                                : 'नोटिफ़िकेशन अनुमति नहीं मिली। फ़ोन की Settings में अनुमति दें।',
                          );
                        } catch (e) {
                          if (mounted) _snack('अलर्ट सेट नहीं हुआ: $e');
                        }
                      },
                      child: const Text('रिमाइंडर चालू करें'),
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
                const Text(
                  'पूरे रजिस्टर का सुरक्षित बैकअप',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 5),
                const Text(
                  'मुकदमे, कार्यवाही, साक्षी, अभियुक्त, कार्य और दस्तावेजों की पूरी प्रति। इसे खोलने के लिए आपका बैकअप पासवर्ड जरूरी है। वापस लाने से पहले जानकारी जाँची और दिखाई जाएगी। डेटा केवल खाली रजिस्टर में वापस आएगा।',
                  style: TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                AppChoiceGroup<int>(
                  id: 'backup.retention',
                  label: 'फोन में कितनी बैकअप प्रतियाँ रखें?',
                  helperText:
                      'यह आगे बनाए जाने वाले स्थानीय बैकअप पर लागू होगा',
                  value: _backupRetentionCount,
                  options: [
                    for (final count in const [1, 2, 3, 5, 10])
                      AppChoiceOption(
                        value: count,
                        label: '$count प्रति${count == 1 ? "" : "याँ"}',
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) async {
                          if (value == null) return;
                          setState(() => _busy = true);
                          try {
                            await PortableBackupService.instance
                                .setRetentionCount(value);
                            if (mounted) {
                              setState(() => _backupRetentionCount = value);
                              _snack('अब $value बैकअप प्रतियाँ रखी जाएँगी।');
                            }
                          } catch (_) {
                            _snack('बैकअप की संख्या सुरक्षित नहीं हो सकी।');
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
                const SizedBox(height: 4),
                Text(
                  'फोन में रखी प्रतियाँ: $_localBackupCount / $_backupRetentionCount',
                  style: const TextStyle(fontSize: 14),
                ),
                Text(
                  'अंतिम सफल बैकअप: ${_formatBackupTimestamp(_lastBackupSuccess)}',
                  style: const TextStyle(fontSize: 14),
                ),
                if (_lastBackupError != null && _lastBackupError!.isNotEmpty)
                  Text(
                    'बैकअप में अंतिम समस्या: ${_formatBackupTimestamp(_lastBackupError)}',
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _fullBackup(false),
                  icon: const Icon(Icons.backup),
                  key: const ValueKey('backup.create'),
                  label: Text(AppActionRegistry.label('backup.create')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _fullBackup(true),
                  icon: const Icon(Icons.restore),
                  key: const ValueKey('backup.restore'),
                  label: Text(AppActionRegistry.label('backup.restore')),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('backup.verify'),
                  onPressed: _busy ? null : () => _backupOperation(false, verifyOnly: true),
                  icon: const Icon(Icons.verified_outlined),
                  label: const Text('बैकअप की जाँच करें (Restore नहीं)'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _shareExistingBackup,
                  icon: const Icon(Icons.share),
                  key: const ValueKey('backup.share_existing'),
                  label: const Text('पहले से बना बैकअप साझा करें'),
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
                const Text(
                  'मुकदमों की तालिका (CSV / Excel / Word)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                const Text(
                  'CSV, XLS, XLSX या DOCX से मुकदमे जोड़ें। हिंदी और अंग्रेज़ी कॉलम पहचाने जाते हैं। पहले जानकारी जाँचें। गवाह और अभियुक्त की पहचान की समीक्षा करें। बाकी जानकारी टिप्पणी में सुरक्षित रहेगी। पुराना डेटा नहीं मिटेगा।',
                  style: TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _exportCsv,
                  icon: const Icon(Icons.download),
                  label: const Text('मूल Case CSV साझा करें'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _exportSelectedTable(xlsx: false),
                  icon: const Icon(Icons.table_chart_outlined),
                  label: const Text('चुने हुए कॉलम — CSV'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _exportSelectedTable(xlsx: true),
                  icon: const Icon(Icons.table_view),
                  label: const Text('चुने हुए कॉलम — Excel'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importCsv,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('CSV / Excel / Word से मुकदमे जोड़ें'),
                ),
              ],
            ),
          ),
        ),
      ],
    ));
  }
}

CaseImportPreview _decodeCaseSpreadsheet(({List<int> bytes, String extension}) input) =>
    CaseSpreadsheetImport.decode(input.bytes, input.extension);
