import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/ocr_page_layout.dart';
import 'package:court_pairvi_register/utils/smart_parser_core.dart';

void main() {
  test('weighted ranking never converts contradictory categories into a single letter', () {
    const text = 'साक्षी सम्मन\nसाक्षी: राम\nजमानतदार सत्यापन\nजमानतदार: मोहन';
    final scores = DakOcrParser.categoryScores(text);
    expect(scores.keys, containsAll([DakCategory.witnessSummons, DakCategory.suretyVerification]));
    expect(scores[DakCategory.witnessSummons], greaterThan(0));
    final result = DakOcrParser.parse(text);
    expect(result.category, isNull);
    expect(result.requiresDocumentSplit, isTrue);
    expect(result.fields, isEmpty);
  });

  test('confirmed generic heading round trip, scope, conflict and removal', () {
    const heading = 'विशेष अनुपालन प्रेषण पत्र';
    final old = DakLearning.empty.addHeading(heading, DakCategory.surrenderNotice);
    final learned = old.add(DakCategory.witnessSummons, 'अपराध क्रमांक', 'crime_no');
    final decoded = DakLearning.decode(learned.encode());
    expect(decoded.categoryForHeading(heading), DakCategory.surrenderNotice);
    expect(decoded.forCategory(DakCategory.witnessSummons)['अपराध क्रमांक'], 'crime_no');
    final result = DakOcrParser.parse('$heading\nअभियुक्त: राम', learning: decoded);
    expect(result.category, DakCategory.surrenderNotice);
    expect(result.fields['accused_name'], 'राम');
    expect(DakOcrParser.parse('दूसरा $heading\nअभियुक्त: राम', learning: decoded).category, isNull);
    expect(decoded.removeHeading(heading).categoryForHeading(heading), isNull);
    expect(() => old.addHeading(heading, DakCategory.witnessSummons), throwsFormatException);
    expect(() => old.addHeading('राम प्रसाद आवेदन', DakCategory.surrenderNotice), throwsFormatException);
    expect(() => old.addHeading('अपराध संख्या 123', DakCategory.surrenderNotice), throwsFormatException);
    final conflict = old.addHeading('साक्षी सम्मन', DakCategory.surrenderNotice);
    expect(DakOcrParser.parse('साक्षी सम्मन', learning: conflict).category, isNull);
  });

  test('positioned Dak table only maps exact headers and geometrically separated cells', () {
    const boxes = [
      OcrTextBox('अपराध संख्या', 0, 0, 90, 10),
      OcrTextBox('तारीख पेशी', 200, 0, 285, 10),
      OcrTextBox('अभियुक्त का नाम', 400, 0, 505, 10),
      OcrTextBox('25/2026', 0, 20, 65, 30),
      OcrTextBox('15/12/26', 200, 20, 270, 30),
      OcrTextBox('राम', 400, 20, 435, 30),
    ];
    final layout = OcrPageLayout.reconstruct(boxes);
    expect(layout.text, contains('अपराध संख्या | तारीख पेशी | अभियुक्त का नाम'));
    final result = DakOcrParser.parse('गिरफ्तारी वारंट\n' + layout.text);
    expect(result.fields['crime_no'], '25/2026');
    expect(result.fields['next_date'], '2026-12-15');
    expect(result.fields['accused_name'], 'राम');
    final twoRows = OcrPageLayout.reconstruct([...boxes,
      const OcrTextBox('26/2026', 0, 40, 65, 50),
      const OcrTextBox('16/12/26', 200, 40, 270, 50),
      const OcrTextBox('मोहन', 400, 40, 435, 50),
    ]);
    expect(DakOcrParser.parse('गिरफ्तारी वारंट\n' + twoRows.text).requiresDocumentSplit, isTrue);
    expect(SmartParserCore.tableField('नाम राम'), isNull);
  });

  test('numbered opponents retain row-linked names and addresses', () {
    final result = DakOcrParser.parse('173(4) BNSS प्रार्थना पत्र\n'
      'प्रार्थी: राम\nपता: ग्राम अ\nविपक्षीगण:\n'
      '1. मोहन, निवासी ग्राम ब\n2. श्याम, निवासी ग्राम स');
    expect(result.fields['opponent_name'],
      '1. मोहन निवासी ग्राम ब\n2. श्याम निवासी ग्राम स');
    expect(result.fields['opponent_address'], '1. ग्राम ब\n2. ग्राम स');
    expect(result.fields['address'], 'ग्राम अ');
    expect(result.fields['crime_no'], isNull);
  });

  DakIntakeCandidate proposal(int page, Map<String,String> fields, {
    DakCategory category = DakCategory.witnessSummons,
    bool split = false,
  }) => DakIntakeCandidate(category: category, fields: fields,
    originalText: 'साक्षी सम्मन\nसाक्षी: राम', sourcePages: [
      DakIntakeSourcePage(attachmentIndex: 0, documentName: 'sample.pdf',
        page: page, uploadedPage: page)],
    evidence: fields.map((key, value) => MapEntry(key, value)),
    requiresDocumentSplit: split);

  test('local and AI proposals reconcile only one unambiguous original page', () {
    final local = [
      proposal(1, {'recipient_name':'राम','crime_no':'12/2026'}),
      proposal(2, {'recipient_name':'मोहन'}),
    ];
    final ai = [
      proposal(1, {'recipient_name':'श्याम','court_name':'CJM-18'}),
      proposal(3, {'recipient_name':'अन्य'}),
    ];
    final merged = DakIntakeService.reconcileLocalAndAi(local, ai);
    expect(merged.length, 2);
    expect(merged.first.fields['recipient_name'], isNull);
    expect(merged.first.conflictedFields, contains('recipient_name'));
    expect(merged.first.fields['crime_no'], '12/2026');
    expect(merged.first.fields['court_name'], 'CJM-18');
    expect(merged.last.fields['recipient_name'], 'मोहन');
    final restored = DakIntakeCandidate.fromJson(merged.first.toJson());
    expect(restored.conflictedFields, contains('recipient_name'));
    final ambiguous = DakIntakeService.reconcileLocalAndAi(
      [proposal(1, {}, split: true)], [proposal(1, {'recipient_name':'राम'})]);
    expect(ambiguous.single.requiresDocumentSplit, isTrue);
    expect(ambiguous.single.fields, isEmpty);
    expect(() => DakIntakeService.merge([ambiguous.single, local.last]), throwsFormatException);
  });

  test('evidence strength is heuristic and date conflict cannot be accepted', () {
    final result = DakOcrParser.parse('साक्षी सम्मन\nसाक्षी: राम\n'
      'तारीख पेशी: 15/12/26\nतारीख पेशी: 16/12/26');
    expect(result.fieldEvidencePoints('recipient_name'), greaterThan(0));
    expect(result.fieldEvidencePoints('next_date'), 0);
    expect(result.needsFieldReview, isTrue);
  });
}
