import 'package:flutter_test/flutter_test.dart';

import '../lib/models/dak_record.dart';
import '../lib/utils/dak_person_edit.dart';

void main() {
  test('combined editor preserves roles and multiline opponent addresses', () {
    const category = DakCategory.application1734;
    final original = {
      'applicant_name': 'सुरेश कुमार',
      'address': 'शाहपुर',
      'opponent_name': '1. राधेलाल, निवासी जैदपुर\n2. सागर, निवासी ग्राम ब',
      'opponent_address': '',
    };
    final parsed = DakPersonEdit.parse(
      category,
      DakPersonEdit.format(category, original),
    );
    for (final entry in original.entries) {
      expect(parsed[entry.key], entry.value);
    }
  });
  test('omitted roles remain; empty labels clear explicitly', () {
    final result = DakPersonEdit.parse(
      DakCategory.application1734,
      'प्रार्थी: नया नाम\nपता:',
    );
    expect(result, {'applicant_name': 'नया नाम', 'address': ''});
    expect(result.containsKey('opponent_name'), isFalse);
  });
  test('duplicate and invalid legal roles are rejected', () {
    expect(
      () => DakPersonEdit.parse(
        DakCategory.application1734,
        'प्रार्थी: राम\nप्रार्थी: श्याम',
      ),
      throwsFormatException,
    );
    expect(
      () => DakPersonEdit.parse(
        DakCategory.application1734,
        'अभियुक्त का नाम: राम',
      ),
      throwsFormatException,
    );
    expect(
      () => DakPersonEdit.parse(DakCategory.application1734, 'बिना भूमिका नाम'),
      throwsFormatException,
    );
  });
  test('editing the applicant does not clear opponents or an unassigned older address', () {
    const record = DakRecord(
      receivedDate: '2026-12-12',
      category: DakCategory.application1734,
      fields: {
        'applicant_name': 'नमूना नाम',
        'father_name': 'नमूना पिता',
        'address': 'नमूना घर',
        'opponent_name': 'दूसरा व्यक्ति',
        'opponent_address': 'दूसरा पता',
      },
    );
    expect(
      DakPersonEdit.editIdentity(
        record,
        'applicant_name',
        record.personIdentity('applicant_name'),
      ),
      isEmpty,
    );
    expect(
      DakPersonEdit.editIdentity(
        record,
        'applicant_name',
        'नया नाम पिता नमूना पिता',
      ),
      {'applicant_name': 'नया नाम पिता नमूना पिता', 'address': ''},
    );
    final verification = record.copyWith(
      category: DakCategory.suretyVerification,
      fields: {
        'accused_name': 'पहला नाम',
        'surety_name': 'दूसरा नाम',
        'address': 'बिना भूमिका पता',
      },
    );
    expect(
      DakPersonEdit.editIdentity(verification, 'accused_name', 'संपादित नाम'),
      {'accused_name': 'संपादित नाम'},
    );
  });
}
