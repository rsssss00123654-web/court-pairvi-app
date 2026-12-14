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

/// An existing letter can be opened and edited without saving or deleting
/// the current draft. No automatic merging or transfer of source attachments.
Future<({bool saveNew, int? existingId})> reviewDakDuplicates(
    BuildContext context, List<DakRecord> duplicates, {required String newLabel}) async {
  final result = await showDialog<({bool saveNew, int? existingId})>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('मिलती-जुलती डाक पहले से है'),
      content: SizedBox(width:420,child: SingleChildScrollView(child: Column(
        mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('यह केवल संभावित मिलान है। अलग पत्र होने पर ही नई डाक बनाएँ। पुरानी डाक खोलकर स्वयं सुधार सकते हैं।'),
          for(final item in duplicates.take(20))
            ListTile(contentPadding:EdgeInsets.zero,
              title:Text('${item.serialNumber} • ${item.title}'),
              subtitle:Text('${item.category.label} • ${AppConstants.formatDisplayDate(item.receivedDate)}'),
              trailing:item.id==null ? null : const Icon(Icons.open_in_new),
              onTap:item.id==null ? null : ()=>Navigator.pop(ctx,(saveNew:false,existingId:item.id))),
        ],
      ))),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('रद्द')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,(saveNew:true,existingId:null)),child:Text(newLabel)),
      ],
    ),
  );
  return result ?? (saveNew:false,existingId:null);
}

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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = <String>[
      if (record.value('court_name').isNotEmpty) record.value('court_name'),
      if (record.value('crime_no').isNotEmpty) 'अपराध संख्या: ${record.value('crime_no')}',
      if (record.value('case_no').isNotEmpty) 'मुकदमा: ${record.value('case_no')}',
    ];
    return Card(child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${record.serialNumber} • ${record.title}',
              style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Text('श्रेणी: ${record.mainCategoryLabel}', style: theme.textTheme.bodyMedium),
            Text(record.letterTypeLabel, style: theme.textTheme.bodyMedium),
            if (secondary.isNotEmpty)
              Text(secondary.join(' • ')),
            if (record.personDetails.isNotEmpty)
              Text('नाम एवं पता:\n${record.personDetails}'),
            for (final key in record.category.fieldKeys)
              if (!const ['court_name', 'crime_no', 'case_no', 'next_date', 'subject'].contains(key) &&
                  !DakRecord.personFieldKeys.contains(key) && record.value(key).trim().isNotEmpty)
                Text('${DakRecord.fieldLabels[key]}: ${record.value(key)}'),
            if (record.notes.trim().isNotEmpty)
              Text('अन्य विवरण: ${record.notes}'),
            Text('प्राप्त ${AppConstants.formatDisplayDate(record.receivedDate)}'),
            if (record.effectiveDueDate.isNotEmpty)
              Text('${record.value('next_date').isEmpty ? 'नियत तिथि' : 'पेशी'} ${AppConstants.formatDisplayDate(record.effectiveDueDate)}'),
            Text(record.status.label, style: TextStyle(fontWeight: FontWeight.w600,
              color: record.status.isOpen ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant)),
          ])),
          if (onEdit != null)
            IconButton(tooltip: 'डाक सुधारें', onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined))
          else const Icon(Icons.chevron_right),
        ]),
      ),
    ));
  }
}
