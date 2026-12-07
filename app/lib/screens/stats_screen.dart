import 'package:flutter/material.dart';
import '../database/database_helper.dart';
import '../utils/constants.dart';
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
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() => _loading = true);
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
      // Never hang spinner on any DB error
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final conv = _byDisposal.where((e) => e.label == 'सज़ा (Conviction)').fold<int>(0, (s, e) => s + e.count);
    final acq = _byDisposal.where((e) => e.label == 'दोषमुक्ति (Acquittal)').fold<int>(0, (s, e) => s + e.count);
    final rate = (conv + acq) > 0 ? ((conv / (conv + acq)) * 100).round() : 0;

    return RefreshIndicator(
      onRefresh: _loadStats,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            color: AppConstants.primaryColor,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('सज़ा दर (Conviction Rate)', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text('कुल मुकदमे: $_totalCases', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                    ],
                  ),
                  Text('$rate% ($conv/${conv + acq})', style: const TextStyle(color: Colors.greenAccent, fontSize: 22, fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _card('न्यायालय-वार (Court-wise)', _byCourt, (l) => widget.onSelectFilter(RegisterFilter(courtName: l))),
          _card('केस स्टेज-वार (Stage-wise)', _byStage, (l) => widget.onSelectFilter(RegisterFilter(caseStage: l))),
          _card('फ़ाइल श्रेणी-वार (File Category)', _byCategory, (l) => widget.onSelectFilter(RegisterFilter(fileCategory: l))),
          _card('समन स्टेटस-वार (Summon Status)', _bySummon, (l) => widget.onSelectFilter(RegisterFilter(search: l == 'अनिर्दिष्ट' ? '' : l))),
          _card('अभियोजन अधिकारी-वार (Officer-wise)', _byOfficer, (l) => widget.onSelectFilter(RegisterFilter(search: l == 'अनिर्दिष्ट' ? '' : l))),
          _card('निस्तारण स्थिति (Conviction / Acquittal)', _byDisposal, (l) => widget.onSelectFilter(RegisterFilter(disposalStatus: l))),
          _card('अभियुक्त स्थिति (Custody)', _byCustody, (l) => widget.onSelectFilter(RegisterFilter(custodyStatus: l))),
          _card('वर्ष-वार (Year-wise)', _byYear, (l) => widget.onSelectFilter(RegisterFilter(year: int.tryParse(l)))),
        ],
      ),
    );
  }

  Widget _card(String title, List<StatItem> items, ValueChanged<String> onTap) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const Divider(),
              if (items.isEmpty)
                const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('अभी कोई डेटा दर्ज नहीं है।')),
              ...items.map((item) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    trailing: Chip(label: Text('${item.count}')),
                    onTap: () => onTap(item.label),
                  )),
            ],
          ),
        ),
      );
}
