/// Only spelling equivalence for common court designations, used to rank
/// existing suggestions. It never changes the source's stored spelling.
class DakCourtMatch {
  static String key(String value) {
    var text = value.toLowerCase().trim().replaceAll(RegExp(r'[\s.०_-]+'), '');
    for (var i = 1; i < 10; i++) {
      text = text.replaceAll('०१२३४५६७८९'[i], '$i');
    }
    return text.replaceAll('एसीजेएम', 'acjm')
      .replaceAll('सीजेएम', 'cjm')
      .replaceAll('एडीजे', 'adj')
      .replaceAll('एएसजे', 'asj');
  }

  static List<String> suggestions(String current, Iterable<String> existing) {
    final needle = key(current);
    final values = existing.where((s) => s.trim().isNotEmpty).toSet().toList();
    int rank(String value) {
      if (needle.isEmpty) return 2;
      final candidate = key(value);
      if (candidate == needle) return 0;
      return candidate.startsWith(needle) || needle.startsWith(candidate) ? 1 : 2;
    }
    values.sort((a,b) {
      final compare = rank(a).compareTo(rank(b));
      return compare == 0 ? a.compareTo(b) : compare;
    });
    return values;
  }
}
