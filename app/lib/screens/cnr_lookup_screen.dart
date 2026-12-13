import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/cnr_case_import.dart';
import '../services/cnr_dom_extract.dart';

/// A single interactive search. No CAPTCHA solving, hidden requests, cookies
/// exported to the app, background sync, or JavaScript-to-native bridge.
class CnrLookupScreen extends StatefulWidget {
  const CnrLookupScreen({super.key, required this.cnr});
  final String cnr;

  @override
  State<CnrLookupScreen> createState() => _CnrLookupScreenState();
}

class _CnrLookupScreenState extends State<CnrLookupScreen> {
  static final _home = Uri.parse('https://services.ecourts.gov.in/ecourtindia_v6/');
  late final WebViewController _controller;
  bool _loading = true;
  bool _reading = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) => CnrCaseImport.officialUrl(request.url)
            ? NavigationDecision.navigate : NavigationDecision.prevent,
        onPageStarted: (_) {
          if (mounted) setState(() { _loading = true; _loadFailed = false; });
        },
        onPageFinished: (url) async {
          if (!mounted || !CnrCaseImport.officialUrl(url)) return;
          setState(() => _loading = false);
          // Convenience only: fill the visible, empty CNR input if recognized.
          // Never touch CAPTCHA or submit the form.
          try {
            await _controller.runJavaScript('''
              (() => {
                if (location.origin !== 'https://services.ecourts.gov.in') return;
                const inputs = [...document.querySelectorAll('input#cino, input[name="cino"], input[placeholder*="CNR" i]')]
                  .filter(e => e.getClientRects().length && !e.disabled && !e.readOnly);
                if (inputs.length === 1 && !inputs[0].value) {
                  inputs[0].value = ${jsonEncode(widget.cnr)};
                }
              })();
            ''');
          } catch (_) {
            // The user can paste the CNR instead.
          }
        },
        onWebResourceError: (error) {
          if (mounted && error.isForMainFrame == true) {
            setState(() { _loading = false; _loadFailed = true; });
          }
        },
      ))
      ..loadRequest(_home);
  }

  Future<void> _import() async {
    if (_reading || _loading || _loadFailed) return;
    setState(() => _reading = true);
    try {
      final url = await _controller.currentUrl();
      if (url == null || !CnrCaseImport.officialUrl(url)) {
        throw const FormatException('केवल आधिकारिक eCourts पृष्ठ से आयात संभव है।');
      }
      final raw = await _controller.runJavaScriptReturningResult(
        '($cnrDomScript)(${jsonEncode(CnrCaseImport.domHeadings)})',
      );
      dynamic decoded = raw;
      // Android and iOS may return a JSON-quoted JavaScript string.
      for (var i = 0; i < 2 && decoded is String; i++) {
        if (decoded.length > 1500000) {
          throw const FormatException('परिणाम बहुत बड़ा है।');
        }
        decoded = jsonDecode(decoded);
      }
      if (decoded is Map && decoded['tooLarge'] == true) {
        throw const FormatException('परिणाम बहुत बड़ा है।');
      }
      if (decoded is! Map ||
          decoded['origin'] != 'https://services.ecourts.gov.in' ||
          decoded['text'] is! String) {
        throw const FormatException('केस परिणाम पढ़ा नहीं जा सका।');
      }
      final text = decoded['text'] as String;
      final blocks = decoded['blocks'];
      final structured = blocks is List
          ? CnrCaseImport.parseDom(blocks, widget.cnr, visibleText: text)
          : null;
      // Only an unsupported layout may fall back; never an identity error.
      final result = structured ?? CnrCaseImport.parse(text, widget.cnr);
      if (mounted) Navigator.pop(context, result);
    } on FormatException catch (error) {
      if (mounted) {
        // Only display our own fixed parser messages, not page contents.
        final message = error.source == null ? error.message :
            'केस परिणाम पढ़ा नहीं जा सका। अंग्रेज़ी में परिणाम खोलकर पुनः प्रयास करें।';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('eCourts परिणाम पढ़ा नहीं जा सका। मैन्युअल एंट्री उपलब्ध है।')));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('eCourts से CNR खोजें')),
    body: Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('CNR: ${widget.cnr}'),
          const Text('CNR और CAPTCHA भरें → Search दबाएँ → पूरा अंग्रेज़ी परिणाम खुलने पर नीचे जानकारी आयात करें।'),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.cnr));
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('CNR कॉपी किया गया।')));
            },
            icon: const Icon(Icons.copy), label: const Text('CNR कॉपी करें'),
          )),
        ]),
      ),
      if (_loading) const LinearProgressIndicator(),
      if (_loadFailed)
        TextButton.icon(onPressed: () {
          setState(() { _loadFailed = false; _loading = true; });
          _controller.loadRequest(_home);
        }, icon: const Icon(Icons.refresh), label: const Text('वेबसाइट फिर खोलें')),
      Expanded(child: WebViewWidget(controller: _controller)),
      SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_reading) const LinearProgressIndicator(),
            FilledButton.icon(
              key: const ValueKey('cnr.import_visible_result'),
              onPressed: _loading || _reading || _loadFailed ? null : _import,
              icon: const Icon(Icons.download),
              label: Text(_reading ? 'जानकारी पढ़ी जा रही है…' : 'जानकारी आयात करें'),
            ),
          ],
        ),
      )),
    ]),
  );
}
