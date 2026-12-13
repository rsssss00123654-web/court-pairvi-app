import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../services/attachment_vault_service.dart';
import '../services/document_vault_storage.dart';
import '../models/dak_record.dart';
import '../utils/constants.dart';

export '../utils/dak_page_selection.dart';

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
  const DakRecordTile({super.key, required this.record, required this.onTap, this.onEdit});
  final DakRecord record;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      isThreeLine: true,
      title: Text('${record.serialNumber} • ${record.title}'),
      subtitle: Text(
        '${record.category.label}'
        '${record.value('court_name').isEmpty ? '' : ' • ${record.value('court_name')}'}'
        '${record.value('crime_no').isEmpty ? '' : '\nअपराध संख्या: ${record.value('crime_no')}'}'
        '\n${record.status.label} • प्राप्त ${AppConstants.formatDisplayDate(record.receivedDate)}'
        '${record.effectiveDueDate.isEmpty ? '' : '\n${record.value('next_date').isEmpty ? 'नियत तिथि' : 'पेशी'} ${AppConstants.formatDisplayDate(record.effectiveDueDate)}'}',
      ),
      onTap: onTap,
      trailing: onEdit == null
        ? const Icon(Icons.chevron_right)
        : IconButton(tooltip: 'डाक सुधारें', icon: const Icon(Icons.edit_outlined),
            onPressed: onEdit),
    ),
  );
}
