import 'dart:io';

import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_export_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;
  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('dak-export-pdf-');
    Pdfrx.cacheDirectoryPath = work.path;
    await pdfrxFlutterInitialize();
  });
  tearDownAll(() async => work.delete(recursive: true));

  String compact(String text) => text.replaceAll(RegExp(r'\s+'), '');

  test('selected PDF excludes unselected records and fields, using landscape for many columns', () async {
    final data = await DakExportService.pdf(
      const [
        DakRecord(
          id: 1,
          receivedDate: '2026-12-13',
          serialNumber: 'HiddenSerial',
          category: DakCategory.witnessSummons,
          fields: {
            'court_name': 'सीजेएम 18',
            'crime_no': '25/2025',
            'case_no': '12/2024',
            'recipient_name': 'नमूना साक्षी',
            'sections': '506 IPC',
          },
          notes: 'SecretNoteValue',
        ),
        DakRecord(
          id: 2,
          receivedDate: '2026-12-13',
          category: DakCategory.other,
          fields: {'court_name': 'UnselectedCourt'},
        ),
      ],
      recordIds: {1},
      columns: [
        'court_name',
        'crime_no',
        'case_no',
        'recipient_name',
        'sections',
      ],
    );
    final document = await PdfDocument.openData(data);
    try {
      expect(document.pages.length, 1);
      final page = document.pages.single;
      expect(page.width, greaterThan(page.height));
      final text = (await page.loadText())!.fullText;
      expect(compact(text), contains(compact('नमूना साक्षी')));
      expect(text, isNot(contains('HiddenSerial')));
      expect(text, isNot(contains('SecretNoteValue')));
      expect(text, isNot(contains('UnselectedCourt')));
    } finally {
      await document.dispose();
    }
  });

  test(
    'PDF only shows selected combined identity and not witness mobile',
    () async {
      const witness = DakRecord(
        receivedDate: '2026-12-13',
        category: DakCategory.witnessSummons,
        fields: {
          'recipient_name': 'नमूना साक्षी',
          'father_name': 'नमूना पिता',
          'address': 'नमूना ग्राम',
          'witness_phone': '9000000001',
        },
        notes: 'PrivateFixture',
      );
      final bytes = await DakExportService.pdf(
        [witness],
        columns: ['recipient_identity'],
      );
      final document = await PdfDocument.openData(bytes);
      try {
        final text = compact(
          (await document.pages.single.loadText())!.fullText,
        );
        for (final part in ['नमूना साक्षी', 'नमूना पिता', 'नमूना ग्राम']) {
          expect(text, contains(compact(part)));
        }
        expect(text, isNot(contains('9000000001')));
        expect(text, isNot(contains('PrivateFixture')));
      } finally {
        await document.dispose();
      }
    },
  );

  test('selected long Hindi information spans pages and preserves its ending', () async {
    final information = List.generate(
      90,
      (i) =>
          'अनुच्छेद ${i + 1}: क्षत्रिय नियुक्ति प्राधिकारी न्यायालय नमूना सूचना।',
    ).join('\n\n');
    final body = '$information\n${'क्षत्रिय' * 150}\nअंतिम डाक सूचना पूर्ण।';
    final data = await DakExportService.pdf(
      [
        DakRecord(
          receivedDate: '2026-12-13',
          category: DakCategory.other,
          informationText: body,
          notes: 'UnselectedPrivateNote',
        ),
      ],
      columns: ['information_text'],
    );
    final document = await PdfDocument.openData(data);
    try {
      expect(document.pages.length, greaterThan(1));
      final text = StringBuffer();
      for (final page in document.pages) {
        text.write((await page.loadText())!.fullText);
      }
      final extracted = compact(text.toString())
          .replaceAll(compact('कोर्ट पैरवी — डाक रजिस्टर'), '')
          .replaceAll(RegExp(r'पृष्ठ\d+'), '');
      for (final line in body.split('\n').where((line) => line.isNotEmpty)) {
        expect(extracted, contains(compact(line)));
      }
      expect(extracted, isNot(contains('UnselectedPrivateNote')));
    } finally {
      await document.dispose();
    }
  });
}
