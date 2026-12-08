class CaseIdentity {
  static String normalize(Object? value) => (value ?? '')
      .toString()
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\\s+'), '');

  static bool matches(Map<String, Object?> a, Map<String, Object?> b) {
    String x(String key) => normalize(a[key]);
    String y(String key) => normalize(b[key]);
    bool same(String key) => x(key).isNotEmpty && x(key) == y(key);

    if (same('cnr_no')) return true;
    // A shared FIR may produce multiple court cases. Distinct known CNRs
    // must therefore never be treated as duplicates.
    if (x('cnr_no').isNotEmpty && y('cnr_no').isNotEmpty) return false;

    return same('year') &&
        same('court_name') &&
        same('mukadma_no') &&
        same('thana') &&
        same('crime_no');
  }
}
