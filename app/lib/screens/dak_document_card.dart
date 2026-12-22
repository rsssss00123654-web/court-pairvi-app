part of 'dak_form_screen.dart';

class _DakDocumentCard extends StatelessWidget {
  const _DakDocumentCard({required this.name, required this.type,
    required this.staged, this.onOpen, this.onScan, this.onCloudScan,
    this.onAi, this.onReadPdf, this.onRename, this.onDiscard});
  final String name, type;
  final bool staged;
  final VoidCallback? onOpen, onScan, onCloudScan, onAi, onReadPdf, onRename, onDiscard;
  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(name),
          subtitle: Text(
            !staged
                ? 'पहले से सुरक्षित'
                : 'नई फ़ाइल — डाक सुरक्षित करना बाकी',
          ),
          leading: Icon(type == 'pdf' ? Icons.picture_as_pdf : Icons.image),
          onTap: onOpen,
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: onScan,
              child: const Text('साझा OCR से पढ़ें'),
            ),
            TextButton(
              onPressed: onCloudScan,
              child: const Text('Cloud OCR (वैकल्पिक)'),
            ),
            TextButton(
              onPressed: onAi,
              child: const Text('AI से पढ़ें'),
            ),
            if (type == 'pdf')
              TextButton(
                onPressed: onReadPdf,
                child: const Text('PDF पाठ पढ़ें'),
              ),
            if (staged) ...[
              TextButton(
                onPressed: onRename,
                child: const Text('नाम बदलें'),
              ),
              TextButton(
                onPressed: onDiscard,
                child: const Text('हटाएँ'),
              ),
            ],
          ],
        ),
      ],
    ),
  );
}
