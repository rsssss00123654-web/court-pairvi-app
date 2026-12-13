class CaseIdentity {
  static String normalize(Object? value) => (value ?? '')
      .toString()
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '');

  // Existing remarks carry explicit source FIR district; no schema change.
  // Never use a person's residence district as a case identity.
  static const districtLabel='FIR जनपद (मूल तालिका): ';
  static Set<String> districts(Object? remarks) =>
      (remarks??'').toString().split(RegExp(r'\r?\n'))
        .where((line)=>line.startsWith(districtLabel))
        .map((line)=>normalize(line.substring(districtLabel.length)))
        .where((v)=>v.isNotEmpty).toSet();
  static bool districtConflict(Object? a,Object? b){
    final x=districts(a),y=districts(b);
    return x.length>1||y.length>1||(x.isNotEmpty&&y.isNotEmpty&&!x.containsAll(y));
  }
  static String districtRemarks(String remarks) => remarks.split(RegExp(r'\r?\n'))
      .where((line)=>line.startsWith(districtLabel)).join('\n');

  static bool matches(Map<String, Object?> a, Map<String, Object?> b) {
    String x(String key) => normalize(a[key]);
    String y(String key) => normalize(b[key]);
    bool same(String key) => x(key).isNotEmpty && x(key) == y(key);

    if (same('cnr_no')) return true;
    // A shared FIR may produce multiple court cases. Distinct known CNRs
    // must therefore never be treated as duplicates.
    if (x('cnr_no').isNotEmpty && y('cnr_no').isNotEmpty) return false;
    if (districtConflict(a['remarks'], b['remarks'])) return false;

    return same('year') &&
        same('court_name') &&
        same('mukadma_no') &&
        same('thana') &&
        same('crime_no');
  }
}
