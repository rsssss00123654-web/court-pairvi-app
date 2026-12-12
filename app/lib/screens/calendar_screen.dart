import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../database/dak_repository.dart';
import '../models/case_model.dart';
import '../models/dak_record.dart';
import '../utils/constants.dart';
import 'case_detail_screen.dart';
import 'dak_detail_screen.dart';

class CalendarScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  final bool embedded;
  const CalendarScreen({
    super.key,
    required this.onDataChanged,
    this.embedded = false,
  });

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  static const _months = [
    'जनवरी',
    'फ़रवरी',
    'मार्च',
    'अप्रैल',
    'मई',
    'जून',
    'जुलाई',
    'अगस्त',
    'सितंबर',
    'अक्टूबर',
    'नवंबर',
    'दिसंबर',
  ];
  static const _weekdays = [
    'सोम',
    'मंगल',
    'बुध',
    'गुरु',
    'शुक्र',
    'शनि',
    'रवि',
  ];
  DateTime _focusedMonth = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    1,
  );
  String _selectedYmd = AppConstants.todayYmd();
  List<CaseModel> _monthCases = [];
  List<DakRecord> _monthDak = [];
  bool _loading = true, _failed = false;
  bool _listMode = false;

  void _goToday() {
    final now = DateTime.now();
    setState(() {
      _focusedMonth = DateTime(now.year, now.month);
      _selectedYmd = AppConstants.todayYmd();
    });
    _loadMonth();
  }

  int _request = 0;

  @override
  void initState() {
    super.initState();
    _loadMonth();
  }

  Future<void> _loadMonth() async {
    // A detail route may retain this callback after MainShell refreshes and
    // replaces the calendar below it. A later save must still refresh the shell
    // without calling setState on that old calendar instance.
    if (!mounted) return;
    final request = ++_request;
    final month = _focusedMonth;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final cases = await DatabaseHelper.instance.getCasesByMonth(
        month.year,
        month.month,
      );
      final dak = await DakRepository.instance.dueInMonth(
        month.year,
        month.month,
      );
      if (mounted && request == _request)
        setState(() {
          _monthCases = cases;
          _monthDak = dak;
          _loading = false;
        });
    } catch (_) {
      if (mounted && request == _request)
        setState(() {
          _monthCases = [];
          _monthDak = [];
          _loading = false;
          _failed = true;
        });
    }
  }

  void _changeMonth(int delta) {
    setState(() {
      _focusedMonth = DateTime(
        _focusedMonth.year,
        _focusedMonth.month + delta,
        1,
      );
      _selectedYmd = AppConstants.toYmd(_focusedMonth);
    });
    _loadMonth();
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_selectedYmd),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _focusedMonth = DateTime(selected.year, selected.month, 1);
      _selectedYmd = AppConstants.toYmd(selected);
    });
    await _loadMonth();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final days = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
    final firstWeekday = _focusedMonth.weekday;
    final counts = <String, int>{};
    final dakCounts = <String, int>{};
    for (final item in _monthCases) {
      counts.update(item.nextDate, (v) => v + 1, ifAbsent: () => 1);
    }
    for (final item in _monthDak) {
      dakCounts.update(
        item.effectiveDueDate,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
    }
    final selected = _listMode
        ? (_monthCases.toList()
            ..sort((a, b) => a.nextDate.compareTo(b.nextDate)))
        : _monthCases.where((c) => c.nextDate == _selectedYmd).toList();
    final selectedDak = _listMode
        ? (_monthDak.toList()
            ..sort((a, b) => a.effectiveDueDate.compareTo(b.effectiveDueDate)))
        : _monthDak
              .where((item) => item.effectiveDueDate == _selectedYmd)
              .toList();
    final body = ListView(
      key: const ValueKey('screen-calendar'),
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'पेशी और डाक की तारीख चुनें',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            IconButton(
              key: const ValueKey('calendar-previous-month'),
              tooltip: 'पिछला महीना',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => _changeMonth(-1),
            ),
            Expanded(
              child: Text(
                '${_months[_focusedMonth.month - 1]} ${_focusedMonth.year}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              key: const ValueKey('calendar-next-month'),
              tooltip: 'अगला महीना',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _changeMonth(1),
            ),
          ],
        ),
        OutlinedButton.icon(
          key: const ValueKey('calendar-pick-date'),
          onPressed: _pickDate,
          icon: const Icon(Icons.event),
          label: const Text('सीधे तारीख चुनें'),
        ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('calendar-today'),
              onPressed: _goToday,
              icon: const Icon(Icons.today),
              label: const Text('आज'),
            ),
            ChoiceChip(
              key: const ValueKey('calendar-month-view'),
              label: const Text('मासिक'),
              selected: !_listMode,
              onSelected: (_) => setState(() => _listMode = false),
            ),
            ChoiceChip(
              key: const ValueKey('calendar-list-view'),
              label: const Text('सूची'),
              selected: _listMode,
              onSelected: (_) => setState(() => _listMode = true),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (!_listMode)
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final columns = constraints.maxWidth >= 360 && scale <= 1.4
                  ? 7
                  : 3;
              final leading = columns == 7 ? firstWeekday - 1 : 0;
              return Column(
                children: [
                  if (columns == 7)
                    Row(
                      children: [
                        for (final day in _weekdays)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(day, textAlign: TextAlign.center),
                            ),
                          ),
                      ],
                    ),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: leading + days,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      mainAxisExtent: columns == 7 ? 100 * scale : 130 * scale,
                    ),
                    itemBuilder: (_, index) {
                      if (index < leading) return const SizedBox.shrink();
                      final date = DateTime(
                        _focusedMonth.year,
                        _focusedMonth.month,
                        index - leading + 1,
                      );
                      final ymd = AppConstants.toYmd(date);
                      final selected = ymd == _selectedYmd,
                          today = ymd == AppConstants.todayYmd();
                      final count = counts[ymd] ?? 0;
                      final dakCount = dakCounts[ymd] ?? 0;
                      return Semantics(
                        button: true,
                        selected: selected,
                        label:
                            '${AppConstants.formatDisplayDate(ymd)}, $count मुकदमे, $dakCount डाक${today ? ', आज' : ''}',
                        child: Material(
                          color: selected
                              ? colors.primary
                              : today
                              ? colors.secondaryContainer
                              : colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            key: ValueKey('calendar-day-$ymd'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => setState(() => _selectedYmd = ymd),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (columns != 7)
                                    Text(
                                      _weekdays[date.weekday - 1],
                                      style: TextStyle(
                                        color: selected
                                            ? colors.onPrimary
                                            : colors.onSurfaceVariant,
                                      ),
                                    ),
                                  Text(
                                    '${date.day}',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: selected
                                          ? colors.onPrimary
                                          : colors.onSurface,
                                    ),
                                  ),
                                  if (count > 0)
                                    Text(
                                      '$count केस',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: selected
                                            ? colors.onPrimary
                                            : colors.primary,
                                      ),
                                    ),
                                  if (dakCount > 0)
                                    Text(
                                      '$dakCount डाक',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: selected
                                            ? colors.onPrimary
                                            : colors.primary,
                                      ),
                                    ),
                                  if (selected)
                                    Icon(
                                      Icons.check,
                                      size: 18,
                                      color: colors.onPrimary,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              );
            },
          ),
        const SizedBox(height: 20),
        Text(
          _listMode
              ? 'इस महीने की पेशियाँ'
              : '${AppConstants.formatDisplayDate(_selectedYmd)} की पेशियाँ',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        if (_loading)
          const LinearProgressIndicator(
            semanticsLabel: 'पेशियाँ लोड हो रही हैं',
          )
        else if (_failed)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const Text('इस महीने की सूची नहीं खुली।'),
                  OutlinedButton.icon(
                    onPressed: _loadMonth,
                    icon: const Icon(Icons.refresh),
                    label: const Text('फिर कोशिश करें'),
                  ),
                ],
              ),
            ),
          )
        else if (selected.isEmpty && selectedDak.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _listMode
                    ? 'इस महीने कोई पेशी तय नहीं है।'
                    : 'इस तारीख पर कोई पेशी तय नहीं है।',
              ),
            ),
          )
        else if (selected.isNotEmpty)
          ...selected.map(
            (item) => Card(
              child: ListTile(
                key: ValueKey('calendar-case-${item.id}'),
                minVerticalPadding: 16,
                title: Text(
                  item.parties,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  '${_listMode ? '${AppConstants.formatDisplayDate(item.nextDate)} · ' : ''}${item.courtName}\nमुकदमा ${item.mukadmaNo} · ${item.sections}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CaseDetailScreen(
                      caseItem: item,
                      onUpdated: () {
                        widget.onDataChanged();
                        _loadMonth();
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (!_loading && !_failed && selectedDak.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'डाक की पेशी / नियत कार्य',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          for (final item in selectedDak)
            Card(
              child: ListTile(
                key: ValueKey('calendar-dak-${item.id}'),
                leading: const Icon(Icons.markunread_mailbox_outlined),
                title: Text('${item.serialNumber} · ${item.title}'),
                subtitle: Text(
                  '${AppConstants.formatDisplayDate(item.effectiveDueDate)} · ${item.category.label}\n${item.status.label}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DakDetailScreen(
                      dakId: item.id!,
                      onDataChanged: () {
                        widget.onDataChanged();
                        _loadMonth();
                      },
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
    return widget.embedded
        ? body
        : Scaffold(
            appBar: AppBar(title: const Text('पेशी कैलेंडर')),
            body: body,
          );
  }
}
