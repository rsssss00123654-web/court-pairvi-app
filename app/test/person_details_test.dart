import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/models/person_details.dart';

void main() {
  const details = PersonDetails(relationship: 'पुत्र', relativeName: 'सीताराम',
      residence: 'रामनगर', policeStation: 'रामनगर', district: 'बाराबंकी');
  test('legacy rows retain identity and default only new fields to unknown', () {
    final w = WitnessItem.fromMap({'id': 7, 'case_id': 4, 'name': 'राम', 'role': 'PW'});
    final a = AccusedItem.fromMap({'id': 8, 'case_id': 4, 'name': 'मोहन'});
    expect(w.details.isEmpty, isTrue);
    expect(a.details.isEmpty, isTrue);
    expect(w.id, 7);
    expect(a.id, 8);
  });
  test('witness and accused details round trip independently', () {
    const w = WitnessItem(id: 7, caseId: 4, name: 'राम', role: 'PW', details: details);
    const a = AccusedItem(id: 8, caseId: 4, name: 'राम');
    expect(WitnessItem.fromMap(w.toMap()).details.toMap(), details.toMap());
    expect(AccusedItem.fromMap(a.toMap()).details.isEmpty, isTrue);
    expect(w.toMap()['case_id'], 4);
    expect(w.toMap()['person_police_station'], 'रामनगर');
  });
  test('new details preserve original spelling and support clearing', () {
    expect(PersonDetails.fromMap(details.toMap()).summary, contains('सीताराम'));
    expect(const PersonDetails().toMap().values.every((v) => v.isEmpty), isTrue);
    expect(const PersonDetails(residence: ' गाँव १२ ').toMap()['residence'], 'गाँव १२');
  });
}
