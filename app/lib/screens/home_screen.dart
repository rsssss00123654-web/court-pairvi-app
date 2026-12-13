import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../models/pairvi_task.dart';
import 'pairvi_task_editor_dialog.dart';
import '../utils/notification_helper.dart';
import '../utils/constants.dart';
import 'register_screen.dart';
import '../ui/app_actions.dart';
import '../ui/app_action_tile.dart';
import '../ui/app_fields.dart';

class HomeScreen extends StatefulWidget {
  final ValueChanged<RegisterFilter> onOpenRegister;
  final VoidCallback onAddCase;
  final ValueChanged<CaseModel> onEditCase;
  final VoidCallback onOpenCalendar;
  final VoidCallback onAddWitness;
  final VoidCallback onAddHearingEntry;
  final VoidCallback onSearch;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenPendingSummons;
  final VoidCallback onOpenBackup;
  final VoidCallback? onOpenAi;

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
    required this.onOpenPendingSummons,
    required this.onOpenBackup,
    this.onOpenAi,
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _loading = true;
        _loadError = null;
      });
    try {
      final summary = await DatabaseHelper.instance.getDashboardSummary();
      final tasks = await DatabaseHelper.instance.getPairviTasks(
        limit: _taskPageSize + 1,
      );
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
        SnackBar(
          content: Text('CNR ($cnr) कॉपी हो गया — eCourts खुल रहा है...'),
        ),
      );
    }
    await launchUrl(
      Uri.parse('https://services.ecourts.gov.in/ecourtindia_v6/'),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final colors = Theme.of(context).colorScheme;
    final today = AppConstants.todayYmd();
    final doneCount =
        s?.todayCases.where((c) => c.pairviDoneDate == today).length ?? 0;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('screen-home'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text('आज की पैरवी', style: Theme.of(context).textTheme.titleLarge),
              Text(AppConstants.formatDisplayDate(today),
                  style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
          const SizedBox(height: 8),
          if (_loading)
            const LinearProgressIndicator(
              semanticsLabel: 'मुकदमों की जानकारी लोड हो रही है',
            ),
          if (_loadError != null)
            Card(
              color: colors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s == null ? 'मुकदमों की जानकारी नहीं खुली।' : 'सूची अभी ताज़ा नहीं हुई। पिछली जानकारी दिख रही है।',
                      style: TextStyle(color: colors.onErrorContainer),
                    ),
                    TextButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('फिर कोशिश करें'),
                    ),
                  ],
                ),
              ),
            ),
          if (s != null) ...[
            _summaryCards(s),
            const SizedBox(height: 8),
          ],
          Text('त्वरित कार्य', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _quickActionsSection(),
          const SizedBox(height: 8),
          if (s != null) ...[
            if (s.unknownStatusCount > 0 || s.unknownDateCount > 0)
              Card(
                color: colors.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'जाँचें: ${s.unknownStatusCount} मुकदमों की स्थिति और ${s.unknownDateCount} मुकदमों की अगली तारीख स्पष्ट नहीं है।',
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              'आज की पेशियाँ (${s.todayCases.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (s.todayCases.isNotEmpty)
              Card(
                color: colors.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$doneCount / ${s.todayCases.length} मुकदमों की पैरवी पूरी',
                        style: TextStyle(color: colors.onSecondaryContainer),
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: doneCount / s.todayCases.length,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      const SizedBox(height: 8),
                      const Text('पैरवी हो जाए तो मुकदमे के सामने टिक करें।'),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (s.todayCases.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('आज कोई पेशी तय नहीं है।'),
                ),
              )
            else
              ...s.todayCases.map((c) => _todayChecklistTile(c, today)),
            const SizedBox(height: 8),
            _tasksSection(),
            const SizedBox(height: 8),
            Text(
              'अगले 7 दिन (${s.upcomingCases.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (s.upcomingCases.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('अगले 7 दिन में कोई और पेशी तय नहीं है।'),
                ),
              )
            else
              ...s.upcomingCases.map(_miniCaseTile),
          ],
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const ValueKey('action-calendar.open'),
            onPressed: widget.onOpenCalendar,
            icon: const Icon(Icons.calendar_month),
            label: const Text('पूरा कैलेंडर देखें'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _quickActionsSection() {
    final actions = <(String, VoidCallback)>[
      ('case.create', widget.onAddCase),
      ('case.search', widget.onSearch),
      ('witness.add', widget.onAddWitness),
      ('hearing.add', widget.onAddHearingEntry),
      if (widget.onOpenAi != null) ('ai.open', widget.onOpenAi!),
      ('summons.pending', widget.onOpenPendingSummons),
      ('report.open', widget.onOpenReports),
      ('backup.open', widget.onOpenBackup),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final fontSize = Theme.of(context).textTheme.bodyMedium!.fontSize ?? 14;
        var columns = constraints.maxWidth >= 720
            ? 3
            : constraints.maxWidth >= 320
            ? 2
            : 1;
        if (MediaQuery.textScalerOf(context).scale(fontSize) > 18) columns = 1;
        final minimumWidth = actions
            .map(
              (entry) => AppActionTile.minimumWidth(
                context,
                AppActionRegistry.byId(entry.$1)!,
              ),
            )
            .reduce((previous, width) => previous > width ? previous : width);
        while (columns > 1 &&
            (constraints.maxWidth - (columns - 1) * 8) / columns <
                minimumWidth) {
          columns--;
        }
        final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
        return Wrap(
          key: const ValueKey('home-quick-actions'),
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (id, callback) in actions)
              SizedBox(
                width: width,
                child: AppActionTile(
                  action: AppActionRegistry.byId(id)!,
                  compact: true,
                  highlight: id == 'case.create',
                  onTap: callback,
                  icon: switch (id) {
                    'case.create' => Icons.note_add_outlined,
                    'witness.add' => Icons.person_add_outlined,
                    'hearing.add' => Icons.gavel_outlined,
                    'ai.open' => Icons.auto_awesome_outlined,
                    'case.search' => Icons.search,
                    'summons.pending' => Icons.assignment_late_outlined,
                    'report.open' => Icons.description_outlined,
                    _ => Icons.backup_outlined,
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _summaryCards(DashboardSummary summary) => LayoutBuilder(
    builder: (context, constraints) {
      final colors = Theme.of(context).colorScheme;
      final fontSize = Theme.of(context).textTheme.bodyMedium!.fontSize ?? 14;
      final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
      final columns = constraints.maxWidth >= 680 && scaled <= 20
          ? 4
          : constraints.maxWidth >= 280 && scaled <= 20 ? 2 : 1;
      final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SizedBox(
              width: width,
              child: _kpiCard(
                'कुल मुकदमे',
                '${summary.totalCount}',
                colors.primary,
                () => widget.onOpenRegister(const RegisterFilter()),
              ),
            ),
            SizedBox(
              width: width,
              child: _kpiCard(
                'आज की पेशियाँ',
                '${summary.todayCount}',
                colors.primary,
                () => widget.onOpenRegister(
                  const RegisterFilter(preset: 'today'),
                ),
              ),
            ),
            SizedBox(
              width: width,
              child: _kpiCard(
                'अगले 7 दिन',
                '${summary.next7DaysCount}',
                colors.primary,
                () =>
                    widget.onOpenRegister(const RegisterFilter(preset: 'week')),
              ),
            ),
            SizedBox(
              width: width,
              child: _kpiCard(
                'पिछली तारीख बाकी',
                '${summary.overdueCount}',
                summary.overdueCount == 0 ? colors.primary : colors.error,
                () => widget.onOpenRegister(
                  const RegisterFilter(preset: 'overdue'),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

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
          content: Text(
            reminderReady ? 'कार्य सहेज दिया गया।' : 'कार्य सहेज दिया गया, लेकिन रिमाइंडर सेट नहीं हुआ। Notification अनुमति और समय जाँचें।',
          ),
        ),
      );
    }
  }

  Future<void> _toggleTask(PairviTask task, bool isDone) async {
    final taskId = task.id;
    if (taskId == null) return;

    try {
      final changed = await DatabaseHelper.instance.setPairviTaskDone(
        taskId,
        isDone,
      );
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
        const SnackBar(
          content: Text(
            'कार्य की स्थिति बदल गई, लेकिन रिमाइंडर अपडेट नहीं हो सका।',
          ),
        ),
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
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('हटाएँ'),
          ),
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
        const SnackBar(
          content: Text(
            'कार्य हट गया, लेकिन रिमाइंडर रद्द होने की पुष्टि नहीं हो सकी।',
          ),
        ),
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
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'मेरे कार्य',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('action-task.add'),
                  onPressed: () => _editTask(),
                  icon: const Icon(Icons.add),
                  label: Text(AppActionRegistry.label('task.add')),
                ),
              ],
            ),
            if (_tasks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'अभी कोई कार्य नहीं है। प्राथमिकता और नियत तारीख़ के साथ कार्य जोड़ें।',
                ),
              )
            else
              ..._tasks.map(_taskTile),
            if (_hasMoreTasks)
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  onPressed: _loadingMoreTasks ? null : _loadMoreTasks,
                  icon: _loadingMoreTasks
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.expand_more),
                  label: Text(
                    _loadingMoreTasks ? 'लोड हो रहा है...' : 'और कार्य देखें',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _taskTile(PairviTask task) {
    final priorityLabel = AppFieldRegistry.optionLabel(
      'task_priority',
      task.priority,
    );
    final reminder = task.reminderAtUtc == null
        ? ''
        : ' • अलर्ट ${TimeOfDay.fromDateTime(DateTime.parse(task.reminderAtUtc!).toLocal()).format(context)}';
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            key: ValueKey('task-done-${task.id}'),
            controlAffinity: ListTileControlAffinity.leading,
            value: task.isDone,
            onChanged: (value) => _toggleTask(task, value ?? false),
            title: Text(
              task.title,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                fontWeight: FontWeight.w600,
                decoration: task.isDone ? TextDecoration.lineThrough : null,
              ),
            ),
            subtitle: Text(
              'प्राथमिकता: $priorityLabel · ${AppConstants.formatDisplayDate(task.dueDate)}$reminder',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton.icon(
                  key: ValueKey('task-edit-${task.id}'),
                  onPressed: () => _editTask(task),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('बदलें'),
                ),
                TextButton.icon(
                  key: ValueKey('task-delete-${task.id}'),
                  onPressed: () => _deleteTask(task),
                  icon: Icon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  label: const Text('हटाएँ'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiCard(
    String title,
    String value,
    Color color,
    VoidCallback onTap,
  ) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _todayChecklistTile(CaseModel c, String today) {
    final done = c.pairviDoneDate == today;
    return Card(
      color: done ? Theme.of(context).colorScheme.secondaryContainer : null,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Checkbox(
          semanticLabel: 'मुकदमा ${c.mukadmaNo} की पैरवी पूरी',
          value: done,
          onChanged: (_) => _toggleDone(c),
        ),
        title: Text(
          c.parties,
          style: Theme.of(context).textTheme.bodyMedium!.copyWith(
            fontWeight: FontWeight.w600,
            decoration: done ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(
          '${c.courtName} • मुकदमा ${c.mukadmaNo} • ${c.sections}\nकार्यवाही: ${AppFieldRegistry.optionLabel('stage', c.caseStage)}${done ? ' • ✓ पैरवी पूर्ण' : ''}',
        ),
        trailing: c.cnrNo.isNotEmpty
            ? IconButton(
                tooltip: 'eCourts लाइव स्टेटस',
                icon: Icon(
                  Icons.public,
                  color: Theme.of(context).colorScheme.primary,
                ),
                onPressed: () => _openEcourts(c.cnrNo),
              )
            : const Icon(Icons.chevron_right, size: 18),
        onTap: () => widget.onEditCase(c),
      ),
    );
  }

  Widget _miniCaseTile(CaseModel item) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      key: ValueKey('home-upcoming-${item.id}'),
      minVerticalPadding: 8,
      title: Text(
        item.parties,
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${AppConstants.formatDisplayDate(item.nextDate)} · ${item.courtName}\nमुकदमा ${item.mukadmaNo} · ${item.sections}\nकार्यवाही: ${AppFieldRegistry.optionLabel('stage', item.caseStage)}',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => widget.onEditCase(item),
    ),
  );
}
