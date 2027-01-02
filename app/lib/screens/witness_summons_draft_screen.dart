import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../models/case_model.dart';
import '../services/witness_summons_draft.dart';

class WitnessSummonsDraftScreen extends StatefulWidget {
  const WitnessSummonsDraftScreen({
    super.key, required this.caseItem, required this.witness,
  });
  final CaseModel caseItem;
  final WitnessItem witness;

  @override
  State<WitnessSummonsDraftScreen> createState() => _WitnessSummonsDraftScreenState();
}

class _WitnessSummonsDraftScreenState extends State<WitnessSummonsDraftScreen> {
  late final TextEditingController _body;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _body = TextEditingController(
      text: WitnessSummonsDraft.build(widget.caseItem, widget.witness),
    );
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _preview() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await WitnessSummonsDraft.pdf(_body.text);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('सम्मन मसौदा — PDF')),
          body: PdfPreview(
            build: (_) async => bytes,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            pdfFileName: 'witness-summons-draft.pdf',
          ),
        ),
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF नहीं बनी। पाठ जाँचकर फिर प्रयास करें।')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final missing = WitnessSummonsDraft.missing(widget.caseItem, widget.witness);
    return Scaffold(
      appBar: AppBar(title: const Text('साक्षी सम्मन मसौदा')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('केवल समीक्षा हेतु। आधिकारिक प्रारूप व जारी करने की अनुमति सक्षम अधिकारी से सुनिश्चित करें।'),
          if (missing.isNotEmpty)
            Text('मूल रिकॉर्ड में उपलब्ध नहीं: ${missing.join(" • ")}'),
          const SizedBox(height: 12),
          TextField(
            controller: _body, minLines: 10, maxLines: null, maxLength: 12000,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'सम्मन का संपादन योग्य पाठ', border: OutlineInputBorder(),
            ),
          ),
          FilledButton.icon(
            onPressed: _busy ? null : _preview,
            icon: const Icon(Icons.picture_as_pdf),
            label: const Text('PDF देखें / प्रिंट / शेयर'),
          ),
        ],
      ),
    );
  }
}
