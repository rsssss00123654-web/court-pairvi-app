import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/utils/dak_auto_learning.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/dak_person_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('project a legacy role without editing stored data', () {
    const old = DakRecord(
      receivedDate: '2026-12-21',
      category: DakCategory.mediation,
      fields: {
        'recipient_name': 'उदाहरण व्यक्ति',
        'father_name': 'नमूना पिता',
        'address': 'ग्राम उदाहरण',
      },
    );
    expect(
      old.personIdentity('recipient_name'),
      'उदाहरण व्यक्ति पिता नमूना पिता निवासी ग्राम उदाहरण',
    );
    expect(old.personNamesOnly('recipient_name'), 'उदाहरण व्यक्ति');
    expect(old.fields['recipient_name'], 'उदाहरण व्यक्ति');
    expect(DakRecord.fromMap(old.toMap()).fields, old.fields);
  });

  test(
    'numbered legacy addresses pair only on explicit unique row numbers',
    () {
      const record = DakRecord(
        receivedDate: '2026-12-21',
        category: DakCategory.application1734,
        fields: {
          'opponent_name': '1. पहला नाम\n2. दूसरा नाम',
          'opponent_address': '2. ग्राम दूसरा\n1. ग्राम पहला',
          'applicant_name': 'नमूना आवेदक',
          'address': 'ग्राम आवेदक',
        },
      );
      expect(
        record.personIdentity('opponent_name'),
        '1. पहला नाम निवासी ग्राम पहला\n2. दूसरा नाम निवासी ग्राम दूसरा',
      );
      expect(record.personDetails, isNot(contains('विपक्षी का पता:')));
      expect(
        record.personNamesOnly('opponent_name'),
        '1. पहला नाम\n2. दूसरा नाम',
      );
      expect(
        DakPersonIdentity.combine(
          '1. पहला नाम\n2. दूसरा नाम',
          address: 'ग्राम अज्ञात',
        ),
        '1. पहला नाम\n2. दूसरा नाम',
      );
      expect(DakPersonIdentity.namesOnly('पहला नाम\nग्राम उदाहरण'), 'पहला नाम');
    },
  );

  test('legacy shared surety address is not attributed to either role', () {
    const record = DakRecord(
      receivedDate: '2026-12-21',
      category: DakCategory.suretyVerification,
      fields: {
        'accused_name': 'नमूना अभियुक्त',
        'surety_name': 'नमूना जमानतदार',
        'address': 'ग्राम उदाहरण',
      },
    );
    expect(record.personIdentity('accused_name'), 'नमूना अभियुक्त');
    expect(record.personIdentity('surety_name'), 'नमूना जमानतदार');
    expect(record.personDetails, contains('पता: ग्राम उदाहरण'));
  });

  test('text and scanned OCR use the same scoped witness identity and separate contact', () {
    const text =
        'साक्षी सम्मन\nसाक्षी: नमूना व्यक्ति पति उदाहरण व्यक्ति निवासी ग्राम परीक्षण\n'
        'मोबाइल नंबर: ९०००००००००\nतारीख पेशी: 25/12/2026';
    final typed = DakIntakeService.fromText(text).single;
    final scanned = DakOcrParser.parse(text);
    const identity = 'नमूना व्यक्ति पति उदाहरण व्यक्ति निवासी ग्राम परीक्षण';
    expect(typed.fields['recipient_name'], identity);
    expect(scanned.fields['recipient_name'], identity);
    expect(typed.fields['witness_phone'], '9000000000');
    expect(scanned.fields['witness_phone'], '9000000000');
    expect(scanned.fields['father_name'], isNull);
  });

  test('keep several explicitly labelled people separate and do not share a contact', () {
    final candidate = DakOcrParser.parse(
      'साक्षी सम्मन\n'
      'साक्षी: पहला नाम पुत्र प्रथम संबंधी\nपता: ग्राम पहला\nमोबाइल नंबर: 9000000000\n'
      'साक्षी: दूसरा नाम पत्नी द्वितीय संबंधी\nपता: ग्राम दूसरा\nमोबाइल नंबर: 8000000000',
    );
    expect(
      candidate.fields['recipient_name'],
      '1. पहला नाम पुत्र प्रथम संबंधी निवासी ग्राम पहला\n2. दूसरा नाम पत्नी द्वितीय संबंधी निवासी ग्राम दूसरा',
    );
    expect(candidate.fields['witness_phone'], isNull);
    expect(candidate.fields['address'], isNull);
  });

  test('two scoped witnesses establish a third name-only row', () {
    final result = DakOcrParser.parse(
      'साक्षी सम्मन\n'
      'साक्षी: पहला नाम पुत्र प्रथम संबंधी\nपता: ग्राम पहला\n'
      'साक्षी: दूसरा नाम पत्नी द्वितीय संबंधी\nपता: ग्राम दूसरा\n'
      'साक्षी: तीसरा नाम\nसाक्षी का मोबाइल नंबर: 9000000000',
    );
    expect(
      result.fields['recipient_name'],
      '1. पहला नाम पुत्र प्रथम संबंधी निवासी ग्राम पहला\n'
      '2. दूसरा नाम पत्नी द्वितीय संबंधी निवासी ग्राम दूसरा\n3. तीसरा नाम',
    );
    expect(result.fields['witness_phone'], isNull);
    expect(result.fields['father_name'], isNull);
    expect(result.fields['address'], isNull);
  });

  test('a numbered plural witness list preserves its name-only row', () {
    final result = DakOcrParser.parse(
      'साक्षी सम्मन\nसाक्षीगण:\n'
      '1. पहला नाम पुत्र प्रथम संबंधी निवासी ग्राम पहला\n'
      '2. दूसरा नाम पत्नी द्वितीय संबंधी निवासी ग्राम दूसरा\n'
      '3. तीसरा नाम',
    );
    expect(
      result.fields['recipient_name'],
      '1. पहला नाम पुत्र प्रथम संबंधी निवासी ग्राम पहला\n'
      '2. दूसरा नाम पत्नी द्वितीय संबंधी निवासी ग्राम दूसरा\n3. तीसरा नाम',
    );
    expect(result.fields['father_name'], isNull);
    expect(result.fields['address'], isNull);
    expect(result.fields['witness_phone'], isNull);
  });

  test('repeated bare witness labels are conflicts, not a numbered list', () {
    final result = DakOcrParser.parse(
      'साक्षी सम्मन\nसाक्षी: पहला नाम\nसाक्षी: दूसरा नाम',
    );
    expect(result.fields['recipient_name'], isNull);
    expect(result.conflictedFields, contains('recipient_name'));
  });

  test(
    'device number and phone from a different witness role are not imported',
    () {
      final device = DakOcrParser.parse(
        'मोबाइल रिलीज़ प्रार्थना पत्र\n'
        'आवेदक: नमूना व्यक्ति\nमोबाइल नंबर: 9000000000',
        fallbackToOther: true,
      );
      expect(device.fields['witness_phone'], isNull);
      expect(device.fields['document_details'], contains('9000000000'));
      final unrelated = DakOcrParser.parse(
        'साक्षी सम्मन\nसाक्षी: नमूना व्यक्ति\n'
        'अभियुक्त: उदाहरण व्यक्ति\nमोबाइल नंबर: 9000000000',
      );
      expect(unrelated.fields['recipient_name'], 'नमूना व्यक्ति');
      expect(unrelated.fields['witness_phone'], isNull);
    },
  );

  test('learning keeps only a confirmed role label, never identity values or phone', () {
    const origin =
        'साक्षी सम्मन\nसमन प्राप्तकर्ता का नाम: नमूना व्यक्ति\n'
        'साक्षी का मोबाइल नंबर: 9000000000';
    const record = DakRecord(
      receivedDate: '2026-12-21',
      category: DakCategory.witnessSummons,
      fields: {
        'recipient_name':
            'नमूना व्यक्ति पिता उदाहरण व्यक्ति निवासी ग्राम परीक्षण',
        'witness_phone': '9000000000',
      },
    );
    final rules = DakAutoLearning.infer(
      DakLearning.empty,
      record,
      source: origin,
    );
    expect(
      rules.forCategory(DakCategory.witnessSummons)['समन प्राप्तकर्ता का नाम'],
      'recipient_name',
    );
    expect(rules.encode(), isNot(contains('नमूना व्यक्ति')));
    expect(rules.encode(), isNot(contains('9000000000')));
  });

  test('AI cannot set a contact without a role-labelled quote', () {
    expect(
      DakOcrParser.hasFieldRole(
        'witness_phone',
        '9000000000',
        'साक्षी का मोबाइल नंबर: 9000000000',
      ),
      isTrue,
    );
    expect(
      DakOcrParser.hasFieldRole(
        'witness_phone',
        '9000000000',
        'मोबाइल रिलीज़; मोबाइल नंबर: 9000000000',
      ),
      isFalse,
    );
    final plan = PairviAiPlan(
      PairviAiAction.caseDraft,
      cases: [
        PairviAiCase([
          PairviAiValue('dak_category', 'witnessSummons', 'साक्षी सम्मन', 0),
          PairviAiValue(
            'recipient_name',
            'नमूना व्यक्ति',
            'साक्षी: नमूना व्यक्ति',
            0,
          ),
          PairviAiValue(
            'witness_phone',
            '9000000000',
            'मोबाइल नंबर: 9000000000',
            0,
          ),
        ], []),
      ],
    );
    final candidate = DakIntakeService.fromPlan(
      plan,
      originalText: 'साक्षी सम्मन\nसाक्षी: नमूना व्यक्ति पुत्र उदाहरण व्यक्ति निवासी ग्राम परीक्षण',
    ).single;
    expect(
      candidate.fields['recipient_name'],
      contains('पुत्र उदाहरण व्यक्ति निवासी ग्राम परीक्षण'),
    );
    expect(candidate.fields['witness_phone'], isNull);
  });
  test('AI unscoped legacy components cannot attach to a witness', () {
    final plan = PairviAiPlan(
      PairviAiAction.caseDraft,
      cases: [
        PairviAiCase([
          PairviAiValue('dak_category', 'witnessSummons', 'साक्षी सम्मन', 0),
          PairviAiValue(
            'recipient_name',
            'नमूना व्यक्ति',
            'साक्षी: नमूना व्यक्ति',
            0,
          ),
          PairviAiValue('address', 'ग्राम अन्य', 'पता: ग्राम अन्य', 0),
        ], []),
      ],
    );
    final candidate = DakIntakeService.fromPlan(plan).single;
    expect(candidate.fields['recipient_name'], 'नमूना व्यक्ति');
    expect(candidate.fields['address'], isNull);
    expect(candidate.unmappedFields['address'], 'ग्राम अन्य');
  });
}
