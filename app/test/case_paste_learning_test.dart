import 'package:court_pairvi_register/services/case_parser_learning.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/dak_learning_store.dart';

void main() {
  test('a taught alias fills fresh facts across formats, without storing sample', () async {
    final store = TestDakLearningStore();
    const first = '• **सुनवाई दिवस**: 25/01/2027';
    final unresolved = CaseTextEntry.parse(first);
    expect(unresolved.canFill,isFalse);
    expect(unresolved.teachable.single.label,'सुनवाई दिवस');
    expect(await CaseParserLearning.teachPaste('सुनवाई दिवस','25/01/2027','next_date',store:store),isTrue);
    expect(store.values.values.join(),isNot(contains('25/01/2027')));
    final learned = await CaseParserLearning.readPaste(store:store);
    expect(learned['सुनवाई दिवस'],'next_date');
    for (final pasted in [
      '| विवरण | मान |\n| --- | --- |\n| सुनवाई दिवस | 26/01/2027 |',
      'सुनवाई दिवस\t27/01/2027',
      'मुकदमा संख्या\tसुनवाई दिवस\n12/2026\t28/01/2027',
      'मुकदमा संख्या,सुनवाई दिवस\n12/2026,29/01/2027',
    ]) {
      final found = CaseTextEntry.parse(pasted,learned:learned);
      expect(found.proposal.value('next_date'),isNotEmpty,reason:pasted);
      expect(found.proposal.value('next_date'),isNot('2027-01-25'));
    }
    expect(CaseTextEntry.parse('सुनवाई दिवस: 31/02/2027',learned:learned)
        .proposal.value('next_date'),isEmpty);
    await CaseParserLearning.reset(store:store);
    expect(await CaseParserLearning.readPaste(store:store),isEmpty);
  });

  test('do not teach phone or person labels, invalid samples, ambiguity, conflicts', () async {
    final store = TestDakLearningStore();
    expect(await CaseParserLearning.teachPaste('राम कुमार','25/01/2027','next_date',store:store),isFalse);
    expect(await CaseParserLearning.teachPaste('राम कुमार सुनवाई दिवस','25/01/2027','next_date',store:store),isFalse);
    expect(CaseTextEntry.parse('न्यायालय का क्रमांक: 17').teachable.single.label,'न्यायालय का क्रमांक');
    expect(await CaseParserLearning.teachPaste('साक्षी नंबर','25/01/2027','next_date',store:store),isFalse);
    expect(await CaseParserLearning.teachPaste('सुनवाई दिवस','31/02/2027','next_date',store:store),isFalse);
    expect(await CaseParserLearning.teachPaste('सुनवाई दिवस','25/01/2027','cognizance_date',store:store),isFalse);
    expect(CaseTextEntry.parse('सुनवाई दिवस: 25/01/2027?').teachable,isEmpty);
    expect(CaseTextEntry.parse('सुनवाई दिवस: 25/01/2027\nसुनवाई दिवस: 26/01/2027').teachable,isEmpty);
    expect(CaseTextEntry.parse('आरोप पत्र की तिथि: 25/01/2027').teachable,isEmpty);
    expect(CaseTextEntry.parse('साक्षी: नमूना साक्षी\nसुनवाई दिवस: 25/01/2027').teachable,isEmpty);
    expect(CaseTextEntry.parse('मुकदमा संख्या: 17\nमुकदमा संख्या: 18\nसुनवाई दिवस: 25/01/2027').teachable,isEmpty);
    expect(await CaseTextEntry.teach('मुकदमा सं०','52/2026','crime_no',store:store),isFalse);
    expect(await CaseParserLearning.teachPaste('तारीख पेशी','52/2026','crime_no',store:store),isFalse);
    expect(await CaseTextEntry.teach('सुनवाई दिवस','नमूना थाना','thana',store:store),isFalse);
    expect(store.values,isEmpty);
    expect(await CaseParserLearning.teachPaste('सुनवाई दिवस','25/01/2027','next_date',store:store),isTrue);
    expect(await CaseParserLearning.teachPaste('सुनवाई दिवस','52/2026','case_no',store:store),isFalse);
  });
  test('explicit court and case police-station headings stay outside person scope', () async {
    final store = TestDakLearningStore();
    expect(await CaseTextEntry.teach('सुनवाई न्यायालय','CJM-18','court',store:store),isTrue);
    expect(await CaseTextEntry.teach('पंजीकृत थाना','नमूना थाना','thana',store:store),isTrue);
    final learned = await CaseParserLearning.readPaste(store:store);
    final parsed = CaseTextEntry.parse('साक्षी: नमूना गवाह\nसुनवाई न्यायालय: CJM-17\nपंजीकृत थाना: अलग थाना',learned:learned);
    expect(parsed.proposal.value('court'),'CJM-17');
    expect(parsed.proposal.value('thana'),'अलग थाना');
    expect(parsed.proposal.people.single.value('person_police_station'),isEmpty);
  });

}
