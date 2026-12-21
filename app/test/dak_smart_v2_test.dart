import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/services/dak_export_service.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/utils/dak_ocr_parser.dart';
import '../lib/utils/gd_text_builder.dart';

void main() {
  test('record cannot save a field JSON payload rejected by its own restore', () {
    final controls = List.filled(2000, '\u0001').join();
    final record = DakRecord(
      receivedDate: '2026-12-14',
      category: DakCategory.other,
      fields: {
        'subject': 'प्रगति आख्या',
        'parties': controls,
        'accused_name': controls,
        'recipient_name': controls,
        'document_details': controls,
      },
    );
    expect(() => record.validate(), throwsFormatException);
  });


  test('legacy vehicle Musanna records in Other retain their relevant fields', () {
    const record = DakRecord(receivedDate: '2026-12-14',
      category: DakCategory.other, fields: {
        'subject': 'प्रार्थना पत्र वास्ते रिलीज किए जाने वाहन',
        'applicant_name': 'परीक्षण',
        'vehicle_no': 'UP41 AA 1234',
      });
    final restored = DakRecord.fromMap(record.toMap());
    expect(restored.value('vehicle_no'), 'UP41 AA 1234');
    expect(restored.personDetails, contains('परीक्षण'));
  });

  test('different Musanna subjects cannot merge into one draft', () {
    final order = DakIntakeService.fromText('वाहन रिलीज़ आदेश, आवेदक परीक्षण').single;
    final application = DakIntakeService.fromText(
      'वाहन रिलीज़ प्रार्थना पत्र, आवेदक परीक्षण').single;
    expect(() => DakIntakeService.merge([order, application]), throwsFormatException);
  });

  test('explicit subject label establishes subtype before extraction', () {
    final result = DakOcrParser.parse(
      'विषय: मोबाइल रिलीज़ प्रार्थना पत्र\nआवेदक: परीक्षण\nमोबाइल विवरण: नमूना फोन',
    );
    expect(result.category, DakCategory.other);
    expect(result.fields['applicant_name'], 'परीक्षण');
    expect(result.fields['document_details'], contains('नमूना फोन'));
  });


  test('typed scalar fields can be separated by spaces and explicit colons', () {
    final result = DakIntakeService.fromText(
      'साक्षी सम्मन न्यायालय CJM-18 अपराध संख्या 47/2015 धारा 323 IPC साक्षी का नाम: परीक्षण तारीख पेशी 25/12/2026',
    ).single;
    expect(result.fields['court_name'], 'CJM-18');
    expect(result.fields['crime_no'], '47/2015');
    expect(result.fields['sections'], '323 IPC');
    expect(result.fields['recipient_name'], 'परीक्षण');
    expect(result.fields['next_date'], '2026-12-25');
  });

  test('obviously swapped scalar values are not accepted', () {
    expect(DakOcrParser.normalizeField('crime_no', 'राम सिंह'), isNull);
    expect(DakOcrParser.normalizeField('case_no', '0/2026'), isNull);
    expect(DakOcrParser.normalizeField('court_name', '25/2026'), isNull);
    expect(DakOcrParser.normalizeField('sections', 'राम सिंह'), isNull);
    expect(DakOcrParser.normalizeField('sections', '323 IPC आवेदक राम'), isNull);
    expect(DakOcrParser.normalizeField('sections', '323, 504 IPC'), '323, 504 IPC');
  });


  test('173(4) excludes crime number, case number and offence sections', () {
    final result = DakIntakeService.fromText(
      '173(4) BNSS प्रार्थना पत्र, कोर्ट CJM-18, मुकदमा नंबर 5/2026, '
      'मुअसं 25/2025, धारा 323,504 IPC, प्रार्थी सुरेश, पेशी 25/12/2026',
    ).single;
    expect(result.category, DakCategory.application1734);
    expect(result.fields['court_name'], 'CJM-18');
    for (final key in DakRecord.retired1734Fields) {
      expect(DakCategory.application1734.fieldKeys, isNot(contains(key)));
      expect(result.fields.containsKey(key), isFalse);
      expect(result.originalText, isNotEmpty);
    }
    expect(result.fields['applicant_name'], 'सुरेश');
    expect(result.fields['next_date'], '2026-12-25');
    final record = DakRecord(
      receivedDate: '2026-12-14',
      category: result.category,
      fields: result.fields,
    );
    final restored = DakRecord.fromMap(record.toMap());
    expect(restored.fields, record.fields);
    expect(restored.mainCategoryLabel, 'मुसन्ना');
    expect(DakExportService.value(restored, 'main_category'), 'मुसन्ना');
    expect(DakExportService.value(restored, 'person_details'), contains('सुरेश'));
    expect(GdTextBuilder.fromFields(restored), contains('CJM-18'));
  });

  test('legacy 173(4) values survive backup but stay out of active projections', () {
    final old = DakRecord(
      receivedDate: '2026-12-14',
      category: DakCategory.application1734,
      fields: const {
        'crime_no': '12/2026',
        'case_no': '14/2026',
        'sections': '323 IPC',
        'applicant_name': 'परीक्षण',
      },
    );
    final restored = DakRecord.fromMap(old.toMap());
    expect(restored.fields, old.fields);
    for (final key in DakRecord.retired1734Fields) {
      expect(restored.value(key), isEmpty);
      expect(DakExportService.value(restored, key), isEmpty);
    }
    expect(GdTextBuilder.fromFields(restored), isNot(contains('323 IPC')));
  });

  test('procedural 173(4) heading never fills substantive sections', () {
    final result = DakOcrParser.parse(
      'धारा 173(4) BNSS प्रार्थना पत्र\nन्यायालय CJM-18\nप्रार्थी राम',
    );
    expect(result.category, DakCategory.application1734);
    expect(result.fields['sections'], isNull);
  });

  test('numbered opponents retain each address without overwriting applicant', () {
    final result = DakIntakeService.fromText(
      '173(4) BNSS प्रार्थना पत्र\nप्रार्थी: सुरेश कुमार, निवासी शाहपुर\n\n'
      'विपक्षीगण:\n1. राधेलाल, निवासी जैदपुर\n2. सागर, निवासी ग्राम ब\n'
      'तारीख पेशी: 25/12/2026',
    ).single;
    expect(result.fields['applicant_name'], 'सुरेश कुमार निवासी शाहपुर');
    expect(result.fields['address'], 'शाहपुर');
    expect(result.fields['opponent_name'],
        '1. राधेलाल निवासी जैदपुर\n2. सागर निवासी ग्राम ब');
    expect(result.fields['opponent_address'], '1. जैदपुर\n2. ग्राम ब');
    expect(result.fields['next_date'], '2026-12-25');
  });

  test('vehicle order can retain all explicit common fields', () {
    final result = DakOcrParser.parse(
      'वाहन रिलीज़ आदेश, वाहन संख्या UP41 AA 1234, आवेदक राम, '
      'अपराध संख्या 45/2026, न्यायालय CJM-18, धारा 323 IPC, पेशी 25/12/2026',
    );
    expect(result.category, DakCategory.vehicleRelease);
    expect(result.fields['vehicle_no'], 'UP41 AA 1234');
    expect(result.fields['court_name'], 'CJM-18');
    expect(result.fields['crime_no'], '45/2026');
    expect(result.fields['next_date'], '2026-12-25');
  });

  test('remaining Musanna headings are recognized in the shared offline parser', () {
    final expected = {
      'वाहन रिलीज़ आदेश': DakRecord.vehicleOrderType,
      'प्रार्थना पत्र वास्ते रिलीज किए जाने वाहन': DakRecord.vehicleApplicationType,
      'बादहू रिलीज किये जाने वाहन': DakRecord.vehicleUnspecifiedType,
      'अवमुक्त किए जाने वाहन': DakRecord.vehicleUnspecifiedType,
      'मोबाइल रिलीज़ प्रार्थना पत्र': DakRecord.mobileApplicationType,
      'पर्चा फैसला': DakRecord.decisionType,
      'प्रगति आख्या': DakRecord.progressType,
    };
    for (final entry in expected.entries) {
      final text = '${entry.key}, न्यायालय CJM-18';
      final result = DakOcrParser.parse(text);
      final type = entry.value;
      expect(result.fields['subject'], type, reason: entry.key);
      expect(result.fields['court_name'], 'CJM-18');
      expect(result.category, DakRecord.vehicleTypes.contains(type)
          ? DakCategory.vehicleRelease : DakCategory.other);
      final record = DakRecord(receivedDate: '2026-12-14',
        category: result.category!, fields: result.fields);
      expect(record.mainCategoryLabel, 'मुसन्ना');
      expect(GdTextBuilder.fromFields(record), contains(type));
    }
  });

  test('legacy IDs stay intact and known Other subjects group under Musanna', () {
    for (final subject in [
      'वाहन रिलीज़ प्रार्थना पत्र',
      'प्रार्थना पत्र वास्ते रिलीज किए जाने वाहन',
      'बादहू रिलीज किये जाने वाहन',
      'अवमुक्त किए जाने वाहन',
      'मोबाइल रिलीज़ प्रार्थना पत्र',
      'पर्चा फैसला',
      'प्रगति आख्या',
    ]) {
      final record = DakRecord(
        receivedDate: '2026-12-14',
        category: DakCategory.other,
        fields: {'subject': subject},
      );
      expect(record.mainCategoryLabel, 'मुसन्ना', reason: subject);
      expect(record.letterTypeLabel, subject);
      expect(DakRecord.fromMap(record.toMap()).category, DakCategory.other);
    }
    expect(const DakRecord(receivedDate: '2026-12-14',
      fields: {'subject': 'अज्ञात पत्र'}).mainCategoryLabel, 'अन्य डाक');
  });
}
