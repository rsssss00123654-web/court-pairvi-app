import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/witness_contact.dart';

import '../database/database_helper.dart';
import '../models/pending_summons_row.dart';
import '../utils/constants.dart';
import '../utils/pending_summons_pdf.dart';
import '../ui/app_choices.dart';

class PendingSummonsScreen extends StatefulWidget {
  const PendingSummonsScreen({super.key});

  @override
  State<PendingSummonsScreen> createState() => _PendingSummonsScreenState();
}

class _PendingSummonsScreenState extends State<PendingSummonsScreen> {
  String _date = PendingSummonsRow.istDate(DateTime.now(), days: 1);
  List<PendingSummonsRow>? _rows;
  String? _station;
  bool _error = false;
  bool _busy = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load(_date);
  }

  Future<void> _load(String date) async {
    final request = ++_request;
    setState(() {
      _date = date;
      _rows = null;
      _station = null;
      _error = false;
    });
    try {
      final rows = await DatabaseHelper.instance.getPendingSummons(date);
      if (!mounted || request != _request) return;
      final stations = rows
          .map((r) => r.thana)
          .where((s) => s.isNotEmpty)
          .toSet();
      setState(() {
        _rows = rows;
        _station = stations.length == 1 ? stations.single : null;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _error = true);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) await _load(AppConstants.toYmd(picked));
  }

  Future<void> _preview() async {
    final station = _station;
    final date = _date;
    if (_busy || station == null) return;
    setState(() => _busy = true);
    try {
      // Refresh immediately before producing the PDF.
      final rows = (await DatabaseHelper.instance.getPendingSummons(date))
          .where((r) => r.thana == station)
          .toList(growable: false);
      if (!mounted || _date != date || _station != station) return;
      if (rows.isEmpty) {
        await _load(date);
        return;
      }
      final bytes = await PendingSummonsPdf.build(station, date, rows);
      if (!mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _PendingSummonsPreview(
            bytes: bytes,
            date: date,
            station: station,
            count: rows.length,
          ),
        ),
      );
      if (mounted) await _load(date);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('PDF तैयार नहीं हुई।')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewContacts() async {
    if (_busy || _station == null) return;
    final date = _date, station = _station;
    setState(() => _busy = true);
    try {
      final rows = (await DatabaseHelper.instance.getPendingSummons(date))
          .where((r) => r.thana == station && WitnessContact.mobile(r.phone) != null).toList();
      if (!mounted || _date != date || _station != station) return;
      final chosen = <int>{};
      final approved = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
        builder: (ctx, redraw) => AlertDialog(
          title: const Text('साक्षी संदेश — अधिकतम 20 चुनें'),
          content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              const Text('प्रत्येक संदेश भेजने से पहले WhatsApp या SMS में स्वयं पुष्टि करें।'),
              for (final row in rows)
                CheckboxListTile(title: Text(row.witnessName),
                  subtitle: Text('${WitnessContact.mobile(row.phone)} | ${row.crimeNo} | ${row.nextDate}'),
                  value: chosen.contains(row.witnessId),
                  onChanged: (checked) => redraw(() {
                    if (checked == true && chosen.length < 20) { chosen.add(row.witnessId); }
                    else if (checked == false) { chosen.remove(row.witnessId); }
                  })),
              if (rows.isEmpty) const Text('वैध मोबाइल नंबर वाला साक्षी नहीं मिला।'),
            ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
            FilledButton(onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx,true), child: const Text('संदेश समीक्षा')),
          ],
        )));
      if (approved == true && mounted) await _contactQueue(date,station!,chosen);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('साक्षी सूची सत्यापित नहीं हुई।')));
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _contactQueue(String date,String station,Set<int> selected) async {
    for (final id in selected) {
      if (!mounted) return;
      // Read fresh data for every individual action. Changed/removed hearings
      // disappear from the exact-date pending list.
      final rows = await DatabaseHelper.instance.getPendingSummons(date);
      if (!mounted) return;
      final row = rows.where((r) => r.witnessId == id && r.thana == station).firstOrNull;
      if (row == null || WitnessContact.mobile(row.phone) == null) continue;
      final message = WitnessContact.message(name:row.witnessName,court:row.courtName,
          crime:row.crimeNo,sections:row.sections,date:row.nextDate);
      final action = await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
        title: Text(row.witnessName),
        content: Text('${WitnessContact.mobile(row.phone)}\n$message'),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,'stop'),child:const Text('रोकें')),
          TextButton(onPressed:()=>Navigator.pop(ctx,'skip'),child:const Text('छोड़ें')),
          TextButton(onPressed:()=>Navigator.pop(ctx,'sms'),child:const Text('SMS')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,'wa'),child:const Text('WhatsApp')),
        ]));
      if (!mounted || action == null || action == 'stop') return;
      if (action == 'skip') continue;
      final uri = action == 'sms' ? WitnessContact.sms(row.phone,message) :
          WitnessContact.whatsapp(row.phone,message);
      if (uri == null || !await launchUrl(uri,mode:LaunchMode.externalApplication)) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('संदेश ऐप नहीं खुला।')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final stations =
        (rows ?? <PendingSummonsRow>[])
            .map((r) => r.thana)
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final visible = (rows ?? <PendingSummonsRow>[])
        .where((r) => r.thana == _station)
        .toList();
    final missing = rows?.where((r) => r.thana.isEmpty).length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('लंबित साक्षी समन')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          AppChoiceGroup<String>(
            id: 'summons-date',
            label: 'किस तारीख की सूची?',
            value: _date,
            options: [
              for (final entry in const {0: 'आज', 1: 'कल', 2: 'परसों'}.entries)
                AppChoiceOption(
                  value: PendingSummonsRow.istDate(
                    DateTime.now(),
                    days: entry.key,
                  ),
                  label: entry.value,
                ),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value != null) _load(value);
                  },
          ),
          OutlinedButton.icon(
            key: const ValueKey('summons-custom-date'),
            onPressed: _busy ? null : _pickDate,
            icon: const Icon(Icons.calendar_month),
            label: const Text('कोई और तारीख चुनें'),
          ),
          const SizedBox(height: 8),
          Text('नियत दिनांक: ${AppConstants.formatDisplayDate(_date)}'),
          if (_error)
            TextButton(
              onPressed: () => _load(_date),
              child: const Text('सूची उपलब्ध नहीं — पुनः प्रयास करें'),
            )
          else if (rows == null)
            const Center(child: CircularProgressIndicator())
          else ...[
            Text('कुल लंबित समन: ${rows.length}'),
            if (missing > 0)
              Text(
                '$missing साक्षियों के मुकदमे में थाना दर्ज नहीं है। रिपोर्ट से पहले थाना भरें।',
              ),
            if (stations.isNotEmpty)
              AppChoiceField<String>(
                id: 'summons-station',
                label: 'किस थाने की रिपोर्ट?',
                value: _station,
                options: stations
                    .map(
                      (station) =>
                          AppChoiceOption(value: station, label: station),
                    )
                    .toList(),
                helperText: 'रिपोर्ट में चुने थाने के साक्षी आएँगे।',
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _station = value),
              ),
            if (rows.isEmpty)
              const Text('इस तारीख पर कोई लंबित साक्षी समन नहीं है।'),
            if (_station != null) ...[
              Text('चयनित थाना: ${visible.length} साक्षी'),
              if (visible.any((r) => r.legacy))
                const Text(
                  'कुछ समन पुराने जारी रिकॉर्ड पर आधारित हैं; साझा करने से पहले स्थिति जाँचें।',
                ),
              FilledButton.icon(
                onPressed: _busy || visible.isEmpty ? null : _preview,
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('PDF जाँचकर देखें'),
              ),
              OutlinedButton.icon(onPressed: _busy || visible.isEmpty ? null : _reviewContacts,
                icon: const Icon(Icons.message_outlined), label: const Text('WhatsApp / SMS संदेश')),
              ...visible.map(
                (r) => Card(
                  child: ListTile(
                    minVerticalPadding: 14,
                    title: Text(r.witnessName),
                    subtitle: Text(
                      '${r.crimeNo} | ${r.parties}\n${r.courtName} | ${r.sections}',
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _PendingSummonsPreview extends StatefulWidget {
  final Uint8List bytes;
  final String date;
  final String station;
  final int count;
  const _PendingSummonsPreview({
    required this.bytes,
    required this.date,
    required this.station,
    required this.count,
  });

  @override
  State<_PendingSummonsPreview> createState() => _PendingSummonsPreviewState();
}

class _PendingSummonsPreviewState extends State<_PendingSummonsPreview> {
  bool _busy = false;
  String get _filename => 'pending_summons_${widget.date}.pdf';

  Future<void> _export(bool share) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('गोपनीय रिपोर्ट'),
          content: Text(
            'थाना: ${widget.station}\nकुल साक्षी: ${widget.count}\nसाक्षियों की जानकारी केवल अधिकृत थाना समूह/प्राप्तकर्ता के साथ साझा करें। बाहरी PDF कॉपी ऐप की सुरक्षा से बाहर होगी।',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('रद्द'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('पुष्टि करें'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await DatabaseHelper.instance.recordAuditEvent(
        eventType: 'report.exported',
        entityType: 'report',
        details: {
          'format': 'pending_summons_pdf',
          'witness_count': widget.count,
        },
      );
      if (share) {
        await Printing.sharePdf(bytes: widget.bytes, filename: _filename);
      } else {
        final saved = await FilePicker.platform.saveFile(
          dialogTitle: 'PDF सुरक्षित करें',
          fileName: _filename,
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          bytes: widget.bytes,
        );
        if (saved != null && mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('PDF सुरक्षित हुई।')));
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF साझा/सुरक्षित नहीं हुई।')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('समन PDF'),
      actions: [
        IconButton(
          tooltip: 'PDF सुरक्षित करें',
          icon: const Icon(Icons.save_alt),
          onPressed: _busy ? null : () => _export(false),
        ),
        IconButton(
          tooltip: 'WhatsApp / साझा करें',
          icon: const Icon(Icons.share),
          onPressed: _busy ? null : () => _export(true),
        ),
      ],
    ),
    body: PdfPreview(
      build: (_) async => widget.bytes,
      allowPrinting: false,
      allowSharing: false,
      canChangePageFormat: false,
      canChangeOrientation: false,
      canDebug: false,
    ),
  );
}
