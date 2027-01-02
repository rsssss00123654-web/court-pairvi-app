import 'smart_parser_core.dart';
import 'dak_search.dart';

class CaseIdentity {
  static String normalize(Object? value) => DakSearch.normalize((value ?? '').toString());

  static String _number(Object? value) =>
      SmartParserCore.canonicalNumber((value ?? '').toString()) ?? normalize(value);

  static String _crime(Map<String,Object?> row) {
    final value = SmartParserCore.canonicalNumber((row['crime_no'] ?? '').toString());
    if (value == null) return '';
    if (!value.contains('/')) return value;
    final parts = value.split('/');
    // A mismatched or abbreviated FIR year is not a complete identity.
    return parts.length == 2 && parts.last == normalize(row['year']) ? parts.first : '';
  }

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

    if (SmartParserCore.cnr(x('cnr_no')) != null && same('cnr_no')) return true;
    // A shared FIR may produce multiple court cases. Distinct known CNRs
    // must therefore never be treated as duplicates.
    if (x('cnr_no').isNotEmpty && y('cnr_no').isNotEmpty) return false;
    if (districtConflict(a['remarks'], b['remarks'])) return false;

    final year = int.tryParse(x('year'));
    return year != null && year >= 1900 && year <= 2100 && same('year') &&
        same('court_name') &&
        _number(a['mukadma_no']).isNotEmpty && _number(a['mukadma_no']) == _number(b['mukadma_no']) &&
        same('thana') &&
        _crime(a).isNotEmpty && _crime(a) == _crime(b);
  }
}
