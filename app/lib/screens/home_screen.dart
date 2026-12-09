import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../utils/constants.dart';
import 'register_screen.dart';

class HomeScreen extends StatefulWidget {
  final ValueChanged<RegisterFilter> onOpenRegister;
  final VoidCallback onAddCase;
  final ValueChanged<CaseModel> onEditCase;
  final VoidCallback onOpenCalendar;

  const HomeScreen({
    super.key,
    required this.onOpenRegister,
    required this.onAddCase,
    required this.onEditCase,
    required this.onOpenCalendar,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DashboardSummary? _summary;
  bool _loading = true;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _loadError = null; });
    try {
      final summary = await DatabaseHelper.instance.getDashboardSummary();
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  Future<void> _toggleDone(CaseModel c) async {
    if (c.id == null) return;
    final today = AppConstants.todayYmd();
    final isDone = c.pairviDoneDate == today;
    await DatabaseHelper.instance.togglePairviDone(c.id!, isDone ? '' : today);
    _load();
  }

  Future<void> _openEcourts(String cnr) async {
    await Clipboard.setData(ClipboardData(text: cnr));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CNR ($cnr) कॉपी हो गया — eCourts खुल रहा है...')),
      );
    }
    await launchUrl(Uri.parse('https://services.ecourts.gov.in/ecourtindia_v6/'), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _summary == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null && _summary == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 36),
              const SizedBox(height: 8),
              const Text('डैशबोर्ड डेटा लोड नहीं हो सका।'),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('दोबारा प्रयास करें'),
              ),
            ],
          ),
        ),
      );
    }
    if (_summary == null) return const SizedBox.shrink();
    final s = _summary!;
    final today = AppConstants.todayYmd();
    final doneCount = s.todayCases.where((c) => c.pairviDoneDate == today).length;
    final progress = s.todayCases.isEmpty ? 0.0 : doneCount / s.todayCases.length;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (s.todayCases.isNotEmpty)
            Card(
              color: Colors.green.shade50,
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('आज की पैरवी चेकलिस्ट', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        Text('$doneCount / ${s.todayCases.length} पूर्ण', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade800)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: progress, minHeight: 8, borderRadius: BorderRadius.circular(6)),
                  ],
                ),
              ),
            ),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.55,
            children: [
              _kpiCard('कुल मुकदमे', '${s.totalCount}', AppConstants.accentColor, () => widget.onOpenRegister(const RegisterFilter())),
              _kpiCard('आज की नियत तारीख़', '${s.todayCount}', Colors.red.shade700, () => widget.onOpenRegister(const RegisterFilter(preset: 'today'))),
              _kpiCard('आने वाले 7 दिन', '${s.next7DaysCount}', Colors.orange.shade800, () => widget.onOpenRegister(const RegisterFilter(preset: 'week'))),
              _kpiCard('पिछली तारीख़ (शेष)', '${s.overdueCount}', Colors.purple.shade700, () => widget.onOpenRegister(const RegisterFilter(preset: 'overdue'))),
            ],
          ),
          if (s.unknownStatusCount > 0 || s.unknownDateCount > 0)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'जाँच आवश्यक — अनिर्दिष्ट निस्तारण स्थिति: ${s.unknownStatusCount} • '
                  'अनिर्दिष्ट/अमान्य अगली तारीख़: ${s.unknownDateCount}',
                  style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                ),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.onOpenCalendar,
            icon: const Icon(Icons.calendar_month),
            label: const Text('मासिक सुनवाई कैलेंडर देखें (Monthly Calendar)'),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('आज के मुकदमे (${s.todayCases.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              FilledButton.icon(onPressed: widget.onAddCase, icon: const Icon(Icons.add, size: 18), label: const Text('नया केस जोड़ें')),
            ],
          ),
          const SizedBox(height: 8),
          if (s.todayCases.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('आज की नियत तारीख़ वाला कोई मुकदमा नहीं है।')))
          else
            ...s.todayCases.map((c) => _todayChecklistTile(c, today)),
          const SizedBox(height: 16),
          Text('आने वाले 7 दिनों के मुकदमे (${s.upcomingCases.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (s.upcomingCases.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('आने वाले 7 दिनों में कोई अन्य मुकदमा नियत नहीं है।')))
          else
            ...s.upcomingCases.map((c) => _miniCaseTile(c)),
        ],
      ),
    );
  }

  Widget _kpiCard(String title, String value, Color color, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(value, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: color)),
              ],
            ),
          ),
        ),
      );

  Widget _todayChecklistTile(CaseModel c, String today) {
    final done = c.pairviDoneDate == today;
    return Card(
      color: done ? Colors.green.shade50 : null,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Checkbox(value: done, onChanged: (_) => _toggleDone(c)),
        title: Text(
          c.parties,
          style: TextStyle(fontWeight: FontWeight.bold, decoration: done ? TextDecoration.lineThrough : null),
        ),
        subtitle: Text('${c.courtName} • मुकदमा ${c.mukadmaNo} • ${c.sections}\nस्टेज: ${c.caseStage}${done ? ' • ✓ पैरवी पूर्ण' : ''}'),
        isThreeLine: true,
        trailing: c.cnrNo.isNotEmpty
            ? IconButton(
                tooltip: 'eCourts लाइव स्टेटस',
                icon: const Icon(Icons.public, color: AppConstants.accentColor),
                onPressed: () => _openEcourts(c.cnrNo),
              )
            : const Icon(Icons.chevron_right, size: 18),
        onTap: () => widget.onEditCase(c),
      ),
    );
  }

  Widget _miniCaseTile(CaseModel c) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          title: Text(c.parties, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text('${c.courtName} • मुकदमा ${c.mukadmaNo} • ${c.sections}\nस्टेज: ${c.caseStage}'),
          isThreeLine: true,
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(AppConstants.formatDisplayDate(c.nextDate), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              const SizedBox(height: 4),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
          onTap: () => widget.onEditCase(c),
        ),
      );
}
