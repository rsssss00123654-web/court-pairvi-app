part of 'case_spreadsheet_import.dart';

abstract final class _CaseSpreadsheetHeaders {
  static bool _headerCandidate(List<String?> keys) {
    final set = keys.whereType<String>().toSet();
    return (set.contains('crime_no') && set.length >= 2) ||
        (set.contains('cnr_no') && set.length >= 2) ||
        (set.contains('mukadma_no') && set.contains('court_name') && set.length>=3);
  }

  static List<String> _combinedHeader(List<String> top, List<String> bottom) {
    final n = top.length > bottom.length ? top.length : bottom.length;
    return [
      for (var i = 0; i < n; i++)
        if (i < bottom.length && bottom[i].trim().isNotEmpty &&
            CaseSpreadsheetImport._keys.containsKey(CaseSpreadsheetImport._header(bottom[i])))
          bottom[i]
        else if (i < top.length && top[i].trim().isNotEmpty &&
            CaseSpreadsheetImport._keys.containsKey(CaseSpreadsheetImport._header(top[i])))
          top[i]
        else if (i < bottom.length && bottom[i].trim().isNotEmpty)
          [if (i < top.length && top[i].trim().isNotEmpty) top[i], bottom[i]].join(' ')
        else if (i < top.length)
          top[i]
        else ''
    ];
  }

  static ({int row,List<String> labels})? _detectHeader(List<List<String>> rows,int i) {
    final direct=rows[i];
    final directKeys=direct.map(CaseSpreadsheetImport.detectColumn).toList();
    final directCount=directKeys.whereType<String>().toSet().length;
    // Combining two rows requires evidence that both rows contain labels.
    // A title alone or an ordinary data row must never eat the next record.
    if(i+1<rows.length && directCount>=1){
      final next=rows[i+1];
      final nextCount=next.map(CaseSpreadsheetImport.detectColumn).whereType<String>().toSet().length;
      final combined=_combinedHeader(direct,next);
      final keys=combined.map(CaseSpreadsheetImport.detectColumn).toList();
      if(nextCount>=2 && _headerCandidate(keys) &&
          keys.whereType<String>().toSet().length>directCount &&
          keys.whereType<String>().toSet().length>nextCount &&
          !direct.any((v)=>RegExp(r'^\s*\d+\s*/\s*\d{2,4}\s*$').hasMatch(v))){
        return (row:i+1,labels:combined);
      }
    }
    return _headerCandidate(directKeys)?(row:i,labels:direct):null;
  }

}
