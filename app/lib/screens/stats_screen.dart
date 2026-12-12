import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../ui/app_fields.dart';
import 'register_screen.dart';

class StatsScreen extends StatefulWidget {
  final ValueChanged<RegisterFilter> onSelectFilter;
  const StatsScreen({super.key, required this.onSelectFilter});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  List<StatItem> _byCourt = [];
  List<StatItem> _byStage = [];
  List<StatItem> _byCategory = [];
  List<StatItem> _byYear = [];
  List<StatItem> _byDisposal = [];
  List<StatItem> _byCustody = [];
  List<StatItem> _bySummon = [];
  List<StatItem> _byOfficer = [];
  int _totalCases = 0;
  bool _loading = true, _failed = false;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final db = DatabaseHelper.instance;
      final all = await db.getAllCases();
      final res = await Future.wait([
        db.getGroupedCounts('court_name'),
        db.getGroupedCounts('case_stage'),
        db.getGroupedCounts('file_category'),
        db.getGroupedCounts('year'),
        db.getGroupedCounts('disposal_status'),
        db.getGroupedCounts('custody_status'),
        db.getGroupedCounts('summon_status'),
        db.getGroupedCounts('prosecution_officer'),
      ]);
      if (!mounted) return;
      setState(() {
        _totalCases = all.length;
        _byCourt = res[0];
        _byStage = res[1];
        _byCategory = res[2];
        _byYear = res[3];
        _byDisposal = res[4];
        _byCustody = res[5];
        _bySummon = res[6];
        _byOfficer = res[7];
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed)
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('मुकदमों का सार नहीं खुला।'),
              OutlinedButton.icon(
                onPressed: _loadStats,
                icon: const Icon(Icons.refresh),
                label: const Text('फिर कोशिश करें'),
              ),
            ],
          ),
        ),
      );
    final colors = Theme.of(context).colorScheme;
    final conv = _byDisposal
        .where((e) => e.label == 'सज़ा (Conviction)')
        .fold<int>(0, (s, e) => s + e.count);
    final acq = _byDisposal
        .where((e) => e.label == 'दोषमुक्ति (Acquittal)')
        .fold<int>(0, (s, e) => s + e.count);
    final rate = (conv + acq) > 0 ? ((conv / (conv + acq)) * 100).round() : 0;

    return RefreshIndicator(
      onRefresh: _loadStats,
      child: ListView(
        key: const ValueKey('screen-statistics'),
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'सज़ा दर',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$rate%',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  Text(
                    '${conv + acq} सज़ा / दोषमुक्ति वाले परिणामों में $conv सज़ा',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'कुल मुकदमे: $_totalCases',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _card(
            'न्यायालय के अनुसार',
            _byCourt,
            (l) => widget.onSelectFilter(RegisterFilter(courtName: l)),
          ),
          _card(
            'कार्यवाही के अनुसार',
            _byStage,
            (l) => widget.onSelectFilter(RegisterFilter(caseStage: l)),
            field: 'stage',
          ),
          _card(
            'फ़ाइल की श्रेणी के अनुसार',
            _byCategory,
            (l) => widget.onSelectFilter(RegisterFilter(fileCategory: l)),
            field: 'file_category',
          ),
          _card(
            'समन की स्थिति के अनुसार',
            _bySummon,
            (l) => widget.onSelectFilter(RegisterFilter(summonStatus: l)),
            field: 'summon_status',
          ),
          _card(
            'अभियोजन अधिकारी के अनुसार',
            _byOfficer,
            (l) => widget.onSelectFilter(
              RegisterFilter(search: l == 'अनिर्दिष्ट' ? '' : l),
            ),
          ),
          _card(
            'निस्तारण के अनुसार',
            _byDisposal,
            (l) => widget.onSelectFilter(RegisterFilter(disposalStatus: l)),
          ),
          _card(
            'अभियुक्त की स्थिति के अनुसार',
            _byCustody,
            (l) => widget.onSelectFilter(RegisterFilter(custodyStatus: l)),
          ),
          _card(
            'वर्ष के अनुसार',
            _byYear,
            (l) => widget.onSelectFilter(RegisterFilter(year: int.tryParse(l))),
          ),
        ],
      ),
    );
  }

  Widget _card(
    String title,
    List<StatItem> items,
    ValueChanged<String> onTap, {
    String? field,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const Divider(),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('अभी कोई डेटा दर्ज नहीं है।'),
            ),
          ...items.map(
            (item) => ListTile(
              minVerticalPadding: 14,
              contentPadding: EdgeInsets.zero,
              title: Text(
                field == null
                    ? item.label
                    : AppFieldRegistry.optionLabel(field, item.label),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              trailing: Chip(label: Text('${item.count}')),
              onTap: () => onTap(item.label),
            ),
          ),
        ],
      ),
    ),
  );
}
