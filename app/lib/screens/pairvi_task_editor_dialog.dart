import 'package:flutter/material.dart';

import '../models/pairvi_task.dart';
import '../utils/constants.dart';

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

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    final now = DateTime.now();
    _titleController = TextEditingController(text: task?.title ?? '');
    _priority = task?.priority ?? 'normal';
    _dueDate = DateTime.tryParse(task?.dueDate ?? '') ?? DateTime(now.year, now.month, now.day);
    final savedReminder = DateTime.tryParse(task?.reminderAtUtc ?? '');
    _reminderEnabled = savedReminder != null;
    _reminderDateTime = savedReminder?.toLocal() ??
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
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _dueDate = picked);
  }

  Future<void> _pickReminderDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _reminderDateTime.isBefore(DateTime(today.year, today.month, today.day))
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
    final title = _titleController.text.trim();
    if (title.isEmpty || title.length > 120) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('कार्य का नाम 1 से 120 अक्षरों के बीच लिखें।')),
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
      title: Text(widget.task == null ? 'नया कार्य जोड़ें' : 'कार्य संपादित करें'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _titleController,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'कार्य का नाम',
              hintText: 'जैसे: सुनवाई की तैयारी',
            ),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            value: _priority,
            decoration: const InputDecoration(labelText: 'प्राथमिकता'),
            items: const [
              DropdownMenuItem(value: 'high', child: Text('उच्च')),
              DropdownMenuItem(value: 'normal', child: Text('मध्यम')),
              DropdownMenuItem(value: 'low', child: Text('सामान्य')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _priority = value);
            },
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _pickDueDate,
            icon: const Icon(Icons.event),
            label: Text('नियत तारीख़: ${AppConstants.formatDisplayDate(AppConstants.toYmd(_dueDate))}'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('इस कार्य का रिमाइंडर लगाएँ'),
            value: _reminderEnabled,
            onChanged: (value) => setState(() => _reminderEnabled = value),
          ),
          if (_reminderEnabled)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: _pickReminderDate,
                  icon: const Icon(Icons.calendar_today),
                  label: Text(AppConstants.formatDisplayDate(AppConstants.toYmd(_reminderDateTime))),
                ),
                OutlinedButton.icon(
                  onPressed: _pickReminderTime,
                  icon: const Icon(Icons.access_time),
                  label: Text(TimeOfDay.fromDateTime(_reminderDateTime).format(context)),
                ),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('रद्द करें'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('सहेजें'),
        ),
      ],
    );
  }
}
