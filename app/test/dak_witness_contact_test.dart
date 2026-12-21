import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_witness_contact.dart';
import 'package:flutter_test/flutter_test.dart';

DakRecord sample({
  DakCategory category = DakCategory.witnessSummons,
  String witness = 'नमूना साक्षी पुत्र नमूना लाल निवासी डेमो नगर',
  String phone = '९०००००००००',
  String hearing = '2026-12-25',
}) => DakRecord(
  category: category,
  receivedDate: '2026-12-21',
  dueDate: '2026-12-29',
  fields: {
    'recipient_name': witness,
    'witness_phone': phone,
    'next_date': hearing,
    'court_name': 'CJM 18',
    'case_no': '12/2024',
    'crime_no': '11/2024',
    'sections': '506 IPC',
  },
);

void main() {
  test(
    'only the witness name, explicit phone and actual hearing go in draft',
    () {
      final result = DakWitnessContact.fromRecord(sample())!;
      expect(result.name, 'नमूना साक्षी');
      expect(result.phone, '9000000000');
      expect(result.message, contains('25/12/2026'));
      expect(result.message, isNot(contains('29/12/2026')));
      expect(result.message, isNot(contains('नमूना लाल')));
      expect(result.message, isNot(contains('डेमो नगर')));
      expect(result.draftUri(whatsapp: true)?.path, '/919000000000');
      expect(result.draftUri(whatsapp: false)?.scheme, 'sms');
    },
  );

  test(
    'does not hand off for ambiguous witnesses, invalid dates or other Dak',
    () {
      expect(
        DakWitnessContact.fromRecord(sample(witness: 'पहला\\nदूसरा')),
        isNull,
      );
      expect(
        DakWitnessContact.fromRecord(sample(hearing: '2026-02-31')),
        isNull,
      );
      expect(DakWitnessContact.fromRecord(sample(hearing: '')), isNull);
      expect(DakWitnessContact.fromRecord(sample(phone: '00123')), isNull);
      expect(
        DakWitnessContact.fromRecord(sample(category: DakCategory.other)),
        isNull,
      );
    },
  );
}
