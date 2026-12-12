import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/person_details.dart';
import '../services/pairvi_ai.dart';
import '../ui/app_actions.dart';
import '../ui/app_choices.dart';
import '../utils/pdf_ocr_document.dart';
import 'ocr_photo_review.dart';

/// A reviewed subset, retaining the full proposal for case-identity checks.
class PairviAiSelection {
  const PairviAiSelection(this.original, this.selected, {required this.cloud});
  final PairviAiCase original, selected;
  final bool cloud;
}

class PairviAiScreenResult {
  const PairviAiScreenResult(this.plan, {this.selection});
  final PairviAiPlan plan;
  final PairviAiSelection? selection;
}

class PairviAiSettingsScreen extends StatefulWidget {
  const PairviAiSettingsScreen({super.key});

  @override
  State<PairviAiSettingsScreen> createState() => _PairviAiSettingsScreenState();
}

class _PairviAiSettingsScreenState extends State<PairviAiSettingsScreen> {
  final _key = TextEditingController();
  bool _busy = true, _saved = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      _saved = await PairviAiSettings.readKey() != null;
    } catch (_) {
      _status = 'सुरक्षित स्टोरेज उपलब्ध नहीं है।';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _operation(String operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      switch (operation) {
        case 'save':
          await PairviAiSettings.saveKey(_key.text);
          _key.clear();
          _saved = true;
          _status = 'Gemini Key फोन में सुरक्षित है।';
          break;
        case 'test':
          final key = await PairviAiSettings.readKey();
          if (key == null)
            throw const PairviAiException('पहले Key सुरक्षित करें।');
          await PairviAiClient.testConnection(key);
          _status = 'Gemini से कनेक्शन और JSON परीक्षण सफल हुआ।';
          break;
        case 'remove':
          await PairviAiSettings.removeKey();
          _key.clear();
          _saved = false;
          _status = 'Gemini Key हटा दी गई।';
          break;
      }
    } on PairviAiException catch (e) {
      _status = e.message;
    } catch (_) {
      _status = 'सेटिंग या कनेक्शन पूरा नहीं हो सका।';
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
    appBar: AppBar(title: const Text('Pairvi AI सेटिंग्स')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Gemini Developer API · gemini-3.8-flash'),
        const SizedBox(height: 8),
        const Text(
          'अपनी निजी Free Tier Key इस्तेमाल करें। मुफ्त project पर billing सक्षम न करें। ऐप भुगतान स्तर की पुष्टि नहीं कर सकता। Key फोन में सुरक्षित होती है, लेकिन compromised device से पूरी तरह चोरी-रोधी नहीं है।',
        ),
        const SizedBox(height: 12),
        Text(_saved ? 'API Key सुरक्षित है।' : 'API Key दर्ज करें।'),
        TextField(
          controller: _key,
          enabled: !_busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 128,
          decoration: const InputDecoration(labelText: 'Gemini API Key'),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _operation('save'),
          child: const Text('Key सुरक्षित करें'),
        ),
        OutlinedButton(
          onPressed: _busy || !_saved ? null : () => _operation('test'),
          child: const Text('कनेक्शन जाँचें (काल्पनिक उदाहरण)'),
        ),
        OutlinedButton(
          onPressed: _busy || !_saved ? null : () => _operation('remove'),
          child: const Text('Key हटाएँ'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_status.isNotEmpty)
          Padding(padding: const EdgeInsets.all(8), child: Text(_status)),
        const Text(
          'Free Gemini पर व्यक्तिगत या गोपनीय न्यायालय रिकॉर्ड न भेजें। केवल काल्पनिक / पूरी तरह पहचान-रहित दस्तावेज। स्थानीय सीमा 10 अनुरोध/UTC दिन है, जिसमें परीक्षण भी शामिल है।',
        ),
      ],
    ),
  );
}

class _AiDocument {
  const _AiDocument(this.bytes, this.mime, this.pages);
  final Uint8List bytes;
  final String mime;
  final int pages;
}

/// Shared command workspace. It never reads the database or uploads current
/// form contents. Only the explicitly entered text and selected file are sent.
class PairviAiScreen extends StatefulWidget {
  const PairviAiScreen({
    super.key,
    this.caseOnly = false,
    this.onOpenCase,
    this.allowedFields,
    this.personKind,
    this.initialInstruction = '',
    this.form = PairviAiForm.caseDraft,
    this.eventKind,
  });
  final bool caseOnly;
  final Future<bool> Function(PairviAiSelection selection)? onOpenCase;
  final Set<String>? allowedFields;
  final String? personKind;
  final String initialInstruction;
  final PairviAiForm form;
  final String? eventKind;

  @override
  State<PairviAiScreen> createState() => _PairviAiScreenState();
}

class _PairviAiScreenState extends State<PairviAiScreen> {
  static const _voice = MethodChannel('court_pairvi/voice');
  late final TextEditingController _instruction;
  _AiDocument? _document;
  PairviAiPlan? _plan;
  final _opened = <int>{};
  bool _busy = false, _listening = false, _cloud = false;
  int _voiceGeneration = 0;
  String _message = '', _language = 'hi-IN';

  @override
  void initState() {
    super.initState();
    _instruction = TextEditingController(text: widget.initialInstruction);
  }

  @override
  void dispose() {
    if (_listening)
      unawaited(_voice.invokeMethod<void>('cancel').catchError((Object _) {}));
    _instruction.dispose();
    super.dispose();
  }

  void _invalidate() {
    _plan = null;
    _opened.clear();
    _message = '';
  }

  Future<void> _dictate() async {
    if (_busy || _listening) return;
    final generation = ++_voiceGeneration;
    setState(() => _listening = true);
    try {
      final text = await _voice.invokeMethod<String>('listen', {
        'language': _language,
      });
      if (!mounted ||
          generation != _voiceGeneration ||
          text == null ||
          text.trim().isEmpty)
        return;
      final next = [
        _instruction.text.trim(),
        text.trim(),
      ].where((v) => v.isNotEmpty).join('\n');
      if (next.length > PairviAiClient.maxInstructionChars) {
        throw const PairviAiException('निर्देश बहुत लंबा है।');
      }
      setState(() {
        _instruction.text = next;
        _invalidate();
      });
    } on PairviAiException catch (e) {
      if (mounted && generation == _voiceGeneration)
        setState(() => _message = e.message);
    } catch (_) {
      if (mounted && generation == _voiceGeneration)
        setState(
          () => _message = 'फोन में स्थानीय speech recognition या भाषा उपलब्ध नहीं है, अथवा माइक्रोफोन अनुमति नहीं मिली। टेक्स्ट लिखें।',
        );
    } finally {
      if (mounted && generation == _voiceGeneration)
        setState(() => _listening = false);
    }
  }

  Future<void> _stopDictation() async {
    if (_busy || !_listening) return;
    // Ignore a late transcription even if the platform delivers it after Stop.
    _voiceGeneration++;
    setState(() => _busy = true);
    try {
      await _voice
          .invokeMethod<void>('cancel')
          .timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _listening = false);
    } catch (_) {
      if (mounted)
        setState(
          () => _message = 'आवाज़ रोकने की पुष्टि नहीं मिली। फिर रोकें या स्क्रीन से बाहर जाएँ।',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _personFieldLabel(String key) =>
      PersonDetails.labels[key] ??
      const {
        'phone': 'मोबाइल',
        'pno': 'PNO',
        'role': 'साक्षी की भूमिका',
      }[key] ??
      key;

  Future<void> _choosePhoto(ImageSource source) async {
    if (_busy || _listening) return;
    setState(() => _busy = true);
    try {
      final photo = await ImagePicker().pickImage(
        source: source,
        maxWidth: 3200,
        maxHeight: 3200,
        imageQuality: 95,
      );
      if (!mounted || photo == null) return;
      if (await photo.length() > 20000000)
        throw const PairviAiException('फोटो 20 MB से बड़ी है।');
      final bytes = await photo.readAsBytes();
      if (!mounted) return;
      final cropped = await reviewOcrPhoto(context, bytes);
      if (!mounted || cropped == null) return;
      if (cropped.length > PairviAiClient.maxFileBytes) {
        throw const PairviAiException(
          'चुना भाग 7 MB से बड़ा है। छोटा crop चुनें।',
        );
      }
      // reviewOcrPhoto re-encodes selected pixels as PNG; no original EXIF.
      setState(() {
        _document = _AiDocument(cropped, 'image/png', 1);
        _invalidate();
      });
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) setState(() => _message = 'फोटो नहीं पढ़ी जा सकी।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choosePdf() async {
    if (_busy || _listening) return;
    setState(() => _busy = true);
    PdfDocument? pdf;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        withData: false,
      );
      final path = picked?.files.single.path;
      if (!mounted || path == null) return;
      final file = File(path);
      final length = await file.length();
      if (length < 5 || length > PairviAiClient.maxFileBytes) {
        throw const PairviAiException('AI PDF 7 MB तक होनी चाहिए।');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length < 5 ||
          bytes.length > PairviAiClient.maxFileBytes ||
          String.fromCharCodes(bytes.take(5)) != '%PDF-') {
        throw const PairviAiException('मान्य PDF चुनें।');
      }
      await pdfrxFlutterInitialize();
      pdf = await PdfDocument.openData(bytes);
      if (pdf.isEncrypted || pdf.pages.isEmpty || pdf.pages.length > 20) {
        throw const PairviAiException(
          'बिना पासवर्ड वाली 1–20 पृष्ठ की PDF चुनें।',
        );
      }
      if (mounted)
        setState(() {
          _document = _AiDocument(bytes, 'application/pdf', pdf!.pages.length);
          _invalidate();
        });
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted)
        setState(() => _message = 'PDF नहीं खुली या पासवर्ड सुरक्षित है।');
    } finally {
      await pdf?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview(int page) async {
    final doc = _document;
    if (doc == null || page < 1 || page > doc.pages) return;
    Uint8List? bytes;
    PdfDocument? pdf;
    try {
      if (doc.mime == 'application/pdf') {
        pdf = await PdfDocument.openData(doc.bytes);
        bytes = await PdfOcrDocument.renderPage(
          pdf.pages[page - 1],
          maxSide: 1800,
        );
      } else {
        bytes = doc.bytes;
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('मूल पृष्ठ $page'),
          content: SizedBox(
            width: 600,
            height: 420,
            child: InteractiveViewer(maxScale: 6, child: Image.memory(bytes!)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('बंद करें'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _message = 'स्रोत पृष्ठ नहीं खुला।');
    } finally {
      await pdf?.dispose();
    }
  }

  Future<bool> _consent() async {
    var checked = false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
              title: const Text('Gemini को भेजने की अनुमति'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'चुना निर्देश और दस्तावेज सीधे Google के सर्वर पर जाएँगे। Free API पर इनका उपयोग सेवा सुधार में हो सकता है। कोई स्थानीय केस डेटाबेस स्वतः नहीं भेजा जाएगा।',
                    ),
                    if (_document?.mime == 'application/pdf')
                      const Text(
                        'पूरी PDF (छिपे हुए टेक्स्ट, मेटाडेटा और annotations सहित) भेजी जाएगी। केवल पूरी तरह पहचान-रहित PDF चुनें।',
                      ),
                    CheckboxListTile(
                      value: checked,
                      onChanged: (v) => update(() => checked = v == true),
                      title: const Text(
                        'मैं पुष्टि करता हूँ कि यह काल्पनिक/गैर-संवेदनशील या पूरी तरह पहचान-रहित सामग्री है और मेरे पास इसे भेजने की अनुमति है।',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('रद्द'),
                ),
                FilledButton(
                  onPressed: checked ? () => Navigator.pop(ctx, true) : null,
                  child: const Text('भेजें'),
                ),
              ],
            ),
          ),
        ) ==
        true;
  }

  Future<void> _send({required bool cloud}) async {
    if (_busy || _listening) return;
    final instruction = _instruction.text.trim();
    if (instruction.isEmpty && _document == null) {
      setState(() => _message = 'निर्देश लिखें, बोलें या दस्तावेज चुनें।');
      return;
    }
    if (!cloud && _document != null) {
      setState(
        () => _message = 'स्थानीय निर्देश में फोटो/PDF नहीं पढ़े जाते। Cloud Vision या Gemini चुनें।',
      );
      return;
    }
    setState(() {
      _busy = true;
      _invalidate();
    });
    try {
      PairviAiPlan? plan;
      if (cloud) {
        final key = await PairviAiSettings.readKey();
        if (key == null)
          throw const PairviAiException(
            'सेटिंग्स में पहले Gemini Key सुरक्षित करें।',
          );
        if (!mounted || !await _consent()) return;
        if (!mounted) return;
        final doc = _document;
        plan = await PairviAiClient.propose(
          apiKey: key,
          instruction: instruction,
          file: doc?.bytes,
          mimeType: doc?.mime,
          caseOnly: widget.caseOnly,
          documentPages: doc?.pages ?? 0,
          form: widget.form,
          eventKind: widget.eventKind,
        );
      } else {
        plan = PairviLocalCommands.interpret(
          instruction,
          caseOnly: widget.caseOnly,
          form: widget.form,
          eventKind: widget.eventKind,
        );
      }
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _cloud = cloud;
        _message = plan == null || plan.action == PairviAiAction.unsupported
            ? 'निर्देश स्पष्ट नहीं है या यह काम अभी समर्थित नहीं है। फॉर्म स्वयं भर सकते हैं।'
            : plan.action == PairviAiAction.caseDraft
            ? '${plan.cases.length} अलग प्रस्ताव मिले। मूल सामग्री से मिलाकर फ़ील्ड चुनें।'
            : 'प्रस्तावित कार्य की पुष्टि करें।';
      });
    } on PairviAiException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) setState(() => _message = 'AI अनुरोध पूरा नहीं हुआ।');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(int index, PairviAiCase item) async {
    final fields = item.fields
        .where(
          (v) =>
              widget.allowedFields == null ||
              widget.allowedFields!.contains(v.key),
        )
        .toList();
    final people = item.people
        .where(
          (p) => widget.personKind == null
              ? widget.allowedFields == null
              : p.kind == widget.personKind,
        )
        .toList();
    final selectedFields = <int>{}, selectedPeople = <int>{};
    final empty = fields.isEmpty && people.isEmpty;
    final reviewed = await showDialog<PairviAiSelection>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            item.label.isEmpty
                ? '${PairviAiRegistry.formLabels[widget.form]} ${index + 1}'
                : item.label,
          ),
          content: SizedBox(
            width: 600,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'AI के उद्धरण स्वतंत्र रूप से प्रमाणित नहीं हैं। केवल सही जानकारी चुनें। पुराने डेटा पर लागू होने से पहले फॉर्म जाँच करेगा।',
                  ),
                  if (widget.form == PairviAiForm.witness)
                    const Text(
                      'इस फॉर्म में एक साक्षी चुनें। अन्य साक्षियों के लिए अलग फॉर्म खोलें।',
                    ),
                  if (item.value('event_witness_name').isNotEmpty)
                    Text('संबंधित साक्षी: ${item.value('event_witness_name')}'),
                  if (item.value('event_kind').isNotEmpty)
                    Text(
                      'विवरण का प्रकार: ${PairviAiRegistry.display('event_kind', item.value('event_kind'))}',
                    ),
                  if (empty) const Text('भरने योग्य फ़ील्ड नहीं हैं।'),
                  for (var i = 0; i < fields.length; i++) ...[
                    CheckboxListTile(
                      value: selectedFields.contains(i),
                      title: Text(
                        '${PairviAiRegistry.label(fields[i].key)}: ${PairviAiRegistry.display(fields[i].key, fields[i].value)}',
                      ),
                      subtitle: Text('स्रोत: ${fields[i].evidence}'),
                      onChanged: (checked) => update(() {
                        if (checked == true) {
                          selectedFields.add(i);
                        } else {
                          selectedFields.remove(i);
                        }
                      }),
                    ),
                    if (fields[i].page > 0)
                      TextButton(
                        onPressed: () => _preview(fields[i].page),
                        child: Text('मूल पृष्ठ ${fields[i].page}'),
                      ),
                  ],
                  for (var i = 0; i < people.length; i++) ...[
                    CheckboxListTile(
                      value: selectedPeople.contains(i),
                      title: Text(
                        '${people[i].kind == 'accused' ? 'अभियुक्त' : 'साक्षी'}: ${people[i].name.value}',
                      ),
                      subtitle: Text(
                        [
                          people[i].name.evidence,
                          for (final v in people[i].details)
                            '${_personFieldLabel(v.key)}: ${v.value} — ${v.evidence}',
                        ].join('\n'),
                      ),
                      onChanged: (checked) => update(() {
                        if (checked == true) {
                          if (widget.form == PairviAiForm.witness)
                            selectedPeople.clear();
                          selectedPeople.add(i);
                        } else {
                          selectedPeople.remove(i);
                        }
                      }),
                    ),
                    for (final page in {
                      people[i].name.page,
                      ...people[i].details.map((v) => v.page),
                    })
                      if (page > 0)
                        TextButton(
                          onPressed: () => _preview(page),
                          child: Text('मूल पृष्ठ $page'),
                        ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('रद्द'),
            ),
            FilledButton(
              onPressed:
                  (selectedFields.isNotEmpty ||
                      selectedPeople.isNotEmpty ||
                      (empty && !_cloud && !widget.caseOnly))
                  ? () => Navigator.pop(
                      ctx,
                      PairviAiSelection(
                        item,
                        PairviAiCase(
                          [for (final i in selectedFields) fields[i]],
                          [for (final i in selectedPeople) people[i]],
                        ),
                        cloud: _cloud,
                      ),
                    )
                  : null,
              child: const Text('चुनी जानकारी फॉर्म में भेजें'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || reviewed == null) return;
    final callback = widget.onOpenCase;
    if (callback != null) {
      setState(() => _busy = true);
      try {
        if (await callback(reviewed) && mounted)
          setState(() => _opened.add(index));
      } catch (_) {
        if (mounted) setState(() => _message = 'केस फॉर्म नहीं खुल सका।');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } else {
      Navigator.pop(context, PairviAiScreenResult(_plan!, selection: reviewed));
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final disabled = _busy || _listening;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pairvi AI सहायक'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Gemini सेटिंग्स',
            onPressed: disabled
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const PairviAiSettingsScreen(),
                    ),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.caseOnly
                ? '${PairviAiRegistry.formLabels[widget.form]} फॉर्म के लिए जानकारी दें।'
                : 'निर्देश देकर ऐप का काम शुरू करें।',
          ),
          const Text(
            'स्थानीय निर्देश फोन पर रहते हैं। Gemini विकल्प में केवल चुनी सामग्री Google को भेजी जाती है।',
          ),
          if (widget.form == PairviAiForm.task)
            const Text(
              'लेबल अलग पंक्ति में लिखें: कार्य: …, प्राथमिकता: उच्च / सामान्य / निम्न, नियत तारीख: दिन/माह/वर्ष। रिमाइंडर स्वयं चुनें।',
            ),
          if (widget.form == PairviAiForm.hearing)
            const Text(
              'सुनवाई की तारीख, स्टेज, अगली तारीख और कार्यवाही विवरण स्पष्ट लिखें। प्रत्येक लेबल के बाद : लगाएँ।',
            ),
          if (widget.form == PairviAiForm.witnessEvent)
            const Text(
              'संबंधित साक्षी, विवरण का प्रकार (जैसे मुख्य परीक्षा या समन), स्थिति, कारण और विवरण की तारीख अलग पंक्तियों में लेबल सहित लिखें। सुनवाई और दस्तावेज़ का लिंक फॉर्म में चुनें।',
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _instruction,
            enabled: !disabled,
            minLines: 3,
            maxLines: 7,
            maxLength: PairviAiClient.maxInstructionChars,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'क्या करना है? यहाँ लिखें या बोलें',
            ),
            onChanged: (_) => setState(_invalidate),
          ),
          AppChoiceGroup<String>(
            id: 'ai.voice.language',
            label: 'बोलने की भाषा',
            value: _language,
            options: const [
              AppChoiceOption(value: 'hi-IN', label: 'हिंदी'),
              AppChoiceOption(value: 'en-IN', label: 'English'),
            ],
            onChanged: disabled
                ? null
                : (value) {
                    if (value != null) setState(() => _language = value);
                  },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('pairvi-ai-voice'),
                onPressed: _busy
                    ? null
                    : _listening
                    ? _stopDictation
                    : _dictate,
                icon: Icon(_listening ? Icons.stop : Icons.mic),
                label: Text(_listening ? 'सुनना बंद करें' : 'बोलकर लिखें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('ai.document.camera'),
                onPressed: disabled
                    ? null
                    : () => _choosePhoto(ImageSource.camera),
                icon: const Icon(Icons.camera_alt),
                label: const Text('फोटो लें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('ai.document.photo'),
                onPressed: disabled
                    ? null
                    : () => _choosePhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo),
                label: const Text('फोटो चुनें'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('ai.document.pdf'),
                onPressed: disabled ? null : _choosePdf,
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('PDF चुनें'),
              ),
            ],
          ),
          if (_document case final doc?)
            ListTile(
              title: Text('चुना दस्तावेज · ${doc.pages} पृष्ठ'),
              subtitle: Text(
                '${(doc.bytes.length / 1000000).toStringAsFixed(2)} MB',
              ),
              onTap: disabled ? null : () => _preview(1),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'चुना दस्तावेज हटाएँ',
                onPressed: disabled
                    ? null
                    : () => setState(() {
                        _document = null;
                        _invalidate();
                      }),
              ),
            ),
          if (!widget.caseOnly && _document == null)
            Wrap(
              spacing: 6,
              children: [
                for (final id in [
                  'case.create',
                  'hearing.today',
                  'case.incomplete',
                  'witness.missing_phone',
                  'report.open',
                  'witness.add',
                  'hearing.add',
                  'backup.open',
                ])
                  ActionChip(
                    key: ValueKey('ai.command.$id'),
                    label: Text(AppActionRegistry.label(id)),
                    onPressed: disabled
                        ? null
                        : () {
                            setState(
                              () => _instruction.text = AppActionRegistry.label(
                                id,
                              ),
                            );
                            unawaited(_send(cloud: false));
                          },
                  ),
              ],
            ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('pairvi-ai-local-submit'),
            onPressed: disabled || _document != null
                ? null
                : () => _send(cloud: false),
            child: const Text('फोन पर निर्देश समझें'),
          ),
          FilledButton.icon(
            key: const ValueKey('pairvi-ai-cloud-submit'),
            onPressed: disabled ? null : () => _send(cloud: true),
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Gemini AI से समझें'),
          ),
          if (_busy || _listening) const LinearProgressIndicator(),
          if (_message.isNotEmpty)
            Padding(padding: const EdgeInsets.all(8), child: Text(_message)),
          if (plan != null && plan.action == PairviAiAction.caseDraft)
            for (var i = 0; i < plan.cases.length; i++)
              Card(
                child: ListTile(
                  title: Text(
                    plan.cases[i].label.isEmpty
                        ? '${PairviAiRegistry.formLabels[widget.form]} ${i + 1}'
                        : plan.cases[i].label,
                  ),
                  subtitle: Text(
                    '${plan.cases[i].fields.length} फ़ील्ड · ${plan.cases[i].people.length} व्यक्ति',
                  ),
                  trailing: Icon(
                    _opened.contains(i)
                        ? Icons.check_circle
                        : Icons.chevron_right,
                  ),
                  enabled: !disabled && !_opened.contains(i),
                  onTap: () => _review(i, plan.cases[i]),
                ),
              ),
          if (plan != null &&
              plan.action != PairviAiAction.caseDraft &&
              plan.action != PairviAiAction.unsupported)
            FilledButton(
              key: const ValueKey('pairvi-ai-confirm-action'),
              onPressed: disabled
                  ? null
                  : () => Navigator.pop(context, PairviAiScreenResult(plan)),
              child: Text(
                '${PairviAiRegistry.actions[plan.action]} ${plan.query}',
              ),
            ),
        ],
      ),
    );
  }
}
