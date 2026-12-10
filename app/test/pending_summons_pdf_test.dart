import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/pending_summons_row.dart';
import 'package:court_pairvi_register/utils/pending_summons_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const row = PendingSummonsRow(witnessId: 1, caseId: 2, thana: 'मथुरा',
      crimeNo: '125/2026', sections: '323', parties: 'बनाम राम',
      courtName: 'न्यायालय', witnessName: 'क्षत्रिय श्याम', fileCategory: 'General',
      nextDate: '2026-12-11', legacy: false);

  test('generates a shaped Hindi summons PDF', () async {
    final bytes = await PendingSummonsPdf.build('मथुरा', '2026-12-11', [row]);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });
  test('rejects mixed stations and dates', () async {
    await expectLater(PendingSummonsPdf.build('आगरा', '2026-12-11', [row]), throwsArgumentError);
    await expectLater(PendingSummonsPdf.build('मथुरा', '2026-12-12', [row]), throwsArgumentError);
  });
}
