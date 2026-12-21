import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/models/dak_record.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/services/pairvi_ai.dart';
import '../lib/utils/dak_ocr_parser.dart';
import '../lib/utils/printed_ocr_parser.dart';

void main() {
  const heading = 'साक्षी सम्मन\n';
  const bare = 'साक्षी: नीलम देवी';
  const combined = 'नीलम देवी पति उदाहरण सिंह निवासी नमूना ग्राम';
  const full = 'साक्षी: $combined';
  const phone = 'साक्षी का मोबाइल नंबर: 9000000000';

  test(
    'ADR category needs a heading or labelled court/subject, not an address',
    () {
      for (final address in [
        'ग्राम ADR नगर',
        'ग्राम ए०डी०आर० नगर',
        'मध्यस्थता केन्द्र के सामने',
        'ग्राम A, ADR नगर',
      ]) {
        final result = DakIntakeService.fromText(
          '$heading$bare\nपता: $address\nतारीख पेशी: 25/12/2026',
        ).single;
        expect(result.category, DakCategory.witnessSummons);
        expect(result.requiresDocumentSplit, isFalse);
        expect(result.fields['recipient_name'], contains(address));
        expect(result.fields['next_date'], '2026-12-25');
      }
      for (final source in [
        'ADR',
        'ए०डी०आर० भवन',
        'मध्यस्थता केन्द्र के नोटिस',
        'न्यायालय का नाम: ADR',
        'कोर्ट ADR',
        'विषय: ADR नोटिस',
        'नोटिस, न्यायालय: ADR, प्राप्तकर्ता: नीलम देवी',
      ]) {
        expect(DakOcrParser.categoriesIn(source), [
          DakCategory.mediation,
        ], reason: source);
      }
      final two = DakOcrParser.parse(
        '$heading$bare\nमध्यस्थता केन्द्र के नोटिस',
      );
      expect(two.requiresDocumentSplit, isTrue);
      expect(
        two.categories,
        containsAll([DakCategory.witnessSummons, DakCategory.mediation]),
      );
    },
  );

  DakIntakeCandidate ocr(List<String> readings) =>
      DakIntakeService.fromLocalPhotoScan(
        PrintedOcrParser.parseAlternatives([readings]),
        'synthetic.png',
      );

  test(
    'same-page full OCR identity wins against its bare name in either order',
    () {
      for (final readings in [
        ['$heading$bare\n$phone', '$heading$full'],
        ['$heading$full', '$heading$bare\n$phone'],
      ]) {
        final result = ocr(readings);
        expect(result.fields['recipient_name'], combined);
        expect(result.evidence['recipient_name'], full);
        expect(result.fields['witness_phone'], '9000000000');
        expect(result.conflictedFields, isEmpty);
      }
    },
  );

  test(
    'conflicting same-page witnesses lose even identical dependent facts',
    () {
      final result = ocr([
        '$heading$bare\nपिता: उदाहरण सिंह\nपता: नमूना ग्राम\n$phone\n'
            'अपराध संख्या: 012/2026',
        '${heading}साक्षी: लीला देवी\nपिता: उदाहरण सिंह\n'
            'पता: नमूना ग्राम\n$phone\nअपराध संख्या: 012/2026',
      ]);
      const blocked = {
        'recipient_name',
        'father_name',
        'address',
        'witness_phone',
      };
      expect(result.fields, {'crime_no': '012/2026'});
      expect(result.conflictedFields, containsAll(blocked));
      expect(result.evidence.keys.toSet().intersection(blocked), isEmpty);
      expect(result.unmappedFields.keys.toSet().intersection(blocked), isEmpty);
    },
  );

  test(
    'never stitch two competing fuller identities or cross physical pages',
    () {
      final incompatible = ocr([
        '$heading$full',
        '${heading}साक्षी: नीलम देवी निवासी दूसरा ग्राम',
      ]);
      expect(incompatible.fields['recipient_name'], isNull);
      expect(incompatible.conflictedFields, contains('recipient_name'));
      final pages = DakIntakeService.fromLocalPdf(
        PrintedOcrParser.parsePages(['$heading$bare', '$heading$full'])
            .withSourceDocuments(['same-file', 'same-file']),
        name: 'synthetic.pdf',
        originalPages: [31, 32],
      );
      expect(pages.map((p) => p.fields['recipient_name']), [
        'नीलम देवी',
        combined,
      ]);
      expect(pages.map((p) => p.sourcePages.single.page), [31, 32]);
    },
  );

  test('same-source AI enrichment of local bare identity is review-only', () {
    final local = ocr(['$heading$bare']);
    final recognized = DakIntakeService.fromPlan(
      const PairviAiPlan(
        PairviAiAction.caseDraft,
        cases: [
          PairviAiCase([
            PairviAiValue('dak_category', 'witnessSummons', heading, 1),
            PairviAiValue('recipient_name', combined, full, 1),
            PairviAiValue('witness_phone', '9000000000', phone, 1),
          ], []),
        ],
      ),
      attachments: [
        PairviAiAttachment(
          name: 'synthetic.png',
          bytes: Uint8List(8),
          mimeType: 'image/png',
          pages: 1,
        ),
      ],
    );
    expect(recognized.single.fields['recipient_name'], combined);
    expect(recognized.single.fields['witness_phone'], '9000000000');
    final result = DakIntakeService.reconcileLocalAndAi([
      local,
    ], recognized).single;
    expect(result.fields['recipient_name'], 'नीलम देवी');
    expect(result.evidence['recipient_name'], bare);
    expect(result.fields['witness_phone'], isNull);
    expect(result.unmappedFields['recipient_name'], isNull);
    expect(result.conflictedFields, isEmpty);
    expect(result.warnings, contains(contains('AI सुझाव, स्वतः नहीं भरा')));
    expect(
      DakIntakeCandidate.fromJson(result.toJson()).warnings,
      contains(contains(combined)),
    );
  });

  test('true local/AI witness conflict withholds local phone and address', () {
    final local = ocr(['$heading$bare\nपता: नमूना ग्राम\n$phone']);
    final different = ocr([
      '${heading}साक्षी: लीला देवी\nपता: नमूना ग्राम\n$phone',
    ]);
    final result = DakIntakeService.reconcileLocalAndAi(
      [local],
      [different],
    ).single;
    final blocked = {'recipient_name', 'address', 'witness_phone'};
    expect(result.fields.keys.toSet().intersection(blocked), isEmpty);
    expect(result.evidence.keys.toSet().intersection(blocked), isEmpty);
    expect(result.conflictedFields, containsAll(blocked));
  });
}
