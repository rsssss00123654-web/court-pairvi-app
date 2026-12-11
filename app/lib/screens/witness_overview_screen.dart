import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../database/database_helper.dart';
import 'witness_history_screen.dart';
import '../models/witness_overview.dart';
import '../services/witness_reminder_service.dart';
import '../utils/constants.dart';
import '../utils/notification_helper.dart';
import '../ui/app_choices.dart';

class WitnessOverviewScreen extends StatefulWidget {
  const WitnessOverviewScreen({
    super.key,
    this.initialMissingPhoneOnly = false,
  });
  final bool initialMissingPhoneOnly;

  @override
  State<WitnessOverviewScreen> createState() => _WitnessOverviewScreenState();
}

class _WitnessOverviewScreenState extends State<WitnessOverviewScreen> {
  List<WitnessOverview>? _rows;
  bool _failed = false;
  bool _busy = false;
  String _query = '';
  late bool _missingPhoneOnly;

  @override
  void initState() {
    super.initState();
    _missingPhoneOnly = widget.initialMissingPhoneOnly;
    _load();
  }

  @override
  void didUpdateWidget(covariant WitnessOverviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMissingPhoneOnly != widget.initialMissingPhoneOnly) {
      _missingPhoneOnly = widget.initialMissingPhoneOnly;
    }
  }

  Future<void> _load() async {
    try {
      final rows = await DatabaseHelper.instance.getWitnessOverview();
      if (mounted)
        setState(() {
          _rows = rows;
          _failed = false;
        });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _openWitnessHistory(WitnessOverview row) async {
    try {
      final db = DatabaseHelper.instance;
      final witnesses = await db.getWitnesses(row.caseId);
      final witness = witnesses.firstWhere((item) => item.id == row.id);
      final hearings = await db.getHearingHistory(row.caseId);
      final attachments = await db.getAttachments(row.caseId);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => WitnessHistoryScreen(
            witness: witness,
            hearings: hearings,
            attachments: attachments,
            readOnly: false,
          ),
        ),
      );
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('साक्षी का इतिहास नहीं खुल सका।')),
        );
      }
    }
  }

  Future<void> _editReminder(WitnessOverview row) async {
    if (_busy) return;
    setState(() => _busy = true);
    var date = DateTime.tryParse(row.testimonyDate) ?? DateTime.now();
    final offsets = TextEditingController(
      text: row.offsets.isEmpty ? '7,3,1' : row.offsets.join(','),
    );
    try {
      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('गवाही की याद दिलाएँ'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'गवाही की वास्तविक नियत तारीख चुनें; यह मुकदमे की सामान्य तारीख से अलग हो सकती है।',
                ),
                TextButton(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null && ctx.mounted)
                      setDlg(() => date = picked);
                  },
                  child: Text(
                    'गवाही की तारीख: ${AppConstants.formatDisplayDate(AppConstants.toYmd(date))}',
                  ),
                ),
                TextField(
                  controller: offsets,
                  keyboardType: TextInputType.text,
                  decoration: const InputDecoration(
                    labelText: 'कितने दिन पहले?',
                    helperText: 'जैसे 7,3,1 — अधिकतम 3 दिन चुनें',
                  ),
                ),
                const Text('अधिकतम 3 रिमाइंडर, 0–365 दिन, सुबह 9 बजे IST।'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('रद्द'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('बंद करें'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('सुरक्षित करें'),
              ),
            ],
          ),
        ),
      );
      if (result == null) return;
      final parsed = result
          ? WitnessOverview.parseOffsets(offsets.text.replaceAll(' ', ''))
          : <int>[];
      if (result && parsed.isEmpty)
        throw const FormatException('Reminder offset required');
      await DatabaseHelper.instance.saveWitnessReminder(
        row.id,
        AppConstants.toYmd(date),
        parsed,
      );
      final permitted =
          !result || await NotificationHelper.requestNotificationPermission();
      await WitnessReminderService.reconcile();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              permitted
                  ? 'रिमाइंडर सेटिंग सुरक्षित हुई।'
                  : 'सेटिंग सुरक्षित है; नोटिफिकेशन अनुमति नहीं मिली।',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('रिमाइंडर अपडेट नहीं हुआ।')),
        );
      }
    } finally {
      offsets.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cleanupStaleWitnessReports(Directory directory) async {
    final cutoff = DateTime.now().subtract(const Duration(hours: 24));
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File ||
          !p.basename(entity.path).startsWith('court-pairvi-witness-report-')) {
        continue;
      }
      try {
        if ((await entity.lastModified()).isBefore(cutoff)) {
          await entity.delete();
        }
      } catch (_) {
        // Cache cleanup is best-effort and must not block report sharing.
      }
    }
  }

  Future<void> _export(List<WitnessOverview> rows) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('गोपनीय साक्षी रिपोर्ट'),
        content: const Text(
          'इस CSV में साक्षियों के नाम और मुकदमे की जानकारी है। केवल अधिकृत प्राप्तकर्ता से साझा करें। बाहरी ऐप में कॉपी सुरक्षित नहीं हो सकती।',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('अधिकृत साझा करें'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    File? reportFile;
    try {
      final csv = '\uFEFF${WitnessOverview.report(rows)}';
      final directory = await getTemporaryDirectory();
      // Keep the current share file available to the receiving app. Older
      // app-private cache copies are removed on the next export.
      await _cleanupStaleWitnessReports(directory);
      reportFile = File(
        p.join(
          directory.path,
          'court-pairvi-witness-report-${DateTime.now().microsecondsSinceEpoch}.csv',
        ),
      );
      await reportFile.writeAsString(csv, encoding: utf8, flush: true);
      await Share.shareXFiles([
        XFile(reportFile.path, mimeType: 'text/csv'),
      ], subject: 'गोपनीय साक्षी CSV रिपोर्ट');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('रिपोर्ट साझा नहीं हुई।')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final visible = (rows ?? <WitnessOverview>[])
        .where(
          (row) =>
              (_missingPhoneOnly
                  ? row.activeCase && !row.archived && row.missingPhone
                  : row.state == 'pending' || row.state == 'unknown') &&
              row.matchesQuery(_query),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _missingPhoneOnly ? 'बिना मोबाइल वाले साक्षी' : 'संयुक्त साक्षी सूची',
        ),
        actions: [
          IconButton(
            tooltip: 'गोपनीय रिपोर्ट साझा करें',
            icon: const Icon(Icons.share),
            onPressed: rows == null || _failed
                ? null
                : () => _export(_missingPhoneOnly ? visible : rows),
          ),
        ],
      ),
      body: _failed
          ? Center(
              child: TextButton(
                onPressed: _load,
                child: const Text('फिर प्रयास करें'),
              ),
            )
          : rows == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Text(
                  _missingPhoneOnly
                      ? 'बिना मोबाइल: ${visible.length}'
                      : 'लंबित: ${rows.where((r) => r.state == 'pending').length} | अज्ञात: ${rows.where((r) => r.state == 'unknown').length}',
                ),
                TextField(
                  key: const ValueKey('witness-search'),
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    labelText: 'साक्षी / मुकदमा खोजें',
                  ),
                ),
                const SizedBox(height: 12),
                AppChoiceGroup<bool>(
                  id: 'witness-list-filter',
                  label: 'कौन-से साक्षी?',
                  value: _missingPhoneOnly,
                  options: const [
                    AppChoiceOption(
                      value: false,
                      label: 'गवाही बाकी है',
                      description: 'लंबित या अभी स्पष्ट नहीं',
                    ),
                    AppChoiceOption(value: true, label: 'मोबाइल दर्ज नहीं है'),
                  ],
                  onChanged: (value) {
                    if (value != null)
                      setState(() => _missingPhoneOnly = value);
                  },
                ),
                if (_missingPhoneOnly)
                  const Text(
                    'सक्रिय मुकदमों के उन साक्षियों की सूची जिनका मोबाइल खाली है।',
                  ),
                if (visible.isEmpty)
                  Text(
                    _missingPhoneOnly
                        ? 'इस खोज में बिना मोबाइल वाला कोई सक्रिय साक्षी नहीं मिला।'
                        : 'कोई मेल खाता लंबित या अज्ञात साक्षी नहीं।',
                  ),
                ...visible.map(
                  (row) => Card(
                    child: ListTile(
                      key: ValueKey('witness-${row.id}'),
                      minVerticalPadding: 16,
                      title: Text(row.name),
                      subtitle: Text(
                        '${row.caseNumber} | ${const {'pending': 'लंबित', 'unknown': 'अज्ञात', 'complete': 'पूर्ण', 'excluded': 'गणना से बाहर'}[row.state] ?? 'अज्ञात'}\nगवाही: ${row.testimonyDate.isEmpty ? 'निर्धारित नहीं' : row.testimonyDate}',
                      ),
                      onTap: () => _openWitnessHistory(row),
                      trailing: IconButton(
                        tooltip: 'गवाही की याद दिलाएँ',
                        icon: const Icon(Icons.notifications_outlined),
                        onPressed: _busy ? null : () => _editReminder(row),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
