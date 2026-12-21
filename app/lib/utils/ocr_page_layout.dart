import 'dart:math' as math;

import 'legal_alias_parser.dart';
import 'printed_ocr_parser.dart';
import 'smart_parser_core.dart';

/// A word/line in image coordinates. Kept independent of ML Kit for regression
/// tests and for PDFs that already contain positioned text.
class OcrTextBox {
  const OcrTextBox(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left, top, right, bottom;
  double get height => bottom - top;
  double get centerY => (top + bottom) / 2;
  double get centerX => (left + right) / 2;
  bool get valid =>
      text.trim().isNotEmpty &&
      [left, top, right, bottom].every((n) => n.isFinite) &&
      right > left &&
      bottom > top;

  OcrTextBox merge(OcrTextBox other, String value) => OcrTextBox(
    value,
    math.min(left, other.left),
    math.min(top, other.top),
    math.max(right, other.right),
    math.max(bottom, other.bottom),
  );
}

class OcrPageLayout {
  const OcrPageLayout(this.text, this.lines);

  final String text;

  /// Duplicate text is deliberately absent: a highlight must identify one row.
  final Map<String, OcrTextBox> lines;

  static final _serial = RegExp(r'^\d{1,4}[.)।]?$');
  static final _columnNumber = RegExp(r'^\(?\d{1,2}\)?[.]?$');
  static final _boundary = RegExp(
    r'particulars\s+of|details\s+of|reasons\s+for|brief\s+facts|'
    r'result\s+of|साक्षियों|गवाहों|अभियुक्तों|'
    r'^(?:note|share|more|edit|delete|save)(?:\s+(?:note|share|more|edit|delete|save))*$',
    caseSensitive: false,
  );
  static final _headerWords = RegExp(
    r"^(?:s\.?\s*no\.?|s\.?|no\.?|serial|name|mob|mobile|relative|father|husband|"
    r'present|permanent|address|type|evidence|witness|date|year|birth|occupation|'
    r'alias|phone|pno|क्र|क्रम|नाम|पिता|पति|रिश्तेदार|पता|वर्तमान|स्थायी|जन्म|'
    r'साक्ष्य|साक्षी|व्यवसाय|मोबाइल|उपनाम|का|की|सं|\()',
    caseSensitive: false,
  );

  /// Rebuilds reading order across recognizer blocks, then joins table cells
  /// only underneath an explicit, complete column schema. Role/provenance is
  /// still decided by PrintedOcrParser, never by coordinates alone.
  static OcrPageLayout reconstruct(
    List<OcrTextBox> input, {
    String fallback = '',
  }) {
    if (input.length > 20000) return OcrPageLayout(fallback, const {});
    final boxes = input.where((b) => b.valid).toList();
    if (boxes.isEmpty) return OcrPageLayout(fallback, const {});
    if (boxes.fold<int>(0, (sum, b) => sum + b.text.length) >
        PrintedOcrParser.maxTextChars) {
      throw ArgumentError('OCR text size out of bounds');
    }
    boxes.sort((a, b) {
      final y = a.centerY.compareTo(b.centerY);
      return y == 0 ? a.left.compareTo(b.left) : y;
    });
    final heights = boxes.map((b) => b.height).toList()..sort();
    final typical = heights[heights.length ~/ 2];
    final bands = <_OcrBand>[];
    for (final box in boxes) {
      final last = bands.isEmpty ? null : bands.last;
      // Compare with a stable baseline, not a union that can grow into the
      // following row when boxes overlap vertically.
      if (last != null &&
          (box.centerY - last.centerY).abs() <=
              math.min(typical, math.min(last.height, box.height)) * 0.6) {
        last.boxes.add(box);
      } else {
        bands.add(_OcrBand(box));
      }
    }
    for (final band in bands) {
      band.boxes.sort((a, b) => a.left.compareTo(b.left));
    }
    final output = <OcrTextBox>[];
    var index = 0;
    while (index < bands.length) {
      final header = _headerAt(bands, index, typical);
      if (header == null) {
        final dak = _dakTableAt(bands, index, typical);
        if (dak != null) {
          output.addAll(dak.rows);
          index = dak.end;
          continue;
        }
        output.add(bands[index].render(typical));
        index++;
        continue;
      }
      final bodyEnd = _bodyEnd(bands, header.end, typical);
      final cuts = _columnCuts(
        header.cells,
        bands,
        header.end,
        bodyEnd,
        typical,
      );
      if (cuts == null) {
        output.add(bands[index].render(typical));
        index++;
        continue;
      }
      output.add(_joined(header.cells, ' | '));
      index = header.end;
      List<List<OcrTextBox>>? row;
      double? nameBottom;
      final nameIndex = header.keys.indexOf('name');
      var ambiguous = false;
      void flush() {
        final current = row;
        if (current == null) return;
        final all = current.expand((c) => c).toList();
        if (ambiguous) {
          // Retain the transcription, but do not create a plausible table row
          // by guessing which side of a column boundary a word belongs to.
          output.add(_joined(all, ' '));
        } else {
          final cells = current
              .map((c) => c.map((b) => b.text.trim()).join(' '))
              .toList();
          output.add(_bounds(all, cells.join(' | ')));
        }
        row = null;
        nameBottom = null;
        ambiguous = false;
      }

      while (index < bodyEnd) {
        final band = bands[index];
        final placed = _place(band.boxes, cuts, header.cells.length);
        final texts = placed.cells
            .map((c) => c.map((b) => b.text).join(' ').trim())
            .toList();
        final serialText = PrintedOcrParser.digits(texts.first);
        // NCRB's (1), (2), ... column index row is a header, not a person.
        if (row == null &&
            texts.where((s) => s.isNotEmpty).length >= 3 &&
            texts
                .where((s) => s.isNotEmpty)
                .every(
                  (s) => _columnNumber.hasMatch(PrintedOcrParser.digits(s)),
                )) {
          index++;
          continue;
        }
        if (_serial.hasMatch(serialText)) {
          flush();
          row = List.generate(header.cells.length, (_) => <OcrTextBox>[]);
        } else if (texts.first.isNotEmpty || row == null) {
          flush();
          break;
        } else if (texts[nameIndex].isNotEmpty && nameBottom != null) {
          if (band.top - nameBottom! > typical * 1.5) {
            // A distant name without a readable serial starts another row.
            // Keep the completed preceding row and leave this text for review.
            flush();
            break;
          }
          if (!_contactContinuation(texts[nameIndex])) {
            // Even closely spaced names may belong to different people when
            // a serial is unreadable. Plain-name wrapping cannot establish
            // that relationship; retain the transcription for manual review.
            ambiguous = true;
          }
        }
        ambiguous |= placed.ambiguous;
        for (var col = 0; col < placed.cells.length; col++) {
          row![col].addAll(placed.cells[col]);
        }
        if (placed.cells[nameIndex].isNotEmpty) {
          nameBottom = placed.cells[nameIndex]
              .map((b) => b.bottom)
              .reduce(math.max);
        }
        index++;
      }
      flush();
    }
    final regions = <String, OcrTextBox>{};
    final duplicate = <String>{};
    for (final line in output) {
      final key = OcrPagePreview.lineKey(line.text);
      if (regions.containsKey(key)) duplicate.add(key);
      regions[key] = line;
    }
    for (final key in duplicate) {
      regions.remove(key);
    }
    return OcrPageLayout(
      output.map((b) => b.text).join('\n'),
      Map.unmodifiable(regions),
    );
  }

  static ({List<OcrTextBox> cells, List<String> keys, int end})? _headerAt(
    List<_OcrBand> bands,
    int start,
    double typical,
  ) {
    final first = bands[start].chunks(typical);
    if (first.length < 3 || first.length > 12) return null;
    if (!RegExp(
      r'^(?:s\.?|serial|क्र|क्रम)',
      caseSensitive: false,
    ).hasMatch(first.first.text.trim()))
      return null;
    if (!first.any((c) => PrintedOcrParser.tableColumn(c.text) == 'name'))
      return null;
    var cells = first.toList();
    var end = start + 1;
    // Wrapped English/Hindi headers occupy several baselines. Join each
    // fragment only if its horizontal position lies within the same column.
    while (end < bands.length &&
        end < start + 5 &&
        bands[end].top - bands[end - 1].bottom <= typical * 1.8) {
      final next = bands[end].chunks(typical);
      if (next.isEmpty ||
          !next.every((c) => _headerWords.hasMatch(c.text.trim())))
        break;
      final cuts = <double>[
        for (var col = 0; col < first.length - 1; col++)
          (first[col].right + first[col + 1].left) / 2,
      ];
      final placed = _place(next, cuts, first.length);
      if (placed.ambiguous ||
          placed.cells.first.any(
            (b) => _serial.hasMatch(PrintedOcrParser.digits(b.text)),
          ))
        break;
      cells = [
        for (var col = 0; col < cells.length; col++)
          placed.cells[col].isEmpty
              ? cells[col]
              : cells[col].merge(
                  _joined(placed.cells[col], ' '),
                  '${cells[col].text} ${placed.cells[col].map((c) => c.text).join(' ')}',
                ),
      ];
      end++;
    }
    final keys = cells
        .map((c) => PrintedOcrParser.tableColumn(c.text))
        .toList();
    if (keys.any((k) => k == null) ||
        keys.toSet().length != keys.length ||
        keys.first != 'serial' ||
        !keys.contains('name') ||
        !keys.contains('address'))
      return null;
    return (cells: cells, keys: keys.cast<String>(), end: end);
  }


  /// Reconstruct a distinctly labelled Dak table without guessing cell
  /// boundaries from spaces. Repeated/overlapping headings, weak identity,
  /// unreadable wrapped rows and inconsistent geometry stay as raw lines.
  /// Multiple readable rows are retained as multiple rows; Dak review
  /// deliberately requires a split before applying fields to a record.
  static ({List<OcrTextBox> rows, int end})? _dakTableAt(
      List<_OcrBand> bands, int start, double typical) {
    final headers = bands[start].chunks(typical);
    if (headers.length < 2 || headers.length > 12 || start + 1 >= bands.length) return null;
    final keys = headers.map((cell) => SmartParserCore.tableField(cell.text)).toList();
    if (keys.any((key) => key == null) || keys.toSet().length != keys.length) return null;
    const anchors = {'crime_no','case_no','appeal_no','vehicle_no','next_date'};
    if (!keys.any(anchors.contains)) return null;
    final end = _bodyEnd(bands, start + 1, typical);
    final cuts = _columnCuts(headers, bands, start + 1, end, typical);
    if (cuts == null) return null;
    final output = <OcrTextBox>[_joined(headers, ' | ')];
    var cursor = start + 1;
    while (cursor < end && cursor - start <= 100) {
      final band = bands[cursor];
      final placed = _place(band.boxes, cuts, headers.length);
      final cells = placed.cells.map((cell) => cell.map((box) => box.text.trim()).join(' ')).toList();
      if (placed.ambiguous) return null;
      var anchorsFound = 0, fieldsFound = 0;
      for (var i = 0; i < cells.length; i++) {
        if (cells[i].isEmpty) continue;
        if (!SmartParserCore.validTableValue(keys[i]!, cells[i])) return null;
        if (anchors.contains(keys[i])) anchorsFound++;
        fieldsFound++;
      }
      if (anchorsFound == 0 || fieldsFound < 2) return null;
      output.add(_bounds(band.boxes, cells.join(' | ')));
      cursor++;
    }
    if (cursor != end || output.length < 2) return null;
    return (rows: output, end: cursor);
  }

  static int _bodyEnd(List<_OcrBand> bands, int start, double typical) {
    var end = start;
    while (end < bands.length && end - start < 250) {
      final text = bands[end].render(typical).text;
      if (_boundary.hasMatch(text) ||
          (end > start &&
              bands[end].top - bands[end - 1].bottom > typical * 3.5))
        break;
      end++;
    }
    return end;
  }

  static List<double>? _columnCuts(
    List<OcrTextBox> headers,
    List<_OcrBand> bands,
    int start,
    int end,
    double typical,
  ) {
    final cuts = <double>[];
    for (var col = 0; col < headers.length - 1; col++) {
      final left = headers[col].right;
      final right = headers[col + 1].left;
      if (right <= left) return null;
      // Find a clear vertical corridor between adjacent header cells. Body
      // text can start to the left of a centred header, so the header midpoint
      // alone is not a safe column boundary.
      final intervals = <({double left, double right})>[];
      for (var i = start; i < end; i++) {
        for (final box in bands[i].boxes) {
          if (box.left < right && box.right > left) {
            intervals.add((
              left: math.max(left, box.left),
              right: math.min(right, box.right),
            ));
          }
        }
      }
      intervals.sort((a, b) => a.left.compareTo(b.left));
      var cursor = left;
      var bestLeft = left, bestRight = left;
      for (final interval in intervals) {
        if (interval.left - cursor > bestRight - bestLeft) {
          bestLeft = cursor;
          bestRight = interval.left;
        }
        cursor = math.max(cursor, interval.right);
      }
      if (right - cursor > bestRight - bestLeft) {
        bestLeft = cursor;
        bestRight = right;
      }
      // A normal inter-word space inside a name is not evidence of a column
      // boundary. This matters when neighbouring cells overlap in the OCR.
      if (bestRight - bestLeft < math.max(1, typical * 0.9)) return null;
      cuts.add((bestLeft + bestRight) / 2);
    }
    return cuts;
  }

  static ({List<List<OcrTextBox>> cells, bool ambiguous}) _place(
    List<OcrTextBox> boxes,
    List<double> cuts,
    int count,
  ) {
    final cells = List.generate(count, (_) => <OcrTextBox>[]);
    var ambiguous = false;
    final ordered = boxes.toList()..sort((a, b) => a.left.compareTo(b.left));
    OcrTextBox? previous;
    for (final box in ordered) {
      if (previous != null && box.left < previous.right - 1) {
        ambiguous = true;
      }
      if (previous == null || box.right > previous.right) previous = box;
      var col = 0;
      while (col < cuts.length && box.centerX >= cuts[col]) {
        col++;
      }
      if (cuts.any((cut) => box.left + 1 < cut && box.right - 1 > cut)) {
        ambiguous = true;
      }
      cells[col].add(box);
    }
    return (cells: cells, ambiguous: ambiguous);
  }

  static bool _contactContinuation(String text) {
    final value = PrintedOcrParser.digits(text.trim());
    if (LegalAliasParser.pno(value) != null &&
        LegalAliasParser.withoutPno(value).trim().isEmpty)
      return true;
    return RegExp(
      r'^(?:(?:mob(?:ile)?\.?|phone|मोबाइल|फोन)\s*(?:no\.?)?\s*[:：.-]?\s*)?'
      r'(?:\+?91[\s-]?)?[6-9]\d{9}$',
      caseSensitive: false,
    ).hasMatch(value);
  }

  static OcrTextBox _joined(List<OcrTextBox> boxes, String separator) =>
      _bounds(boxes, boxes.map((b) => b.text.trim()).join(separator));

  static OcrTextBox _bounds(List<OcrTextBox> boxes, String text) {
    var box = boxes.first;
    for (final next in boxes.skip(1)) {
      box = box.merge(next, text);
    }
    return OcrTextBox(text, box.left, box.top, box.right, box.bottom);
  }
}

class _OcrBand {
  _OcrBand(OcrTextBox first)
    : boxes = [first],
      centerY = first.centerY,
      height = first.height;
  final List<OcrTextBox> boxes;
  final double centerY, height;
  double get top => boxes.map((b) => b.top).reduce(math.min);
  double get bottom => boxes.map((b) => b.bottom).reduce(math.max);

  List<OcrTextBox> chunks(double typical) {
    final result = <OcrTextBox>[];
    for (final box in boxes) {
      if (result.isNotEmpty && box.left - result.last.right < typical * 0.9) {
        result[result.length - 1] = result.last.merge(
          box,
          '${result.last.text} ${box.text}',
        );
      } else {
        result.add(box);
      }
    }
    return result;
  }

  OcrTextBox render(double typical) =>
      OcrPageLayout._joined(chunks(typical), '  ');
}
