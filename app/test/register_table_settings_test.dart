import 'package:flutter_test/flutter_test.dart';
import '../lib/ui/register_table.dart';

void main() {
  const labels = {'a': 'अ', 'b': 'ब'};
  const defaults = ['a', 'b'];
  test('keeps valid order and clamps stale widths', () {
    final settings = RegisterTableSettings.decode(
      '{"table":true,"columns":["b","unknown","a","b"],"widths":{"b":999},"frozen":"b"}',
      labels, defaults);
    expect(settings.table, isTrue);
    expect(settings.columns, ['b', 'a']);
    expect(settings.width('b'), 280);
    expect(settings.frozen, 'b');
    expect(RegisterTableSettings.decode(settings.encode(), labels, defaults).columns, ['b','a']);
  });
  test('invalid or empty preferences restore default without affecting data', () {
    final settings = RegisterTableSettings.decode('{"columns":["unknown"],"frozen":"unknown"}', labels, defaults);
    expect(settings.columns, defaults);
    expect(settings.frozen, '');
    expect(RegisterTableSettings.decode('broken', labels, defaults).table, isFalse);
  });
}
