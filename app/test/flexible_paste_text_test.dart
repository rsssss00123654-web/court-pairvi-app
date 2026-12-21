import 'package:court_pairvi_register/utils/flexible_paste_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chat markup is removed without losing numbered or blank lines', () {
    final parts = FlexiblePasteText.scan(
      '### अभियुक्त\r\n'
      '> • **पिता का नाम**: गोपाल\r\n\r\n'
      '२. जिनेश',
    ).cast<PasteLine>();
    expect(parts.map((p) => p.text), [
      'अभियुक्त',
      'पिता का नाम: गोपाल',
      '',
      '२. जिनेश',
    ]);
    expect(parts[1].source, '> • **पिता का नाम**: गोपाल');
  });

  test('Markdown alignment, escaped pipes, and exact row sources', () {
    const row = r'> | 1 | कला \| मीना | गाँव न्यारा |';
    final parts = FlexiblePasteText.scan(
      '> | क्र.सं. | नाम | पता |\n'
      '> |:---|---:|:---:|\n$row\nतारीख पेशी: 18/02/2028',
    );
    final table = parts.first as PasteTable;
    expect(table.headers, ['क्र.सं.', 'नाम', 'पता']);
    expect(table.rows.single, ['1', 'कला | मीना', 'गाँव न्यारा']);
    expect(table.rowSources.single, row);
    expect((parts.last as PasteLine).text, 'तारीख पेशी: 18/02/2028');
  });

  test('TSV preserves empty cells and a quoted value with a tab', () {
    const row = 'मीरा\t\t"राम नगर\tखंड 2"\t';
    final table =
        FlexiblePasteText.scan('नाम\tPNO\tपूरा पता\tमोबाइल\n$row').single
            as PasteTable;
    expect(table.rows.single, ['मीरा', '', 'राम नगर\tखंड 2', '']);
    expect(table.rowSources.single, row);
  });

  test('CSV quotes prevent commas from moving the next field', () {
    final table =
        FlexiblePasteText.scan(
              'नाम,पता,मोबाइल\nमीरा,"वार्ड 4, ""न्यारा नगर""",',
            ).single
            as PasteTable;
    expect(table.rows.single, ['मीरा', 'वार्ड 4, "न्यारा नगर"', '']);
  });

  test('ordinary commas, and ragged or unclosed rows are not remapped', () {
    final parts = FlexiblePasteText.scan(
      'धारा 323,504 IPC\n'
      'नाम,पता,मोबाइल\n'
      'मीरा,राम नगर,\n'
      'अमोल,दूसरा इलाका\n'
      'किरण,"अधूरा',
    );
    expect((parts[0] as PasteLine).text, 'धारा 323,504 IPC');
    expect((parts[1] as PasteTable).rows.length, 1);
    expect(parts.skip(2).cast<PasteLine>().map((p) => p.source), [
      'अमोल,दूसरा इलाका',
      'किरण,"अधूरा',
    ]);
  });

  test('abbreviations normalize labels without changing field values', () {
    expect(FlexiblePasteText.labelKey('  मु०अ०सं०：'), 'मुअसं');
    expect(FlexiblePasteText.labelKey(' **FIR No.** '), 'firno');
    expect(FlexiblePasteText.isUncertain('रिया (अथवा दिया)'), isTrue);
    expect(FlexiblePasteText.isUncertain('123456789 (अस्पष्ट)'), isTrue);
    expect(FlexiblePasteText.isUncertain('राम नगर, थाना उदाहरण'), isFalse);
  });
}
