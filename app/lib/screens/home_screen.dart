import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/pairvi_task.dart';
import '../models/recent_activity_item.dart';
import 'pairvi_task_editor_dialog.dart';
import '../utils/notification_helper.dart';
import '../utils/constants.dart';
import 'register_screen.dart';

class HomeScreen extends StatefulWidget {
  final ValueChanged<RegisterFilter> onOpenRegister;
  final VoidCallback onAddCase;
  final ValueChanged<CaseModel> onEditCase;
  final VoidCallback onOpenCalendar;
  final VoidCallback onAddWitness;
  final VoidCallback onAddHearingEntry;
  final VoidCallback onSearch;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenBackup;

  const HomeScreen({
    super.key,
    required this.onOpenRegister,
    required this.onAddCase,
    required this.onEditCase,
    required this.onOpenCalendar,
    required this.onAddWitness,
    required this.onAddHearingEntry,
    required this.onSearch,
    required this.onOpenReports,
    required this.onOpenBackup,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DashboardSummary? _summary;
  List<PairviTask> _tasks = [];
  static const int _taskPageSize = 40;
  bool _hasMoreTasks = false;
  bool _loadingMoreTasks = false;
  bool _loading = true;
  Object? _loadError;
  List<RecentActivityItem> _recentActivity = [];
  static const int _recentActivityLimit = 8;
  bool _loadingRecentActivity = true;
  bool _recentActivityUnavailable = false;
  int _recentActivityLoadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _loadError = null; });
    final activityLoad = _loadRecentActivity();
    try {
      final summary = await DatabaseHelper.instance.getDashboardSummary();
      final tasks = await DatabaseHelper.instance.getPairviTasks(limit: _taskPageSize + 1);
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _hasMoreTasks = tasks.length > _taskPageSize;
        _tasks = tasks.take(_taskPageSize).toList();
        _loadingMoreTasks = false;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingMoreTasks = false;
        _loading = false;
        _loadError = error;
      });
    } finally {
      await activityLoad;
    }
  }

  Future<void> _loadRecentActivity() async {
    final generation = ++_recentActivityLoadGeneration;
    if (mounted) {
      setState(() {
        _loadingRecentActivity = true;
        _recentActivityUnavailable = false;
      });
    }

    try {
      final events = await DatabaseHelper.instance.getAuditEvents(
        limit: _recentActivityLimit,
      );
      final activity = events
          .map(RecentActivityItem.fromAuditEvent)
          .toList(growable: false);
      if (!mounted || generation != _recentActivityLoadGeneration) return;
      setState(() {
        _recentActivity = activity;
        _loadingRecentActivity = false;
        _recentActivityUnavailable = false;
      });
    } catch (_) {
      if (!mounted || generation != _recentActivityLoadGeneration) return;
      setState(() {
        _loadingRecentActivity = false;
        _recentActivityUnavailable = true;
      });
    }
  }

  Future<void> _loadMoreTasks() async {
    if (_loadingMoreTasks || !_hasMoreTasks) return;
    setState(() => _loadingMoreTasks = true);
    try {
      final next = await DatabaseHelper.instance.getPairviTasks(
        limit: _taskPageSize + 1,
        offset: _tasks.length,
      );
      if (!mounted) return;
      setState(() {
        _tasks = [..._tasks, ...next.take(_taskPageSize)];
        _hasMoreTasks = next.length > _taskPageSize;
        _loadingMoreTasks = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingMoreTasks = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('अगले कार्य लोड नहीं हो सके: $error')),
      );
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
          _quickActionsSection(),
          const SizedBox(height: 12),
          _tasksSection(),
          const SizedBox(height: 12),
          _recentActivitySection(),
          const SizedBox(height: 12),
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

  Widget _quickActionsSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'त्वरित कार्यवाही',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: widget.onAddCase,
                  icon: const Icon(Icons.note_add_outlined, size: 18),
                  label: const Text('नया मुकदमा'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onAddWitness,
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                  label: const Text('गवाह जोड़ें'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onAddHearingEntry,
                  icon: const Icon(Icons.gavel_outlined, size: 18),
                  label: const Text('सुनवाई दर्ज करें'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onSearch,
                  icon: const Icon(Icons.search, size: 18),
                  label: const Text('खोजें'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onOpenReports,
                  icon: const Icon(Icons.description_outlined, size: 18),
                  label: const Text('रिपोर्ट'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onOpenBackup,
                  icon: const Icon(Icons.backup_outlined, size: 18),
                  label: const Text('बैकअप'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTask([PairviTask? task]) async {
    final draft = await showDialog<PairviTaskDraft>(
      context: context,
      builder: (_) => PairviTaskEditorDialog(task: task),
    );
    if (!mounted || draft == null) return;

    late final int taskId;
    try {
      if (task?.id == null) {
        taskId = await DatabaseHelper.instance.addPairviTask(
          title: draft.title,
          priority: draft.priority,
          dueDate: draft.dueDate,
          reminderAtUtc: draft.reminderAtUtc,
        );
      } else {
        final changed = await DatabaseHelper.instance.updatePairviTask(
          id: task!.id!,
          title: draft.title,
          priority: draft.priority,
          dueDate: draft.dueDate,
          reminderAtUtc: draft.reminderAtUtc,
        );
        if (changed != 1) throw StateError('कार्य रिकॉर्ड नहीं मिला।');
        taskId = task.id!;
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('कार्य सहेजा नहीं जा सका: $error')),
        );
      }
      return;
    }

    var reminderReady = true;
    try {
      if (task?.isDone == true || draft.reminderAtUtc == null) {
        await NotificationHelper.cancelTaskReminder(taskId);
      } else {
        reminderReady = await NotificationHelper.scheduleTaskReminder(
          taskId: taskId,
          taskTitle: draft.title,
          reminderAtUtc: DateTime.parse(draft.reminderAtUtc!),
        );
      }
    } catch (_) {
      reminderReady = false;
    }
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(reminderReady
              ? 'कार्य सहेज दिया गया।'
              : 'कार्य सहेज दिया गया, लेकिन रिमाइंडर सेट नहीं हुआ। Notification अनुमति और समय जाँचें।'),
        ),
      );
    }
  }

  Future<void> _toggleTask(PairviTask task, bool isDone) async {
    final taskId = task.id;
    if (taskId == null) return;

    try {
      final changed = await DatabaseHelper.instance.setPairviTaskDone(taskId, isDone);
      if (changed != 1) throw StateError('कार्य रिकॉर्ड नहीं मिला।');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('कार्य की स्थिति अपडेट नहीं हुई: $error')),
        );
      }
      return;
    }

    var reminderReady = true;
    try {
      if (isDone || task.reminderAtUtc == null) {
        await NotificationHelper.cancelTaskReminder(taskId);
      } else {
        reminderReady = await NotificationHelper.scheduleTaskReminder(
          taskId: taskId,
          taskTitle: task.title,
          reminderAtUtc: DateTime.parse(task.reminderAtUtc!),
        );
      }
    } catch (_) {
      reminderReady = false;
    }

    await _load();
    if (mounted && !reminderReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('कार्य की स्थिति बदल गई, लेकिन रिमाइंडर अपडेट नहीं हो सका।')),
      );
    }
  }

  Future<void> _deleteTask(PairviTask task) async {
    if (task.id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('कार्य हटाएँ?'),
        content: const Text('यह कार्य और इसका रिमाइंडर हट जाएगा।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द करें')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('हटाएँ')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final deleted = await DatabaseHelper.instance.deletePairviTask(task.id!);
      if (deleted != 1) throw StateError('कार्य रिकॉर्ड नहीं मिला।');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('कार्य हटाया नहीं जा सका: $error')),
        );
      }
      return;
    }

    var reminderCancelled = true;
    try {
      await NotificationHelper.cancelTaskReminder(task.id!);
    } catch (_) {
      reminderCancelled = false;
    }
    await _load();
    if (mounted && !reminderCancelled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('कार्य हट गया, लेकिन रिमाइंडर रद्द होने की पुष्टि नहीं हो सकी।')),
      );
    }
  }

  Widget _tasksSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'मेरे कार्य',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _editTask(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('कार्य जोड़ें'),
                ),
              ],
            ),
            if (_tasks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('अभी कोई कार्य नहीं है। प्राथमिकता और नियत तारीख़ के साथ कार्य जोड़ें।'),
              )
            else
              ..._tasks.map(_taskTile),
            if (_hasMoreTasks)
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  onPressed: _loadingMoreTasks ? null : _loadMoreTasks,
                  icon: _loadingMoreTasks
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.expand_more),
                  label: Text(_loadingMoreTasks ? 'लोड हो रहा है...' : 'और कार्य देखें'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _taskTile(PairviTask task) {
    final priorityLabel = switch (task.priority) {
      'high' => 'उच्च',
      'low' => 'सामान्य',
      _ => 'मध्यम',
    };
    final reminder = task.reminderAtUtc == null
        ? ''
        : ' • अलर्ट ${TimeOfDay.fromDateTime(DateTime.parse(task.reminderAtUtc!).toLocal()).format(context)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Checkbox(
        value: task.isDone,
        onChanged: (value) => _toggleTask(task, value ?? false),
      ),
      title: Text(
        task.title,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          decoration: task.isDone ? TextDecoration.lineThrough : null,
          color: task.isDone ? Colors.grey : null,
        ),
      ),
      subtitle: Text(
        '$priorityLabel प्राथमिकता • नियत: ${AppConstants.formatDisplayDate(task.dueDate)}$reminder',
      ),
      trailing: Wrap(
        spacing: 0,
        children: [
          IconButton(
            tooltip: 'संपादित करें',
            visualDensity: VisualDensity.compact,
            onPressed: () => _editTask(task),
            icon: const Icon(Icons.edit_outlined, size: 19),
          ),
          IconButton(
            tooltip: 'हटाएँ',
            visualDensity: VisualDensity.compact,
            onPressed: () => _deleteTask(task),
            icon: const Icon(Icons.delete_outline, size: 19),
          ),
        ],
      ),
    );
  }

  Widget _recentActivitySection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'हाल की गतिविधियाँ',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'गतिविधियाँ रीफ्रेश करें',
                  visualDensity: VisualDensity.compact,
                  onPressed: _loadingRecentActivity ? null : _loadRecentActivity,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              ],
            ),
            if (_loadingRecentActivity && _recentActivity.isEmpty)
              const LinearProgressIndicator()
            else if (_recentActivityUnavailable)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('हाल की गतिविधियाँ लोड नहीं हो सकीं।'),
                    ),
                    TextButton(
                      onPressed: _loadingRecentActivity
                          ? null
                          : _loadRecentActivity,
                      child: const Text('पुनः प्रयास'),
                    ),
                  ],
                ),
              )
            else if (_recentActivity.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('अभी तक कोई गतिविधि दर्ज नहीं है।'),
              )
            else ...[
              if (_loadingRecentActivity)
                const LinearProgressIndicator(minHeight: 2),
              for (var index = 0; index < _recentActivity.length; index++) ...[
                ListTile(
                  key: ValueKey(
                    'recent-activity-${_recentActivity[index].id ?? index}',
                  ),
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _recentActivityIcon(_recentActivity[index].category),
                    size: 20,
                  ),
                  title: Text(
                    _recentActivity[index].label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_recentActivity[index].timestampLabel),
                ),
                if (index < _recentActivity.length - 1)
                  const Divider(height: 1),
              ],
            ],
          ],
        ),
      ),
    );
  }

  IconData _recentActivityIcon(String category) => switch (category) {
        'case' => Icons.folder_outlined,
        'hearing' => Icons.gavel_outlined,
        'witness' => Icons.people_outline,
        'document' => Icons.description_outlined,
        'task' => Icons.check_circle_outline,
        'backup' => Icons.backup_outlined,
        'settings' => Icons.settings_outlined,
        _ => Icons.history,
      };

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
