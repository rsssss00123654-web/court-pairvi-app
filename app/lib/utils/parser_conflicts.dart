/// Pure evidence grouping used by source-specific adapters. A conflict is
/// never resolved by arrival order or by choosing the most recent candidate.
/// Domain adapters decide whether a conflicted field blocks the whole record.
abstract final class ParserConflicts {
  static Map<K, List<T>> group<K, T>(Iterable<T> values, K Function(T) keyOf) {
    final groups = <K, List<T>>{};
    for (final value in values) {
      groups.putIfAbsent(keyOf(value), () => <T>[]).add(value);
    }
    return groups;
  }

  static bool agrees<T, V>(Iterable<T> values, V Function(T) valueOf) =>
      values.map(valueOf).toSet().length == 1;

  static List<T> uniqueByField<K, T, V>(Iterable<T> values,
      K Function(T) keyOf, V Function(T) valueOf) => [
    for (final group in ParserConflicts.group<K, T>(values, keyOf).values)
      if (agrees(group, valueOf)) group.first,
  ];
}
