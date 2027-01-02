import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:csv/csv.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/utils/bounded_csv.dart';
import 'package:court_pairvi_register/utils/register_csv_codec.dart';
import 'package:court_pairvi_register/services/audit_trail_service.dart';

void main() {
  List<List<String>> parse(String text, {int rows = 5, int columns = 3, int cell = 20}) =>
      BoundedCsv.rows(text, delimiter: ',', maxRows: rows,
          maxColumns: columns, maxCellLength: cell).toList();
  test('CP-007 strict quoted delimiters/newlines/escaped quotes and CRLF', () {
    expect(parse('a,"b,c","d""e"\r\n1,"x\r\ny",3\r\n'), [
      ['a','b,c','d"e'], ['1','x\ny','3']]);
    expect(() => parse('"unterminated'), throwsFormatException);
    expect(() => parse('a"b,c'), throwsFormatException);
    expect(() => parse('"a"x,c'), throwsFormatException);
  });
  test('CP-007 limits apply while parsing, including quoted cells', () {
    expect(() => parse('a,b,c,d'), throwsFormatException);
    expect(() => parse('a\nb\nc', rows: 2), throwsFormatException);
    expect(() => parse('"${'x' * 21}"'), throwsFormatException);
    expect(parse('a,b,c', rows: 1, columns: 3), [['a','b','c']]);
  });
  test('CP-003 spreadsheet escaping round-trips exact values only with marker', () {
    final values = ['=HYPERLINK("x")','  +CMD','\t@SUM(A1)','-20',"'literal",'सामान्य',
      '\u0001=1+1', '\ufeff@SUM(A1)'];
    final encoded = values.map(RegisterCsvCodec.encode).toList();
    expect(encoded.take(5), everyElement(startsWith("'")));
    final decoded = RegisterCsvCodec.decodeRows([
      [...List.generate(values.length, (i) => 'h$i'), RegisterCsvCodec.markerHeader],
      [...encoded, RegisterCsvCodec.markerValue],
    ]);
    expect(decoded.last, values);
    expect(RegisterCsvCodec.decodeRows([['header'], ["'=literal"]]).last, ["'=literal"]);
  });
  test('CP-003/007 maximum escaped CSV cells still round-trip; unmarked overflow rejects', () {
    final value = '=${'x' * 31999}';
    final text = const ListToCsvConverter().convert([
      ['remarks', RegisterCsvCodec.markerHeader],
      [RegisterCsvCodec.encode(value), RegisterCsvCodec.markerValue],
    ]);
    final preview = CaseSpreadsheetImport.decode(utf8.encode(text), 'csv');
    expect(preview.sourceSheets['CSV']!.last.single, value);
    expect(() => CaseSpreadsheetImport.decode(utf8.encode('remarks\n${'x' * 32001}'), 'csv'),
        throwsFormatException);
  });
  test('CP-021 chain validation crosses pages and rejects a boundary edit or gap', () async {
    final key = List<int>.generate(32, (i) => i);
    final rows = <Map<String, Object?>>[];
    var previous = 'GENESIS';
    for (var id = 1; id <= 7; id++) {
      final digest = await AuditTrailService.calculateDigest(key: key, id: id,
        occurredAtUtc: '2026-12-30T00:00:00Z', eventType: 'case.updated',
        entityType: 'case', entityId: '$id', detailsJson: '{}', previousDigest: previous);
      rows.add({'id': id, 'occurred_at_utc':'2026-12-30T00:00:00Z',
        'event_type':'case.updated','entity_type':'case','entity_id':'$id',
        'details_json':'{}','previous_digest':previous,'digest':digest});
      previous = digest;
    }
    final requested = <int>[];
    Future<bool> verify() => AuditTrailService.verifyPages(encodedKey: base64UrlEncode(key),
      pageSize: 2, loadPage: (afterId, size) async {
        requested.add(size);
        return rows.where((r) => (r['id'] as int) > afterId).take(size).toList();
      });
    expect(await verify(), isTrue);
    expect(requested, everyElement(2));
    rows[2]['details_json'] = '{"edited":true}';
    expect(await verify(), isFalse);
    rows[2]['details_json'] = '{}';
    rows.removeAt(2);
    expect(await verify(), isFalse);
  });
}
