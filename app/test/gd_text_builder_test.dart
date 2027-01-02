import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/utils/gd_text_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('valid long person rows and legacy Other vehicle details survive GD generation', () {
    final names = List.generate(70, (i) => '${i + 1}. नमूना व्यक्ति पिता परीक्षण निवासी उदाहरण ग्राम').join('\n');
    expect(names.length, greaterThan(2000));
    final witness = DakRecord(receivedDate: '2026-12-13',
      category: DakCategory.witnessSummons, fields: {'recipient_name': names});
    expect(witness.validate, returnsNormally);
    expect(GdTextBuilder.fromFields(witness), contains(names));
    const vehicle = DakRecord(receivedDate: '2026-12-13',
      category: DakCategory.other,
      fields: {'subject': DakRecord.vehicleOrderType, 'vehicle_no': 'UP32 XY 1234'});
    expect(GdTextBuilder.fromFields(vehicle), contains('UP32 XY 1234'));
  });

  DakRecord record(
    DakCategory category, {
    Map<String, String> fields = const {},
    String information = '',
    String dueDate = '',
  }) => DakRecord(
    receivedDate: '2026-12-12',
    category: category,
    fields: fields,
    informationText: information,
    dueDate: dueDate,
    notes: 'INTERNAL NOTE MUST NOT ENTER GD',
    serialNumber: 'PRIVATE-SERIAL',
    caseId: 77,
    status: DakStatus.disposed,
  );

  test(
    'canonical information is exact and always takes precedence over fields',
    () {
      const information =
          '  मूल सूचना: नमूना व्यक्ति।\r\n\nपहली  पंक्ति\nदूसरी पंक्ति!  ';
      final item = record(
        DakCategory.other,
        information: information,
        fields: {'subject': 'अलग संरचित विषय'},
      );
      expect(GdTextBuilder.information(item), information);
      expect(
        GdTextBuilder.information(
          item.copyWith(fields: {'subject': 'बदला विषय'}),
        ),
        information,
      );
      expect(
        GdTextBuilder.information(record(DakCategory.other, information: '  ')),
        'अन्य डाक।',
      );
      expect(GdTextBuilder.fromFields(item), 'अन्य डाक, विषय अलग संरचित विषय।');
    },
  );

  test(
    'every category generates a neutral nonempty draft without invented fields',
    () {
      const expected = {
        DakCategory.surrenderApplication: 'प्रार्थना पत्र आत्मसमर्पण।',
        DakCategory.surrenderNotice: 'सूचना आत्मसमर्पण।',
        DakCategory.highCourt: 'उच्च न्यायालय से संबंधित पत्र।',
        DakCategory.mediation: 'मध्यस्थता केन्द्र का नोटिस।',
        DakCategory.suretyVerification: 'जमानतदार सत्यापन।',
        DakCategory.witnessSummons: 'साक्षी सम्मन।',
        DakCategory.anticipatoryBail: 'अग्रिम जमानत से संबंधित पत्र।',
        DakCategory.application1734: 'धारा 173(4) प्रार्थना पत्र।',
        DakCategory.vehicleRelease: 'वाहन रिलीज़।',
        DakCategory.other: 'अन्य डाक।',
      };
      expect(expected.keys, containsAll(DakCategory.values));
      for (final entry in expected.entries) {
        final text = GdTextBuilder.information(record(entry.key));
        expect(text, entry.value);
        for (final absent in [
          'PRIVATE-SERIAL',
          'INTERNAL NOTE',
          '77',
          'निस्तारित',
          'प्राप्ति तिथि',
          'तारीख पेशी',
          'न्यायालय ADR',
          'अज्ञात',
          'null',
        ]) {
          expect(text, isNot(contains(absent)));
        }
      }
    },
  );

  test(
    'surrender forms include optional facts only and use explicit hearing date',
    () {
      for (final category in [
        DakCategory.surrenderApplication,
        DakCategory.surrenderNotice,
      ]) {
        final text = GdTextBuilder.fromFields(
          record(
            category,
            fields: {
              'applicant_name': 'नमूना आवेदक',
              'court_name': 'नमूना न्यायालय',
              'crime_no': '17/2026',
              'sections': '123',
              'next_date': '2026-12-20',
            },
          ),
        );
        expect(
          text,
          contains(
            'न्यायालय नमूना न्यायालय, अपराध संख्या 17/2026, धारा 123, आवेदक नमूना आवेदक, तारीख पेशी 20-12-2026',
          ),
        );
        final minimal = GdTextBuilder.fromFields(
          record(category, fields: {'applicant_name': 'नमूना आवेदक'}),
        );
        expect(minimal, isNot(contains('अपराध संख्या')));
        expect(minimal, isNot(contains('धारा')));
        expect(minimal, isNot(contains('पिता')));
      }
    },
  );

  test('1734 preserves all opponent lines, applicant details and date without a gender guess', () {
    final opponents = List.generate(
      8,
      (i) => 'विपक्षी नमूना ${i + 1}, ग्राम उदाहरण ${i + 1}',
    ).join('\n');
    final text = GdTextBuilder.fromFields(
      record(
        DakCategory.application1734,
        fields: {
          'applicant_name': 'नमूना वादी',
          'father_name': 'नमूना अभिभावक',
          'address': 'ग्राम उदाहरण\nजिला उदाहरण',
          'opponent_name': opponents,
          'opponent_address': 'अन्य दिया गया पता',
          'next_date': '2026-12-21',
        },
      ),
    );
    final divider = text.indexOf(' बनाम ');
    expect(divider, greaterThan(0));
    expect(
      text.substring(0, divider),
      allOf(
        contains('वादी नमूना वादी'),
        contains('नमूना अभिभावक'),
        contains('ग्राम उदाहरण\nजिला उदाहरण'),
        isNot(contains('अन्य दिया गया पता')),
      ),
    );
    expect(
      text.substring(divider),
      allOf(
        contains(opponents),
        contains('अन्य दिया गया पता'),
        endsWith('तारीख पेशी 21-12-2026।'),
      ),
    );
    for (var i = 1; i <= 8; i++) {
      expect(text, contains('विपक्षी नमूना $i'));
    }
    expect(text, isNot(contains('पुत्र ')));
    expect(text, isNot(contains('पुत्री ')));
    expect(text, isNot(contains('न्यायालय')));
  });

  test(
    'witness draft keeps known case parties and full supplied witness details',
    () {
      final text = GdTextBuilder.fromFields(
        record(
          DakCategory.witnessSummons,
          fields: {
            'court_name': 'नमूना न्यायालय',
            'case_no': '12/2026',
            'crime_no': '14/2026',
            'sections': '123',
            'parties': 'नमूना पक्ष अ बनाम नमूना पक्ष ब',
            'recipient_name': 'नमूना साक्षी, आयु 35 वर्ष, व्यवसाय कृषि',
            'father_name': 'नमूना अभिभावक',
            'address': 'ग्राम उदाहरण, थाना उदाहरण',
            'next_date': '2026-12-22',
          },
        ),
      );
      expect(text, contains('पक्षकार नमूना पक्ष अ बनाम नमूना पक्ष ब'));
      expect(
        text,
        allOf(
          contains('साक्षी नमूना साक्षी, आयु 35 वर्ष, व्यवसाय कृषि'),
          contains('नमूना अभिभावक'),
          contains('ग्राम उदाहरण, थाना उदाहरण'),
        ),
      );
      expect(RegExp('नमूना अभिभावक').allMatches(text), hasLength(1));
      expect(RegExp('ग्राम उदाहरण').allMatches(text), hasLength(1));
      expect(text, endsWith('तारीख पेशी 22-12-2026।'));
    },
  );

  test(
    'GD does not repeat an identity already combined or add witness mobile',
    () {
      final text = GdTextBuilder.fromFields(
        record(
          DakCategory.witnessSummons,
          fields: {
            'recipient_name': 'नमूना साक्षी पति नमूना संबंधी निवासी नमूना गाँव',
            'father_name': 'नमूना संबंधी',
            'address': 'नमूना गाँव',
            'witness_phone': '9000000001',
          },
        ),
      );
      expect(RegExp('नमूना संबंधी').allMatches(text), hasLength(1));
      expect(RegExp('नमूना गाँव').allMatches(text), hasLength(1));
      expect(text, contains('पति नमूना संबंधी'));
      expect(text, isNot(contains('9000000001')));
    },
  );

  test(
    'numbered opponent addresses stay with their own row and appear once',
    () {
      final text = GdTextBuilder.fromFields(
        record(
          DakCategory.application1734,
          fields: {
            'applicant_name': 'नमूना आवेदक',
            'opponent_name': '1. नमूना पहला\n2. नमूना दूसरा',
            'opponent_address': '1. ग्राम पहला\n2. ग्राम दूसरा',
          },
        ),
      );
      expect(
        text,
        contains(
          '1. नमूना पहला निवासी ग्राम पहला\n2. नमूना दूसरा निवासी ग्राम दूसरा',
        ),
      );
      expect(RegExp('ग्राम पहला').allMatches(text), hasLength(1));
      expect(RegExp('ग्राम दूसरा').allMatches(text), hasLength(1));
    },
  );

  test('other category templates preserve their filled fields only', () {
    final examples = <DakCategory, Map<String, String>>{
      DakCategory.highCourt: {
        'court_name': 'ACJM-12',
        'appeal_no': '11/2026',
        'parties': 'अ बनाम ब',
        'opponent_name': 'नमूना विपक्षी',
      },
      DakCategory.mediation: {
        'court_name': 'ADR',
        'recipient_name': 'नमूना प्राप्तकर्ता',
        'father_name': 'नमूना पिता',
        'address': 'नमूना पता',
      },
      DakCategory.suretyVerification: {
        'accused_name': 'नमूना अभियुक्त',
        'surety_name': 'नमूना जमानतदार',
        'address': 'नमूना पता',
      },
      DakCategory.anticipatoryBail: {
        'applicant_name': 'नमूना आवेदक',
        'crime_no': '20/2026',
      },
      DakCategory.vehicleRelease: {
        'vehicle_no': 'XX00AB0000',
        'applicant_name': 'नमूना आवेदक',
      },
      DakCategory.other: {
        'subject': 'नमूना विषय',
        'recipient_name': 'नमूना प्राप्तकर्ता',
      },
    };
    for (final entry in examples.entries) {
      final text = GdTextBuilder.fromFields(
        record(entry.key, fields: entry.value),
      );
      for (final value in entry.value.values) {
        expect(text, contains(value));
      }
      expect(text, isNot(contains('INTERNAL NOTE')));
      expect(text, isNot(contains('PRIVATE-SERIAL')));
    }
    final vehicle = GdTextBuilder.fromFields(
      record(
        DakCategory.vehicleRelease,
        fields: examples[DakCategory.vehicleRelease]!,
        dueDate: '2026-12-25',
      ),
    );
    expect(vehicle, isNot(contains('आदेश')));
    expect(vehicle, isNot(contains('प्रार्थना पत्र')));
    expect(vehicle, isNot(contains('तारीख पेशी')));
  });

  test('unregistered fields and invalid dates cannot become GD facts', () {
    final text = GdTextBuilder.fromFields(
      record(
        DakCategory.other,
        fields: {
          'subject': 'नमूना विषय',
          'applicant_name': 'wrong-category-name',
          'notes': 'hidden note',
          'next_date': '2026-02-30',
        },
      ),
    );
    expect(text, 'अन्य डाक, विषय नमूना विषय।');
    final due = GdTextBuilder.fromFields(
      record(
        DakCategory.application1734,
        fields: {'applicant_name': 'नमूना वादी'},
        dueDate: '2026-12-24',
      ),
    );
    expect(due, 'धारा 173(4) प्रार्थना पत्र, वादी नमूना वादी।');
    expect(due, isNot(contains('तारीख पेशी')));
  });

  test('combining snapshots preserves every original string without added metadata', () {
    const first = '  सूचना एक\nदूसरी पंक्ति  ';
    const second = 'सूचना दो\r\nपूर्ण विराम।';
    expect(GdTextBuilder.combine([first, '', second]), '$first\n\n$second');
    expect(GdTextBuilder.combine(const []), '');
  });

  test(
    'information, combined report and source counts have explicit limits',
    () {
      expect(
        () => GdTextBuilder.information(
          record(
            DakCategory.other,
            information: 'अ' * (GdTextBuilder.maxInformationChars + 1),
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => GdTextBuilder.combine(List.filled(101, 'सूचना')),
        throwsFormatException,
      );
      expect(
        () => GdTextBuilder.combine(List.filled(10, 'अ' * 20000)),
        throwsFormatException,
      );
      expect(
        GdTextBuilder.combine(List.filled(10, 'अ' * 19998)).length,
        199998,
      );
    },
  );
}
