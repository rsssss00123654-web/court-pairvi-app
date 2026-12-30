/// Strict CSV reader with allocation limits enforced before each cell/row is
/// materialized. Handles quoted delimiters/newlines, doubled quotes and CRLF.
class BoundedCsv {
  static Iterable<List<String>> rows(String text, {required String delimiter,
      required int maxRows, required int maxColumns, required int maxCellLength}) sync* {
    var row = <String>[];
    var field = StringBuffer();
    var quoted = false;
    var afterQuote = false;
    var count = 0;
    var touched = false;
    void append(String ch) {
      if (field.length + ch.length > maxCellLength) {
        throw const FormatException('CSV cell exceeds the supported size');
      }
      field.write(ch);
    }
    void finishCell() {
      if (row.length >= maxColumns) throw const FormatException('Too many CSV columns');
      row.add(field.toString());
      field = StringBuffer();
      afterQuote = false;
    }
    for (var i = 0; i < text.length; i++) {
      if (count >= maxRows) throw const FormatException('Too many CSV rows');
      var ch = text[i];
      touched = true;
      if (ch == '\r') {
        if (i + 1 < text.length && text[i + 1] == '\n') i++;
        ch = '\n';
      }
      if (quoted) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') { append('"'); i++; }
          else { quoted = false; afterQuote = true; }
        } else { append(ch); }
        continue;
      }
      if (ch == delimiter) {
        finishCell();
        if (row.length >= maxColumns) throw const FormatException('Too many CSV columns');
      } else if (ch == '\n') {
        finishCell();
        yield row;
        row = <String>[];
        count++;
        touched = false;
      } else if (ch == '"' && field.isEmpty && !afterQuote) {
        quoted = true;
      } else {
        if (afterQuote || ch == '"') throw const FormatException('Malformed CSV quoting');
        append(ch);
      }
    }
    if (quoted) throw const FormatException('Unclosed CSV quote');
    if (touched || row.isNotEmpty || field.isNotEmpty) {
      if (count >= maxRows) throw const FormatException('Too many CSV rows');
      finishCell();
      yield row;
    }
  }
}
