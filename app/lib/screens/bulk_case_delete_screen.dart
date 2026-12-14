import 'package:flutter/material.dart';
import '../models/case_model.dart';
import '../models/case_register_tools.dart';
import '../utils/constants.dart';

/// Selection only. The register performs the confirmation and transaction.
class BulkCaseDeleteScreen extends StatefulWidget {
  BulkCaseDeleteScreen({super.key, required List<CaseModel> cases})
      : cases = List.unmodifiable(cases.where(CaseRegisterTools.canBulkDelete));
  final List<CaseModel> cases;

  @override
  State<BulkCaseDeleteScreen> createState() => _BulkCaseDeleteScreenState();
}

class _BulkCaseDeleteScreenState extends State<BulkCaseDeleteScreen> {
  final _selected = <int>{};

  @override
  Widget build(BuildContext context) {
    final cases = widget.cases;
    final limit = CaseRegisterTools.maxBulk;
    final allSelected = cases.isNotEmpty && _selected.length == cases.length;
    return Scaffold(
      appBar: AppBar(title: const Text('हटाने के लिए मुकदमे चुनें')),
      body: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16,12,16,8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('वर्तमान फ़िल्टर की सूची से चुनें। कोई मुकदमा स्थायी रूप से नहीं मिटेगा।'),
            Text('चयनित: ${_selected.length} / ${cases.length}',
              key: const ValueKey('bulk-delete-count'),
              style: Theme.of(context).textTheme.titleMedium),
            if (cases.length > limit)
              Text('एक बार में अधिकतम $limit मुकदमे। अधिक के लिए फ़िल्टर लगाएँ या अलग समूह चुनें।'),
            Wrap(spacing: 8, children: [
              TextButton(
                key: const ValueKey('bulk-delete-all'),
                onPressed: cases.isEmpty || cases.length > limit || allSelected ? null : () =>
                  setState(() => _selected.addAll(cases.map((c) => c.id!))),
                child: const Text('सूची के सभी चुनें')),
              TextButton(
                key: const ValueKey('bulk-delete-clear'),
                onPressed: _selected.isEmpty ? null : () => setState(_selected.clear),
                child: const Text('चयन हटाएँ')),
            ]),
          ],
        )),
        const Divider(height: 1),
        Expanded(child: ListView.separated(
          itemCount: cases.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final c = cases[i];
            final checked = _selected.contains(c.id);
            return CheckboxListTile(
              key: ValueKey('bulk-delete-case-${c.id}'),
              value: checked,
              onChanged: !checked && _selected.length >= limit ? null : (value) => setState(() {
                if (value == true && _selected.length < limit) {
                  _selected.add(c.id!);
                } else if (value != true) {
                  _selected.remove(c.id);
                }
              }),
              title: Text('${c.mukadmaNo.isEmpty ? "मुकदमा संख्या अज्ञात" : c.mukadmaNo} · ${c.parties}'),
              subtitle: Text('अपराध: ${c.crimeNo}/${c.year} · थाना: ${c.thana}\n'
                'न्यायालय: ${c.courtName} · ID: ${c.id}\n'
                'पेशी: ${c.nextDate.isEmpty ? "अज्ञात" : AppConstants.formatDisplayDate(c.nextDate)}'
                '${c.cnrNo.isEmpty ? "" : "\nCNR: ${c.cnrNo}"}'),
              controlAffinity: ListTileControlAffinity.leading,
            );
          },
        )),
        const Divider(height: 1),
        Padding(padding: const EdgeInsets.all(12), child: Wrap(
          alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('रद्द करें')),
            FilledButton.icon(
              key: const ValueKey('bulk-delete-next'),
              onPressed: _selected.isEmpty ? null : () => Navigator.pop(context,
                [for (final c in cases) if (_selected.contains(c.id)) c]),
              icon: const Icon(Icons.delete_outline),
              label: Text('${_selected.length} मुकदमे हटाएँ'),
            ),
          ],
        )),
      ])),
    );
  }
}
