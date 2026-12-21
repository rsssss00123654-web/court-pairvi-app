import 'package:flutter_test/flutter_test.dart';

import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/utils/dak_auto_learning.dart';
import '../lib/utils/dak_learning.dart';
import '../lib/utils/dak_ocr_parser.dart';
import '../lib/utils/secure_settings.dart';

class _MemoryStore implements SecureValueStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

DakRecord _saved(DakCategory category, Map<String, String> fields) =>
    DakRecord(receivedDate: '2026-12-14', category: category, fields: fields);

void main() {
  const original = '''साक्षी सम्मन
| कॉलम | विवरण |
| --- | --- |
| न्यायालय | CJM 18 |
| एफआईआर संदर्भ | 71/2027 |
| साक्षी | नमूना व्यक्ति |''';

  test('a reviewed correction teaches only the label and is reused in typed formats', () async {
    final initial = DakIntakeService.fromText(original).single;
    expect(initial.fields['crime_no'], isNull);
    expect(initial.originalText, contains('| एफआईआर संदर्भ | 71/2027 |'));
    final store = _MemoryStore();
    final reviewed = _saved(initial.category, {
      ...initial.fields,
      'crime_no': '71/2027',
    });
    await DakAutoLearning.afterTypedSave(
      reviewed,
      source: initial.originalText,
      reviewedKeys: {'crime_no'},
      store: store,
    );
    final learned = await DakLearning.load(store: store);
    expect(learned.forTypedCategory(DakCategory.witnessSummons), {
      'एफआईआर संदर्भ': 'crime_no',
    });
    expect(learned.encode(), isNot(contains('71/2027')));
    expect(learned.encode(), isNot(contains('नमूना व्यक्ति')));
    for (final next in [
      'साक्षी सम्मन\nएफआईआर संदर्भ: 93/2028',
      original.replaceFirst('71/2027', '93/2028'),
      'साक्षी सम्मन\nएफआईआर संदर्भ\tन्यायालय\n93/2028\tCJM 18',
      'श्रेणी\tएफआईआर संदर्भ\nसाक्षी सम्मन\t93/2028',
    ]) {
      final proposal = DakIntakeService.fromText(
        next,
        learning: learned,
      ).single;
      expect(proposal.fields['crime_no'], '93/2028', reason: next);
      expect(proposal.originalText, contains('93/2028'));
      expect(proposal.originalText, contains(proposal.evidence['crime_no']!));
    }
  });

  test('no edit, duplicate unknown values and existing explicit fields never teach', () {
    final reviewed = _saved(DakCategory.witnessSummons, {
      'crime_no': '71/2027',
    });
    expect(
      DakAutoLearning.inferTyped(
        DakLearning.empty,
        reviewed,
        source: original,
        reviewedKeys: const {},
      ).encode(),
      '{}',
    );
    final duplicate = '$original\nएफआईआर संदर्भ: 71/2027';
    expect(
      DakAutoLearning.inferTyped(
        DakLearning.empty,
        reviewed,
        source: duplicate,
        reviewedKeys: {'crime_no'},
      ).encode(),
      '{}',
    );
    final explicit = '$original\nअपराध संख्या: 72/2027';
    expect(
      DakAutoLearning.inferTyped(
        DakLearning.empty,
        reviewed,
        source: explicit,
        reviewedKeys: {'crime_no'},
      ).encode(),
      '{}',
    );
    final privateLabel = 'साक्षी सम्मन\nनमूना व्यक्ति संदर्भ: 71/2027';
    expect(
      DakAutoLearning.inferTyped(
        DakLearning.empty,
        reviewed,
        source: privateLabel,
        reviewedKeys: {'crime_no'},
      ).encode(),
      '{}',
    );
  });

  test('typed alias does not replace explicit evidence or cross category and BNSS scope', () {
    final learned = DakAutoLearning.inferTyped(
      DakLearning.empty,
      _saved(DakCategory.witnessSummons, {'crime_no': '71/2027'}),
      source: original,
      reviewedKeys: {'crime_no'},
    );
    expect(
      DakIntakeService.fromText(
        'साक्षी सम्मन\nएफआईआर संदर्भ: 71/2027\nअपराध संख्या: 72/2027',
        learning: learned,
      ).single.fields['crime_no'],
      '72/2027',
    );
    expect(
      DakIntakeService.fromText(
        'अग्रिम जमानत\nएफआईआर संदर्भ: 71/2027',
        learning: learned,
      ).single.fields['crime_no'],
      isNull,
    );
    final petition = DakIntakeService.fromText(
      '173(4) BNSS प्रार्थना पत्र\nएफआईआर संदर्भ: 71/2027',
      learning: learned,
    ).single;
    expect(petition.fields['crime_no'], isNull);
    expect(petition.unmappedFields['crime_no'], isNull);
    expect(
      DakAutoLearning.inferTyped(
        learned,
        _saved(DakCategory.application1734, {'crime_no': '71/2027'}),
        source: petition.originalText,
        reviewedKeys: {'crime_no'},
      ).encode(),
      learned.encode(),
    );
  });

  test(
    'only actual typed candidates carry draft provenance; OCR stays separate',
    () {
      final typed = DakIntakeService.fromText(original).single;
      expect(DakIntakeCandidate.fromJson(typed.toJson()).isTypedPaste, isTrue);
      final legacy = Map<String, dynamic>.from(typed.toJson())
        ..remove('isTypedPaste');
      expect(DakIntakeCandidate.fromJson(legacy).isTypedPaste, isFalse);
      expect(
        DakOcrParser.parse('साक्षी सम्मन\nएफआईआर संदर्भ: 71/2027')
            .fields['crime_no'],
        isNull,
      );
    },
  );
}
