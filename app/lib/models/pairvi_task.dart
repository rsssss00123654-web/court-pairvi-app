class PairviTask {
  final int? id;
  final String title;
  final String priority;
  final String dueDate;
  final bool isDone;
  final String? reminderAtUtc;
  final String createdAtUtc;
  final String updatedAtUtc;

  const PairviTask({
    this.id,
    required this.title,
    required this.priority,
    required this.dueDate,
    this.isDone = false,
    this.reminderAtUtc,
    this.createdAtUtc = '',
    this.updatedAtUtc = '',
  });

  factory PairviTask.fromMap(Map<String, Object?> map) {
    final rawDone = map['is_done'];
    return PairviTask(
      id: map['id'] as int?,
      title: (map['title'] ?? '').toString(),
      priority: (map['priority'] ?? 'normal').toString(),
      dueDate: (map['due_date'] ?? '').toString(),
      isDone: rawDone == 1 || rawDone == true,
      reminderAtUtc: map['reminder_at_utc']?.toString(),
      createdAtUtc: (map['created_at_utc'] ?? '').toString(),
      updatedAtUtc: (map['updated_at_utc'] ?? '').toString(),
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'priority': priority,
        'due_date': dueDate,
        'is_done': isDone ? 1 : 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': createdAtUtc,
        'updated_at_utc': updatedAtUtc,
      };
}

class PairviTaskDraft {
  final String title;
  final String priority;
  final String dueDate;
  final String? reminderAtUtc;

  const PairviTaskDraft({
    required this.title,
    required this.priority,
    required this.dueDate,
    this.reminderAtUtc,
  });
}
