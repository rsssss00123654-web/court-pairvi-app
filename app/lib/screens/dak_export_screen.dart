import 'package:flutter/material.dart';

import '../models/dak_record.dart';
import '../services/dak_export_service.dart';
import '../utils/constants.dart';
import '../utils/secure_settings.dart';
import 'dak_widgets.dart';

typedef DakExportAction = Future<void> Function(
  List<DakRecord> records,
  List<String> columns,
  DakExportFormat format,
);

/// An immutable snapshot of the filtered register is reviewed before sharing.
/// Changing rows/columns here never changes stored correspondence.
class DakExportScreen extends StatefulWidget {
  const DakExportScreen({
    super.key,
    required this.records,
    this.initialFormat = DakExportFormat.pdf,
    this.preferenceStore,
    this.exportAction = DakExportService.share,
  });

  final List<DakRecord> records;
  final DakExportFormat initialFormat;
  final SecureValueStore? preferenceStore;
  final DakExportAction exportAction;

  @override
  State<DakExportScreen> createState() => _DakExportScreenState();
}

class _DakExportScreenState extends State<DakExportScreen>
    with SingleTickerProviderStateMixin {
  late final List<DakRecord> _records;
  late final TabController _tabs;
  late final DakExportPreferences _preferences;
  late DakExportFormat _format;
  final _selectedRows = <int>{};
  late final Set<String> _columns;
  bool _columnsEdited = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _records = List.unmodifiable(
      widget.records.map((record) => record.copyWith()),
    );
    _columns = DakExportService.suggestedColumns(_records).toSet();
    _tabs = TabController(length: 3, vsync: this);
    _format = widget.initialFormat;
    _selectedRows.addAll(List.generate(_records.length, (index) => index));
    _preferences = DakExportPreferences(
      widget.preferenceStore ?? SecureSettings.valueStore,
    );
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final columns = await _preferences.load(
        defaults: DakExportService.suggestedColumns(_records),
      );
      if (!mounted || _columnsEdited) return;
      setState(
        () => _columns
          ..clear()
          ..addAll(columns),
      );
    } catch (_) {
      // The current selection remains usable when device preferences are unavailable.
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<String> get _orderedColumns =>
      DakExportService.columnLabels.keys.where(_columns.contains).toList();

  List<DakRecord> get _chosenRecords => [
    for (var row = 0; row < _records.length; row++)
      if (_selectedRows.contains(row)) _records[row],
  ];

  bool get _valid => _selectedRows.isNotEmpty && _columns.isNotEmpty;

  Future<void> _export() async {
    if (_busy || !_valid) return;
    final records = List<DakRecord>.unmodifiable(_chosenRecords);
    final columns = List<String>.unmodifiable(_orderedColumns);
    final format = _format;
    setState(() {
      _busy = true;
      _columnsEdited = true;
    });
    try {
      await widget.exportAction(records, columns, format);
      var remembered = true;
      try {
        await _preferences.save(columns);
      } catch (_) {
        remembered = false;
      }
      if (mounted) {
        dakMessage(
          context,
          remembered
              ? 'रिपोर्ट तैयार है। अगली बार यही कॉलम चुने रहेंगे।'
              : 'रिपोर्ट तैयार है। कॉलम का चुनाव याद नहीं रखा जा सका।',
        );
      }
    } on FormatException catch (error) {
      if (mounted) dakMessage(context, error.message);
    } catch (_) {
      if (mounted)
        dakMessage(
          context,
          'रिपोर्ट नहीं बनी। आपका चुनाव यहीं है; फिर प्रयास करें।',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('डाक Export')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<DakExportFormat>(
                  key: const ValueKey('dak-export-format'),
                  value: _format,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'फ़ाइल का प्रकार',
                  ),
                  items: [
                    for (final format in DakExportFormat.values)
                      DropdownMenuItem(
                        value: format,
                        child: Text(format.label),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) {
                          if (value != null) setState(() => _format = value);
                        },
                ),
                const SizedBox(height: 8),
                Text(
                  '${_selectedRows.length} / ${_records.length} डाक • ${_columns.length} कॉलम चुने हैं',
                ),
              ],
            ),
          ),
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabs: const [
              Tab(text: 'डाक चुनें'),
              Tab(text: 'कॉलम चुनें'),
              Tab(text: 'पूर्वावलोकन'),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [_rowSelection(), _columnSelection(), _preview()],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy || !_valid
                        ? null
                        : () => _tabs.animateTo(2),
                    icon: const Icon(Icons.preview_outlined),
                    label: const Text('पहले देखें'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('dak-export-share'),
                    onPressed: _busy || !_valid ? null : _export,
                    icon: const Icon(Icons.share_outlined),
                    label: Text('${_format.label} बनाएँ और भेजें'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _rowSelection() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(
          spacing: 12,
          children: [
            TextButton(
              key: const ValueKey('dak-export-select-all-rows'),
              onPressed: _busy
                  ? null
                  : () => setState(
                      () => _selectedRows.addAll(
                        List.generate(_records.length, (index) => index),
                      ),
                    ),
              child: const Text('सभी डाक चुनें'),
            ),
            TextButton(
              key: const ValueKey('dak-export-clear-rows'),
              onPressed: _busy ? null : () => setState(_selectedRows.clear),
              child: const Text('सभी हटाएँ'),
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: _records.length,
          itemBuilder: (_, index) {
            final record = _records[index];
            return CheckboxListTile(
              key: ValueKey('dak-export-row-$index'),
              value: _selectedRows.contains(index),
              onChanged: _busy
                  ? null
                  : (selected) => setState(() {
                      if (selected == true) {
                        _selectedRows.add(index);
                      } else {
                        _selectedRows.remove(index);
                      }
                    }),
              title: Text(
                '${record.serialNumber.isEmpty ? 'डाक ${index + 1}' : record.serialNumber} • ${record.title}',
              ),
              subtitle: Text(
                '${record.category.label}\nप्राप्ति: ${AppConstants.formatDisplayDate(record.receivedDate)}',
              ),
              controlAffinity: ListTileControlAffinity.leading,
            );
          },
        ),
      ),
    ],
  );

  Widget _columnSelection() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(
          spacing: 12,
          children: [
            TextButton(
              key: const ValueKey('dak-export-select-all-columns'),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _columnsEdited = true;
                      _columns.addAll(DakExportService.columnLabels.keys);
                    }),
              child: const Text('सभी कॉलम चुनें'),
            ),
            TextButton(
              key: const ValueKey('dak-export-clear-columns'),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _columnsEdited = true;
                      _columns.clear();
                    }),
              child: const Text('सभी हटाएँ'),
            ),
          ],
        ),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Text(
          'नाम, संबंध और पता साथ चाहिए तो संयुक्त कॉलम चुनें। '
          'मोबाइल नंबर संयुक्त कॉलम में शामिल नहीं है।',
        ),
      ),
      Expanded(
        child: ListView(
          children: [
            for (final column in DakExportService.columnLabels.entries)
              CheckboxListTile(
                key: ValueKey('dak-export-column-${column.key}'),
                title: Text(column.value),
                value: _columns.contains(column.key),
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: _busy
                    ? null
                    : (selected) => setState(() {
                        _columnsEdited = true;
                        if (selected == true) {
                          _columns.add(column.key);
                        } else {
                          _columns.remove(column.key);
                        }
                      }),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _preview() {
    if (!_valid) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('कम से कम एक डाक और एक कॉलम चुनें।'),
        ),
      );
    }
    final records = _chosenRecords;
    final columns = _orderedColumns;
    return ListView.builder(
      key: const ValueKey('dak-export-preview'),
      padding: const EdgeInsets.all(12),
      itemCount: records.length,
      itemBuilder: (_, index) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'डाक ${index + 1}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Divider(),
              for (final column in columns) ...[
                Text(
                  DakExportService.columnLabels[column]!,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                SelectableText(DakExportService.value(records[index], column)),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
