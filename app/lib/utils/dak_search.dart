/// Search normalization only; never used to merge records.
class DakSearch {
  static String normalize(String text) {
    var value = text.trim().toLowerCase();
    for (var i = 0; i < 10; i++) {
      value = value.replaceAll('०१२३४५६७८९'[i], '$i');
    }
    return value.replaceAll(RegExp(r'[\s\u200b\u200c\u200d]+'), '');
  }

  // Small, explicit vocabulary of frequent Roman-Hindi spellings. Unknown
  // tokens remain exact searches instead of speculative phonetic matches.
  static const _roman = <String, String>{
    'ram':'राम', 'raam':'राम', 'singh':'सिंह', 'sinh':'सिंह',
    'kumar':'कुमार', 'sharma':'शर्मा', 'verma':'वर्मा', 'varma':'वर्मा',
    'yadav':'यादव', 'gupta':'गुप्ता', 'mishra':'मिश्रा',
    'shukla':'शुक्ला', 'pandey':'पाण्डेय', 'pande':'पांडे',
    'chaudhary':'चौधरी', 'chauhan':'चौहान', 'tiwari':'तिवारी',
    'lal':'लाल', 'prasad':'प्रसाद', 'devi':'देवी',
    'suresh':'सुरेश', 'ramesh':'रमेश', 'mahesh':'महेश',
    'mohan':'मोहन', 'gopal':'गोपाल', 'shyam':'श्याम',
    'hari':'हरि', 'harish':'हरीश', 'harishankar':'हरिशंकर',
    'shiv':'शिव', 'raj':'राज', 'rahul':'राहुल', 'amit':'अमित',
    'anil':'अनिल', 'sunil':'सुनील', 'vijay':'विजय',
    'ajay':'अजय', 'sanjay':'संजय', 'ravi':'रवि',
    'cjm':'सीजेएम', 'acjm':'एसीजेएम', 'adj':'एडीजे',
  };

  static List<String> variants(String query) {
    final exact = normalize(query);
    if (exact.isEmpty) return [];
    final tokens = query.trim().toLowerCase().split(RegExp(r'\s+'));
    if (tokens.every((token) => _roman.containsKey(token) ||
        RegExp(r'^[0-9०-९/.-]+
  static String sqlNormalize(String expression) {
    var result = 'lower($expression)';
    for (final space in [' ', '\u200b', '\u200c', '\u200d']) {
      result = "replace($result, '$space', '')";
    }
    for (final code in [9, 10, 13]) {
      result = "replace($result, char($code), '')";
    }
    for (var i = 0; i < 10; i++) {
      final digit = '०१२३४५६७८९'[i];
      result = "replace($result, '$digit', '$i')";
    }
    return result;
  }
}
).hasMatch(token))) {
      final hindi = normalize(tokens.map((token) => _roman[token] ?? token).join(' '));
      if (hindi != exact) return [exact, hindi];
    }
    return [exact];
  }

  /// Input expression is a trusted constant; user values are bound separately.
  static String sqlNormalize(String expression) {
    var result = 'lower($expression)';
    for (final space in [' ', '\u200b', '\u200c', '\u200d']) {
      result = "replace($result, '$space', '')";
    }
    for (final code in [9, 10, 13]) {
      result = "replace($result, char($code), '')";
    }
    for (var i = 0; i < 10; i++) {
      final digit = '०१२३४५६७८९'[i];
      result = "replace($result, '$digit', '$i')";
    }
    return result;
  }
}
