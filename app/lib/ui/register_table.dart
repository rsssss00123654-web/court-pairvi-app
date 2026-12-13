import 'dart:convert';
import 'package:flutter/material.dart';
import '../utils/secure_settings.dart';

/// Display preferences only. No new record columns or database schema.
class RegisterTableSettings {
  const RegisterTableSettings({
    this.table = false,
    required this.columns,
    this.widths = const {},
    this.frozen = '',
  });
  final bool table;
  final List<String> columns;
  final Map<String, double> widths;
  final String frozen;

  RegisterTableSettings copyWith({bool? table, List<String>? columns,
      Map<String, double>? widths, String? frozen}) => RegisterTableSettings(
    table: table ?? this.table,
    columns: List.unmodifiable(columns ?? this.columns),
    widths: Map.unmodifiable(widths ?? this.widths),
    frozen: frozen ?? this.frozen,
  );

  double width(String key) => widths[key] ?? 136;

  String encode() => jsonEncode({
    'table': table, 'columns': columns, 'widths': widths, 'frozen': frozen,
  });

  static RegisterTableSettings decode(String? raw, Map<String, String> labels,
      List<String> defaults) {
    final fallback = RegisterTableSettings(columns: List.unmodifiable(defaults));
    if (raw == null) return fallback;
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return fallback;
      final columns = (value['columns'] is List
          ? (value['columns'] as List).whereType<String>() : <String>[])
          .where(labels.containsKey).toSet().toList();
      final widths = <String, double>{};
      final rawWidths = value['widths'];
      if (rawWidths is Map) {
        for (final key in labels.keys) {
          final number = rawWidths[key];
          if (number is num && number.isFinite) {
            widths[key] = number.toDouble().clamp(96.0, 280.0).toDouble();
          }
        }
      }
      final frozen = value['frozen'];
      return RegisterTableSettings(
        table: value['table'] == true,
        columns: List.unmodifiable(columns.isEmpty ? defaults : columns),
        widths: Map.unmodifiable(widths),
        frozen: frozen is String && columns.contains(frozen) ? frozen : '',
      );
    } catch (_) { return fallback; }
  }

  static Future<RegisterTableSettings> load(String key,
      Map<String, String> labels, List<String> defaults) async {
    try { return decode(await SecureSettings.read(key), labels, defaults); }
    catch (_) { return decode(null, labels, defaults); }
  }

  Future<void> save(String key) => SecureSettings.write(key, encode());
}

class RegisterViewControls extends StatelessWidget {
  const RegisterViewControls({super.key, required this.settings,
    required this.labels, required this.defaults, required this.onChanged});
  final RegisterTableSettings settings;
  final Map<String, String> labels;
  final List<String> defaults;
  final ValueChanged<RegisterTableSettings> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8, runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ChoiceChip(label: const Text('कार्ड'), selected: !settings.table,
        onSelected: (_) => onChanged(settings.copyWith(table: false))),
      ChoiceChip(label: const Text('टेबल'), selected: settings.table,
        onSelected: (_) => onChanged(settings.copyWith(table: true))),
      if (settings.table)
        TextButton.icon(
          icon: const Icon(Icons.view_column_outlined),
          label: const Text('कॉलम सेटिंग'),
          onPressed: () async {
            final result = await showDialog<RegisterTableSettings>(
              context: context,
              builder: (_) => _ColumnDialog(
                settings: settings, labels: labels, defaults: defaults),
            );
            if (result != null && context.mounted) onChanged(result);
          },
        ),
    ],
  );
}

class _ColumnDialog extends StatefulWidget {
  const _ColumnDialog({required this.settings, required this.labels,
    required this.defaults});
  final RegisterTableSettings settings;
  final Map<String, String> labels;
  final List<String> defaults;
  @override
  State<_ColumnDialog> createState() => _ColumnDialogState();
}

class _ColumnDialogState extends State<_ColumnDialog> {
  late List<String> _order;
  late Set<String> _visible;
  late Map<String, double> _widths;
  late String _frozen;
  @override
  void initState() {
    super.initState();
    _order = [...widget.settings.columns,
      ...widget.labels.keys.where((key) => !widget.settings.columns.contains(key))];
    _visible = widget.settings.columns.toSet();
    _widths = Map.of(widget.settings.widths);
    _frozen = widget.settings.frozen;
  }
  void _move(int i, int delta) => setState(() {
    final key = _order.removeAt(i);
    _order.insert(i + delta, key);
  });
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('टेबल के कॉलम'),
    content: SizedBox(
      width: 420,
      child: ListView(
        shrinkWrap: true,
        children: [
          const Text('कॉलम चुनें, क्रम व चौड़ाई बदलें। एक कॉलम स्थिर रख सकते हैं।'),
          for (var i = 0; i < _order.length; i++)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(widget.labels[_order[i]]!),
                value: _visible.contains(_order[i]),
                onChanged: (value) => setState(() {
                  if (value == true) {
                    _visible.add(_order[i]);
                  } else if (_visible.length > 1) {
                    _visible.remove(_order[i]);
                    if (_frozen == _order[i]) _frozen = '';
                  }
                }),
              ),
              if (_visible.contains(_order[i]))
                Wrap(spacing: 2, crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(tooltip: 'ऊपर', icon: const Icon(Icons.arrow_upward),
                      onPressed: i == 0 ? null : () => _move(i, -1)),
                    IconButton(tooltip: 'नीचे', icon: const Icon(Icons.arrow_downward),
                      onPressed: i + 1 == _order.length ? null : () => _move(i, 1)),
                    IconButton(tooltip: 'चौड़ाई घटाएँ', icon: const Icon(Icons.remove),
                      onPressed: () => setState(() => _widths[_order[i]] =
                        ((_widths[_order[i]] ?? 136) - 20).clamp(96.0, 280.0).toDouble())),
                    Text('${(_widths[_order[i]] ?? 136).round()}'),
                    IconButton(tooltip: 'चौड़ाई बढ़ाएँ', icon: const Icon(Icons.add),
                      onPressed: () => setState(() => _widths[_order[i]] =
                        ((_widths[_order[i]] ?? 136) + 20).clamp(96.0, 280.0).toDouble())),
                    IconButton(
                      tooltip: _frozen == _order[i] ? 'स्थिर कॉलम हटाएँ' : 'कॉलम स्थिर करें',
                      icon: Icon(_frozen == _order[i] ? Icons.push_pin : Icons.push_pin_outlined),
                      onPressed: () => setState(() => _frozen =
                        _frozen == _order[i] ? '' : _order[i])),
                  ]),
              const Divider(height: 1),
            ]),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => setState(() {
        _visible = widget.defaults.toSet();
        _order = [...widget.defaults,
          ...widget.labels.keys.where((k) => !_visible.contains(k))];
        _widths.clear(); _frozen = '';
      }), child: const Text('डिफॉल्ट')),
      TextButton(onPressed: () => Navigator.pop(context),
        child: const Text('रद्द')),
      FilledButton(onPressed: () => Navigator.pop(context,
        widget.settings.copyWith(columns: _order.where(_visible.contains).toList(),
          widths: _widths, frozen: _frozen)), child: const Text('सुरक्षित करें')),
    ],
  );
}

/// Both registers reuse this lightweight widget. Only 30 rows are laid out at
/// once; the caller retains its existing query, filters, and detail navigation.
class RegisterTable<T> extends StatefulWidget {
  const RegisterTable({super.key, required this.rows, required this.settings,
    required this.labels, required this.value, required this.onOpen,
    this.onEdit, this.statusColor});
  final List<T> rows;
  final RegisterTableSettings settings;
  final Map<String, String> labels;
  final String Function(T, String) value;
  final ValueChanged<T> onOpen;
  final ValueChanged<T>? onEdit;
  final Color? Function(T, BuildContext)? statusColor;
  @override
  State<RegisterTable<T>> createState() => _RegisterTableState<T>();
}

class _RegisterTableState<T> extends State<RegisterTable<T>> {
  static const _pageSize = 30;
  int _page = 0;
  @override
  void didUpdateWidget(covariant RegisterTable<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rows.length != oldWidget.rows.length ||
        widget.rows.isNotEmpty && oldWidget.rows.isNotEmpty &&
        widget.rows.first != oldWidget.rows.first) _page = 0;
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final pages = (rows.length + _pageSize - 1) ~/ _pageSize;
    final page = _page.clamp(0, pages - 1).toInt();
    final visible = rows.skip(page * _pageSize).take(_pageSize).toList();
    final settings = widget.settings;
    final keys = settings.columns.where(widget.labels.containsKey).toList();
    if (keys.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Column(children: [
      LayoutBuilder(builder: (context, constraints) {
        final pinned = keys.length > 1 && keys.contains(settings.frozen) &&
            constraints.maxWidth >= 280 ? settings.frozen : '';
        final rest = keys.where((k) => k != pinned).toList();
        Widget column(String key, double width) => SizedBox(
          width: width,
          child: Column(children: [
            Container(height: 52, width: width, alignment: Alignment.centerLeft,
              padding: const EdgeInsets.all(8), color: scheme.secondaryContainer,
              child: Text(widget.labels[key]!, maxLines: 2,
                overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold))),
            for (var i = 0; i < visible.length; i++)
              Material(
                color: i.isEven ? scheme.surface : scheme.surfaceContainerHighest.withValues(alpha: .4),
                child: InkWell(
                  onTap: () => widget.onOpen(visible[i]),
                  onLongPress: widget.onEdit == null ? null : () => widget.onEdit!(visible[i]),
                  child: Container(height: 56, width: width,
                    padding: const EdgeInsets.all(8),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                      right: BorderSide(color: scheme.outlineVariant))),
                    child: Text(widget.value(visible[i], key), maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: (key == 'status' || key == 'disposal_status') && widget.statusColor != null
                        ? TextStyle(color: widget.statusColor!(visible[i], context),
                          fontWeight: FontWeight.w600) : null)),
                ),
              ),
          ]),
        );
        return ClipRRect(borderRadius: BorderRadius.circular(8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (pinned.isNotEmpty)
              column(pinned, settings.width(pinned).clamp(96.0,
                constraints.maxWidth * .40).toDouble()),
            Expanded(child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final key in rest) column(key, settings.width(key)),
              ]),
            )),
          ]));
      }),
      if (widget.onEdit != null)
        const Text('विवरण के लिए टैप करें • जल्दी सुधारने के लिए दबाकर रखें'),
      if (pages > 1) Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(tooltip: 'पिछला पृष्ठ', icon: const Icon(Icons.chevron_left),
          onPressed: page == 0 ? null : () => setState(() => _page = page - 1)),
        Text('${page + 1} / $pages'),
        IconButton(tooltip: 'अगला पृष्ठ', icon: const Icon(Icons.chevron_right),
          onPressed: page + 1 >= pages ? null : () => setState(() => _page = page + 1)),
      ]),
    ]);
  }
}
