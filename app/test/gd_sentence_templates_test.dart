import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/utils/gd_sentence_templates.dart';

import 'support/dak_learning_store.dart';

void main() {
  const record = DakRecord(
    receivedDate: '2026-12-14',
    category: DakCategory.application1734,
    fields: {'applicant_name': 'परीक्षण', 'next_date': '2026-12-25'},
  );
  test('simultaneous template edits preserve both categories', () async {
    final store = TestDakLearningStore();
    final other = record.copyWith(category: DakCategory.highCourt, fields: {});
    await Future.wait([
      GdSentenceTemplates.save(record, 'प्रार्थी {applicant_name}', store: store),
      GdSentenceTemplates.save(other, '{letter_type}', store: store),
    ]);
    expect(await GdSentenceTemplates.load(record, store: store), 'प्रार्थी {applicant_name}');
    expect(await GdSentenceTemplates.load(other, store: store), '{letter_type}');
  });
  test('GD templates can select combined identity without broadening old name slots', () {
    const witness = DakRecord(
      receivedDate: '2026-12-13',
      category: DakCategory.witnessSummons,
      fields: {
        'recipient_name': 'नमूना व्यक्ति पति नमूना संबंधी निवासी उदाहरण ग्राम',
        'witness_phone': '9000000001',
      },
    );
    expect(
      GdSentenceTemplates.render(witness, 'साक्षी {recipient_name}'),
      'साक्षी नमूना व्यक्ति।',
    );
    final rendered = GdSentenceTemplates.render(
      witness,
      'साक्षी {recipient_identity}',
    );
    expect(rendered, contains('पति नमूना संबंधी निवासी उदाहरण ग्राम'));
    expect(rendered, isNot(contains('9000000001')));
  });
  test('templates omit missing fields and preserve true date only', () {
    final text = GdSentenceTemplates.render(
      record,
      '{letter_type}\nन्यायालय {court_name}\nप्रार्थी {applicant_name}\nपेशी {next_date}',
    );
    expect(text, contains('परीक्षण'));
    expect(text, contains('25-12-2026'));
    expect(text, isNot(contains('न्यायालय')));
    expect(
      () => GdSentenceTemplates.render(record, 'अपराध {crime_no}'),
      throwsFormatException,
    );
  });

  test('combined GD sources use templates only when approved information is absent', () async {
    final store = TestDakLearningStore();
    await GdSentenceTemplates.save(
      record,
      'प्रार्थी {applicant_name}',
      store: store,
    );
    final batch = await GdSentenceTemplates.prepareSources([
      record.copyWith(id: 1),
      record.copyWith(id: 2, informationText: '  पहले जाँचा पाठ।  '),
    ], store: store);
    expect(batch[1], 'प्रार्थी परीक्षण।');
    expect(batch[2], '  पहले जाँचा पाठ।  ');
  });

  test(
    'saved templates stay scoped to exact letter type and reset safely',
    () async {
      final store = TestDakLearningStore();
      const text = '{letter_type}\n{applicant_name}';
      await GdSentenceTemplates.save(record, text, store: store);
      expect(await GdSentenceTemplates.load(record, store: store), text);
      expect(
        await GdSentenceTemplates.prepare(record, store: store),
        contains('परीक्षण'),
      );
      const vehicle = DakRecord(
        receivedDate: '2026-12-14',
        category: DakCategory.vehicleRelease,
        fields: {'subject': DakRecord.vehicleApplicationType},
      );
      expect(await GdSentenceTemplates.load(vehicle, store: store), isNull);
      await GdSentenceTemplates.save(record, null, store: store);
      expect(await GdSentenceTemplates.load(record, store: store), isNull);
    },
  );
}
