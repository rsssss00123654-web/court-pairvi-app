/// Converts the user's explicit document-page choice into a bounded source
/// range. Duplicate or out-of-range pages are rejected rather than guessed.
List<int> parseDakPages(String value, {required int pageCount}) {
  final pages = <int>{};
  if (pageCount < 1 || value.trim().isEmpty) {
    throw const FormatException('कम से कम एक पृष्ठ चुनें।');
  }
  for (final raw in value.split(',')) {
    final token = raw.trim();
    if (!RegExp(r'^\d+(?:\s*-\s*\d+)?$').hasMatch(token)) {
      throw const FormatException('पृष्ठ ऐसे लिखें: 1-2, 5');
    }
    final ends = token
        .split('-')
        .map((part) => int.tryParse(part.trim()))
        .toList();
    final first = ends.first;
    final last = ends.last;
    if (first == null ||
        last == null ||
        first < 1 ||
        last < first ||
        last > pageCount) {
      throw FormatException('पृष्ठ 1 से $pageCount के बीच चुनें।');
    }
    if (last - first + 1 + pages.length > 20) {
      throw const FormatException('एक बार में अधिकतम 20 पृष्ठ चुनें।');
    }
    for (var number = first; number <= last; number++) {
      if (!pages.add(number))
        throw const FormatException('एक पृष्ठ दो बार न चुनें।');
    }
  }
  return pages.toList()..sort();
}
