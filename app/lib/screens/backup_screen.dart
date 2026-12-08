import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../utils/constants.dart';
import '../utils/notification_helper.dart';
import '../utils/pdf_report_helper.dart';

class BackupScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  const BackupScreen({super.key, required this.onDataChanged});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  TimeOfDay _alertTime = const TimeOfDay(hour: 8, minute: 0);

  Future<void> _exportCsv() async {
    setState(() => _busy = true);
    try {
      final cases = await DatabaseHelper.instance.getAllCases();
      if (cases.isEmpty) { _snack('कोई केस उपलब्ध नहीं है।'); return; }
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


  Future<void> _exportFullBackup() async {
    setState(() => _busy = true);
    try {
      final tables = await DatabaseHelper.instance.exportBackupTables();
      final archive = Archive();
      final attachmentRows = tables['attachments']!;
      for (var i = 0; i < attachmentRows.length; i++) {
        final row = attachmentRows[i];
        final sourcePath = (row['file_path'] ?? '').toString();
        final source = File(sourcePath);
        if (sourcePath.isEmpty || !await source.exists()) {
          throw Exception('अटैचमेंट "' + (row['file_name'] ?? '').toString() + '" फ़ोन में नहीं मिली। पूरा बैकअप बनाने के लिए पहले इसे ठीक करें।');
        }
        final originalName = p.basename((row['file_name'] ?? 'file').toString());
        final safeName = originalName.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
        final archivePath = 'attachments/' + i.toString() + '_' + (safeName.isEmpty ? 'file' : safeName);
        final bytes = await source.readAsBytes();
        archive.addFile(ArchiveFile(archivePath, bytes.length, bytes));
        row['file_path'] = archivePath;
      }

      final manifest = {
        'format': 'court-pairvi-full-backup',
        'formatVersion': 1,
        'databaseVersion': 5,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'caseCount': tables['cases']!.length,
        'attachmentCount': attachmentRows.length,
      };
      final manifestBytes = utf8.encode(jsonEncode(manifest));
      final dataBytes = utf8.encode(jsonEncode(tables));
      archive.addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));
      archive.addFile(ArchiveFile('data.json', dataBytes.length, dataBytes));

      final encoded = ZipEncoder().encode(archive);
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final file = File(p.join(dir.path, 'court_pairvi_full_backup_' + stamp + '.zip'));
      await file.writeAsBytes(encoded, flush: true);
      if (!mounted) return;
      await Share.shareXFiles(
        [XFile(file.path)],
        subject: 'कोर्ट पैरवी रजिस्टर – पूरा बैकअप',
        text: 'इस ZIP में केस, आरोपी, गवाह, सुनवाई इतिहास और सभी अटैचमेंट शामिल हैं। इसे सुरक्षित रखें।',
      );
    } catch (e) {
      _snack('पूरा बैकअप नहीं बन सका: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreFullBackup() async {
    setState(() => _busy = true);
    final copiedFiles = <String>[];
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (!mounted || picked == null || picked.files.isEmpty ||
          picked.files.single.path == null) return;

      final input = await File(picked.files.single.path!).readAsBytes();
      if (input.length > 512 * 1024 * 1024) {
        throw Exception('बैकअप ZIP 512 MB से बड़ा है।');
      }
      final decoded = ZipDecoder().decodeBytes(input, verify: true);
      if (decoded.files.length > 10002) throw Exception('ZIP में बहुत अधिक फ़ाइलें हैं।');

      final entries = <String, List<int>>{};
      var totalSize = 0;
      for (final entry in decoded.files) {
        if (!entry.isFile) continue;
        final name = entry.name;
        if (name.startsWith('/') || name.contains(String.fromCharCode(92)) ||
            name.split('/').any((part) => part == '..') ||
            !(name == 'manifest.json' || name == 'data.json' ||
              RegExp(r'^attachments/[A-Za-z0-9_. -]+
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
      await PdfReportHelper.generateAndShareReport(title: title, cases: list);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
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
                const Text('पूरा बैकअप / Restore (ZIP)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 5),
                const Text(
                  'इसमें केस, आरोपी, गवाह, सुनवाई इतिहास और सभी फोटो/PDF शामिल हैं। Restore से पहले ZIP की जाँच और आपकी पुष्टि ली जाएगी। Restore वर्तमान डेटा को बदलता है।',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _exportFullBackup,
                  icon: const Icon(Icons.backup),
                  label: const Text('पूरा ZIP बैकअप बनाएँ व शेयर करें'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _restoreFullBackup,
                  icon: const Icon(Icons.restore),
                  label: const Text('ZIP बैकअप Restore करें'),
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
).hasMatch(name))) {
          throw Exception('ZIP में असुरक्षित या अनजान फ़ाइल पथ मिला।');
        }
        if (entries.containsKey(name)) throw Exception('ZIP में एक ही नाम की फ़ाइल दो बार है।');
        totalSize += entry.size;
        if (totalSize > 512 * 1024 * 1024) throw Exception('ZIP का खुला हुआ आकार बहुत बड़ा है।');
        final bytes = entry.content;
        if (bytes is! List<int>) throw Exception('ZIP की फ़ाइल पढ़ी नहीं जा सकी।');
        entries[name] = bytes;
      }

      final manifestBytes = entries['manifest.json'];
      final dataBytes = entries['data.json'];
      if (manifestBytes == null || dataBytes == null) {
        throw Exception('यह पूरा कोर्ट पैरवी बैकअप ZIP नहीं है।');
      }
      final manifest = jsonDecode(utf8.decode(manifestBytes));
      final decodedData = jsonDecode(utf8.decode(dataBytes));
      if (manifest is! Map || decodedData is! Map ||
          manifest['format'] != 'court-pairvi-full-backup' ||
          manifest['formatVersion'] != 1 ||
          manifest['databaseVersion'] != 5) {
        throw Exception('बैकअप का प्रारूप या डेटाबेस संस्करण इस ऐप से मेल नहीं खाता।');
      }

      final data = Map<String, dynamic>.from(decodedData);
      const requiredTables = ['cases', 'accused', 'witnesses', 'hearing_history', 'attachments'];
      for (final table in requiredTables) {
        if (data[table] is! List) throw Exception('बैकअप में $table डेटा अधूरा है।');
      }
      List<Map<String, dynamic>> tableRows(String name) =>
          (data[name] as List).map((row) {
            if (row is! Map) throw FormatException('$name का रिकॉर्ड अमान्य है।');
            return Map<String, dynamic>.from(row);
          }).toList();

      final cases = tableRows('cases');
      final caseIds = <int>{};
      for (final row in cases) {
        if (row['id'] is! int || !caseIds.add(row['id'] as int)) {
          throw Exception('बैकअप में केस ID अमान्य या दोहराई गई है।');
        }
      }
      for (final table in ['accused', 'witnesses', 'hearing_history', 'attachments']) {
        for (final row in tableRows(table)) {
          if (row['case_id'] is! int || !caseIds.contains(row['case_id'])) {
            throw Exception('बैकअप में $table का केस लिंक अमान्य है।');
          }
        }
      }

      final attachmentRows = tableRows('attachments');
      for (final row in attachmentRows) {
        final archivePath = (row['file_path'] ?? '').toString();
        if (!archivePath.startsWith('attachments/') || !entries.containsKey(archivePath)) {
          throw Exception('बैकअप में एक या अधिक अटैचमेंट फ़ाइलें गायब हैं।');
        }
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('पूरा बैकअप Restore करें?'),
          content: Text(
            'इस बैकअप में ' + cases.length.toString() + ' केस और ' +
            attachmentRows.length.toString() + ' अटैचमेंट हैं।\n\n'
            'Restore करने पर फ़ोन में मौजूद वर्तमान केस, आरोपी, गवाह, सुनवाई इतिहास और अटैचमेंट बदल जाएँगे। '
            'पहले वर्तमान डेटा का अलग बैकअप बना लें।',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द करें')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Restore करें'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;

      final appDir = await getApplicationDocumentsDirectory();
      final attachmentDir = Directory(p.join(appDir.path, 'attachments'));
      await attachmentDir.create(recursive: true);
      final restoredPaths = <String, String>{};
      for (var i = 0; i < attachmentRows.length; i++) {
        final row = attachmentRows[i];
        final archivePath = (row['file_path'] ?? '').toString();
        final extension = p.extension((row['file_name'] ?? '').toString())
            .replaceAll(RegExp(r'[^A-Za-z0-9.]'), '');
        final destination = File(p.join(
          attachmentDir.path,
          'restore_' + DateTime.now().microsecondsSinceEpoch.toString() + '_' + i.toString() + extension,
        ));
        await destination.writeAsBytes(entries[archivePath]!, flush: true);
        copiedFiles.add(destination.path);
        restoredPaths[archivePath] = destination.path;
      }

      final oldPaths = await DatabaseHelper.instance.getAllAttachmentPaths();
      await DatabaseHelper.instance.restoreBackupTables(data, restoredPaths);
      for (final oldPath in oldPaths) {
        if (oldPath.isEmpty || copiedFiles.contains(oldPath)) continue;
        try {
          final oldFile = File(oldPath);
          if (await oldFile.exists()) await oldFile.delete();
        } catch (_) {
          // The database has been restored; stale-file cleanup is best effort.
        }
      }
      copiedFiles.clear();
      widget.onDataChanged();
      _snack('पूरा बैकअप Restore हो गया: ' + cases.length.toString() +
          ' केस और ' + attachmentRows.length.toString() + ' अटैचमेंट।');
    } catch (e) {
      for (final path in copiedFiles) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      _snack('Restore नहीं हुआ; मौजूदा रिकॉर्ड सुरक्षित रखे गए। कारण: $e');
    } finally {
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
      await PdfReportHelper.generateAndShareReport(title: title, cases: list);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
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
