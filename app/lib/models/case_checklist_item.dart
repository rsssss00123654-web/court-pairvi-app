/// A case-linked hearing-preparation checklist item stored in the encrypted register.
class CaseChecklistItem {
  final int? id;
  final int caseId;
  final String title;
  final bool isDone;
  final int sortOrder;
  final String createdAtUtc;
  final String updatedAtUtc;

  const CaseChecklistItem({
    this.id,
    required this.caseId,
    required this.title,
    this.isDone = false,
    this.sortOrder = 0,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  static const List<String> defaultTitles = [
    'पिछली सुनवाई का आदेश / निर्देश देखें',
    'केस फाइल और आवश्यक दस्तावेज़ सत्यापित करें',
    'गवाह और समन की स्थिति जाँचें',
    'अगली कार्यवाही के लिए आवश्यक तैयारी करें',
    'अगली तारीख़ और केस स्टेज की पुष्टि करें',
  ];

  factory CaseChecklistItem.fromMap(Map<String, Object?> map) {
    final rawDone = map['is_done'];
    return CaseChecklistItem(
      id: map['id'] as int?,
      caseId: (map['case_id'] as num?)?.toInt() ?? 0,
      title: (map['title'] ?? '').toString(),
      isDone: rawDone == 1 || rawDone == true,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      createdAtUtc: (map['created_at_utc'] ?? '').toString(),
      updatedAtUtc: (map['updated_at_utc'] ?? '').toString(),
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'case_id': caseId,
        'title': title,
        'is_done': isDone ? 1 : 0,
        'sort_order': sortOrder,
        'created_at_utc': createdAtUtc,
        'updated_at_utc': updatedAtUtc,
      };
}
