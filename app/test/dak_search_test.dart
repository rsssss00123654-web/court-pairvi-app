import 'package:flutter_test/flutter_test.dart';
import '../lib/utils/dak_search.dart';
void main() {
  test('normalizes spaces and both digit systems without changing stored values', () {
    expect(DakSearch.normalize('राम सिंह १२५/२०२६'), 'रामसिंह125/2026');
    expect(DakSearch.normalize('रामसिंह125/2026'), 'रामसिंह125/2026');
    expect(DakSearch.normalize(' CJM 18 '), 'cjm18');
    expect(DakSearch.variants('Ram Singh'), ['ramsingh', 'रामसिंह']);
    expect(DakSearch.variants('unknown name'), ['unknownname']);
    expect(DakSearch.variants('Ram Singh १२५/२०२६'),
      ['ramsingh125/2026', 'रामसिंह125/2026']);
    expect(DakSearch.variants('Ram Singh 125x'), ['ramsingh125x']);
    expect(DakSearch.variants('   '), isEmpty);
    expect(DakSearch.variants('125/2026'), ['125/2026']);
  });
}
