import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../services/attachment_vault_service.dart';
import '../services/document_vault_storage.dart';
import '../models/dak_record.dart';
import '../utils/constants.dart';

void dakMessage(BuildContext context, String value) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

Future<bool> confirmDakAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

Future<String?> pickDakDate(BuildContext context, String current) async {
  final date = await showDatePicker(
    context: context,
    initialDate: DakRecord.validDate(current)
        ? DateTime.parse(current)
        : DateTime.now(),
    firstDate: DateTime(1900),
    lastDate: DateTime(2100, 12, 31),
  );
  return date == null ? null : AppConstants.toYmd(date);
}

/// The plaintext preview lives only as long as the in-app viewer route.
Future<void> showDakAttachment(
  BuildContext context, {
  required String filePath,
  required String fileName,
  required String fileType,
}) async {
  VaultPreviewFile? preview;
  try {
    preview = await AttachmentVaultService.instance.createPreview(
      vaultPath: filePath,
      originalFileName: fileName,
    );
    if (!context.mounted) return;
    final file = preview.file;
    final route = MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(fileName)),
        body: fileType == 'pdf'
            ? PdfViewer.file(file.path)
            : Center(
                child: InteractiveViewer(
                  maxScale: 8,
                  child: Image.file(
                    file,
                    errorBuilder: (_, __, ___) =>
                        const Text('चित्र पढ़ा नहीं जा सका।'),
                  ),
                ),
              ),
      ),
    );
    await Navigator.of(context).push<void>(route);
    await route.completed;
  } catch (_) {
    if (context.mounted)
      dakMessage(context, 'दस्तावेज़ नहीं खुला। मूल फ़ाइल सुरक्षित रखी गई है।');
  } finally {
    try {
      await preview?.dispose();
    } catch (_) {
      // App startup also cleans the vault preview directory. A cleanup error
      // must not turn a completed viewer route into an unhandled UI exception.
    }
  }
}

/// Converts the user's explicit document-page choice into a bounded source
/// range. Duplicate or out-of-range pages are rejected rather than guessed.
List<int> parseDakPages(String value, {required int pageCount}) {
  final pages = <int>{};
  if (pageCount < 1 || value.trim().isEmpty) {
    throw const FormatException('कम से कम एक पृष्ठ चुनें।');
  }
  for (final raw in value.split(',')) {
    final token = raw.trim();
    if (!RegExp(r'^\d+(?:\s*-\s*\d+)?$').hasMatch(token)) {
      throw const FormatException('पृष्ठ ऐसे लिखें: 1-2, 5');
    }
    final ends = token
        .split('-')
        .map((part) => int.tryParse(part.trim()))
        .toList();
    final first = ends.first;
    final last = ends.last;
    if (first == null ||
        last == null ||
        first < 1 ||
        last < first ||
        last > pageCount) {
      throw FormatException('पृष्ठ 1 से $pageCount के बीच चुनें।');
    }
    if (last - first + 1 + pages.length > 20) {
      throw const FormatException('एक बार में अधिकतम 20 पृष्ठ चुनें।');
    }
    for (var number = first; number <= last; number++) {
      if (!pages.add(number))
        throw const FormatException('एक पृष्ठ दो बार न चुनें।');
    }
  }
  return pages.toList()..sort();
}

Future<String?> renameDakAttachment(BuildContext context, String name) async {
  final controller = TextEditingController(text: name);
  final form = GlobalKey<FormState>();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('दस्तावेज़ का नाम बदलें'),
      content: Form(
        key: form,
        child: TextFormField(
          controller: controller,
          autofocus: true,
          maxLength: 255,
          decoration: const InputDecoration(labelText: 'फ़ाइल का नाम'),
          validator: (value) {
            final clean = value?.trim() ?? '';
            if (clean.isEmpty || clean.contains('/') || clean.contains(r'\'))
              return 'मान्य फ़ाइल नाम लिखें।';
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('रद्द'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate())
              Navigator.pop(ctx, controller.text.trim());
          },
          child: const Text('नाम सुरक्षित करें'),
        ),
      ],
    ),
  );
  // The dialog's closing transition may still hold the controller for a frame.
  WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  return result;
}

class DakRecordTile extends StatelessWidget {
  const DakRecordTile({super.key, required this.record, required this.onTap});
  final DakRecord record;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      isThreeLine: true,
      title: Text('${record.serialNumber} • ${record.title}'),
      subtitle: Text(
        '${record.category.label}\n${record.status.label} • प्राप्त ${AppConstants.formatDisplayDate(record.receivedDate)}'
        '${record.effectiveDueDate.isEmpty ? '' : '\nपेशी ${AppConstants.formatDisplayDate(record.effectiveDueDate)}'}',
      ),
      onTap: onTap,
      trailing: const Icon(Icons.chevron_right),
    ),
  );
}
