/// Validates stable witness identities before applying a transactional edit.
Set<int> witnessIdsToArchive({
  required Set<int> activeIds,
  required Iterable<int?> submittedIds,
  Set<int>? expectedIds,
}) {
  if (expectedIds != null &&
      (activeIds.length != expectedIds.length ||
          !activeIds.containsAll(expectedIds))) {
    throw StateError('Witness list changed; reopen the case before saving.');
  }
  final retained = <int>{};
  for (final id in submittedIds) {
    if (id == null) continue;
    if (!activeIds.contains(id) || !retained.add(id)) {
      throw StateError('Invalid or duplicate witness identity.');
    }
  }
  return activeIds.difference(retained);
}
