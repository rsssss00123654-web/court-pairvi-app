part of 'dak_form_screen.dart';

abstract final class _DakFormMapping {
  static Map<String, String> fields(DakRecord? original, DakCategory category,
      Iterable<String> activeFields, String Function(String) read) {
    return {
      if (category == DakCategory.application1734 &&
          original != null && original.category == DakCategory.application1734)
        for (final key in DakRecord.retired1734Fields)
          if (original.fields.containsKey(key)) key: original.fields[key]!,
      if (category == DakCategory.other &&
          (original?.category == DakCategory.other || original == null))
        for (final key in category.storageFieldKeys)
          if (!activeFields.contains(key) && read(key).trim().isNotEmpty)
            key: read(key).trim(),
      for (final key in activeFields)
        if (read(key).trim().isNotEmpty)
          key: read(key).trim(),
    };
  }

  static String dueDate(Iterable<String> activeFields,
      String Function(String) read, String deadline) =>
      activeFields.contains('next_date') && read('next_date').trim().isNotEmpty
          ? read('next_date').trim() : deadline.trim();
}
