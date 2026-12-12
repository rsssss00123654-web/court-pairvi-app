import 'package:flutter/material.dart';

import '../models/pairvi_task.dart';
import '../services/pairvi_ai.dart';
import '../ui/app_choices.dart';
import '../ui/app_fields.dart';
import '../utils/constants.dart';
import 'pairvi_ai_form.dart';

class PairviTaskEditorDialog extends StatefulWidget {
  final PairviTask? task;

  const PairviTaskEditorDialog({super.key, this.task});

  @override
  State<PairviTaskEditorDialog> createState() => _PairviTaskEditorDialogState();
}

class _PairviTaskEditorDialogState extends State<PairviTaskEditorDialog> {
  late final TextEditingController _titleController;
  late String _priority;
  late DateTime _dueDate;
  late DateTime _reminderDateTime;
  late bool _reminderEnabled;
  bool _aiBusy = false;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    final now = DateTime.now();
    _titleController = TextEditingController(text: task?.title ?? '');
    _priority = task?.priority ?? 'normal';
    _dueDate =
        DateTime.tryParse(task?.dueDate ?? '') ??
        DateTime(now.year, now.month, now.day);
    final savedReminder = DateTime.tryParse(task?.reminderAtUtc ?? '');
    _reminderEnabled = savedReminder != null;
    _reminderDateTime =
        savedReminder?.toLocal() ??
        DateTime(_dueDate.year, _dueDate.month, _dueDate.day, 9);
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null && mounted) setState(() => _dueDate = picked);
  }

  Future<void> _fillWithAi() async {
    if (_aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      final selection = await requestPairviFormDraft(
        context,
        form: PairviAiForm.task,
        currentValues: {
          'task_title': _titleController.text,
          'task_priority': _priority,
          'task_due_date': AppConstants.toYmd(_dueDate),
        },
      );
      if (!mounted || selection == null) return;
      final values = selection.selected;
      final title = values.value('task_title');
      final priority = values.value('task_priority');
      final dueDate = DateTime.tryParse(values.value('task_due_date'));
      setState(() {
        if (title.isNotEmpty && title.length <= 120) {
          _titleController.text = title;
        }
        if (const {'high', 'normal', 'low'}.contains(priority)) {
          _priority = priority;
        }
        if (dueDate != null && dueDate.year >= 2000 && dueDate.year <= 2100) {
          _dueDate = dueDate;
        }
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('AI प्रस्ताव नहीं खुला। फिर प्रयास करें।'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  Future<void> _pickReminderDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate:
          _reminderDateTime.isBefore(
            DateTime(today.year, today.month, today.day),
          )
          ? DateTime(today.year, today.month, today.day)
          : _reminderDateTime,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _reminderDateTime = DateTime(
        selected.year,
        selected.month,
        selected.day,
        _reminderDateTime.hour,
        _reminderDateTime.minute,
      );
    });
  }

  Future<void> _pickReminderTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_reminderDateTime),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _reminderDateTime = DateTime(
        _reminderDateTime.year,
        _reminderDateTime.month,
        _reminderDateTime.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  void _save() {
    if (_aiBusy) return;
    final title = _titleController.text.trim();
    if (title.isEmpty || title.length > 120) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('कार्य का नाम 1 से 120 अक्षरों के बीच लिखें।'),
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      PairviTaskDraft(
        title: title,
        priority: _priority,
        dueDate: AppConstants.toYmd(_dueDate),
        reminderAtUtc: _reminderEnabled
            ? _reminderDateTime.toUtc().toIso8601String()
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.task == null ? 'नया कार्य जोड़ें' : 'कार्य संपादित करें',
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('task-ai-fill'),
            onPressed: _aiBusy ? null : _fillWithAi,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('AI से भरें'),
          ),
          const Text(
            'कार्य लिखें या AI की मदद लें। याद दिलाने का समय नीचे चुनें।',
          ),
          if (_aiBusy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('task.title'),
            enabled: !_aiBusy,
            controller: _titleController,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'कार्य का नाम',
              hintText: 'जैसे: सुनवाई की तैयारी',
            ),
          ),
          const SizedBox(height: 8),
          AppChoiceGroup<String>(
            id: 'task.priority',
            label: 'कितना ज़रूरी है?',
            value: _priority,
            options: PairviAiRegistry.priorityLabels.entries
                .map(
                  (entry) => AppChoiceOption(
                    value: entry.key,
                    label: AppFieldRegistry.optionLabel(
                      'task_priority',
                      entry.key,
                    ),
                  ),
                )
                .toList(),
            onChanged: _aiBusy
                ? null
                : (value) {
                    if (value != null) setState(() => _priority = value);
                  },
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('task.due_date'),
            onPressed: _aiBusy ? null : _pickDueDate,
            icon: const Icon(Icons.event),
            label: Text(
              'कब तक करना है: ${AppConstants.formatDisplayDate(AppConstants.toYmd(_dueDate))}',
            ),
          ),
          AppMultiChoiceGroup<String>(
            id: 'task.reminder',
            label: 'याद दिलाएँ',
            options: const [
              AppChoiceOption(
                value: 'enabled',
                label: 'इस कार्य की याद दिलाएँ',
              ),
            ],
            values: _reminderEnabled ? const {'enabled'} : const {},
            onChanged: _aiBusy
                ? null
                : (values) => setState(
                    () => _reminderEnabled = values.contains('enabled'),
                  ),
          ),
          if (_reminderEnabled)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('task.reminder_date'),
                  onPressed: _aiBusy ? null : _pickReminderDate,
                  icon: const Icon(Icons.calendar_today),
                  label: Text(
                    'तारीख: ${AppConstants.formatDisplayDate(AppConstants.toYmd(_reminderDateTime))}',
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('task.reminder_time'),
                  onPressed: _aiBusy ? null : _pickReminderTime,
                  icon: const Icon(Icons.access_time),
                  label: Text(
                    'समय: ${TimeOfDay.fromDateTime(_reminderDateTime).format(context)}',
                  ),
                ),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _aiBusy ? null : () => Navigator.pop(context),
          child: const Text('रद्द करें'),
        ),
        FilledButton(
          key: const ValueKey('task-save'),
          onPressed: _aiBusy ? null : _save,
          child: const Text('सुरक्षित करें'),
        ),
      ],
    );
  }
}
