import 'package:flutter/material.dart';

import '../models/officer_report_columns.dart';

class OfficerReportColumnPicker extends StatefulWidget {
  const OfficerReportColumnPicker({super.key, required this.selected});
  final Set<OfficerReportColumn> selected;

  @override
  State<OfficerReportColumnPicker> createState() => _OfficerReportColumnPickerState();
}

class _OfficerReportColumnPickerState extends State<OfficerReportColumnPicker> {
  late final Set<OfficerReportColumn> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('चुनी हुई जानकारी')),
    body: ListView(
      key: const ValueKey('report-column-list'),
      padding: const EdgeInsets.all(16),
      children: [
        const Text('PDF, CSV और Excel में भेजने वाले कॉलम चुनें। सभी जानकारी भेजने के लिए सभी चुनें।'),
        const SizedBox(height: 8),
        const Text('पुराने रिकॉर्ड में नाम के साथ संबंध या पता एक ही दर्ज पहचान में हो सकता है। साझा करने से पहले चयन जाँचें। फोटो और संलग्न दस्तावेज़ शामिल नहीं होंगे।'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
            key: const ValueKey('report-columns-all'),
            onPressed: () => setState(() => _selected.addAll(OfficerReportColumn.values)),
            child: const Text('सभी चुनें'),
          ),
          OutlinedButton(
            key: const ValueKey('report-columns-none'),
            onPressed: () => setState(_selected.clear),
            child: const Text('सभी हटाएँ'),
          ),
        ]),
        for (final group in OfficerReportGroup.values) ...[
          const Divider(),
          Text(group.label, style: Theme.of(context).textTheme.titleMedium),
          for (final column in OfficerReportColumn.values.where((c) => c.group == group))
            CheckboxListTile(
              key: ValueKey('report-column-${column.name}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(column.label),
              value: _selected.contains(column),
              onChanged: (value) => setState(() {
                if (value == true) {
                  _selected.add(column);
                } else {
                  _selected.remove(column);
                }
              }),
            ),
        ],
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton(
          key: const ValueKey('report-columns-apply'),
          onPressed: () => Navigator.pop(context, {..._selected}),
          child: Text('${_selected.length} / ${OfficerReportColumn.values.length} कॉलम लागू करें'),
        ),
      ),
    ),
  );
}
