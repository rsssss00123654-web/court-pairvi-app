import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';

void main() {
  const examples = {
    'NBW': 'NBW',
    'NBW वारंट': 'NBW',
    'गैर जमानती अधिपत्र': 'NBW',
    'गिरफ्तारी अधिपत्र': 'गिरफ्तारी अधिपत्र',
    'गिरफ्तारी वारंट': 'गिरफ्तारी अधिपत्र',
    'BW 5000': 'BW-5000',
    'BW 10000': 'BW-10000',
    'BW 20000': 'BW-20000',
    'BW 25000': 'BW-25000',
    'BW-7500': 'BW-7500',
    'BW ₹5,000': 'BW-5000',
    'जमानती अधिपत्र २५००० रुपये': 'BW-25000',
  };
  for (final entry in examples.entries) {
    test('warrant heading ${entry.key} is grouped without losing its type', () {
      final source = '${entry.key}\nअभियुक्त: राम\nअपराध संख्या: 12/2026\n'
          'न्यायालय: CJM-18\nतारीख पेशी: 15/12/2026';
      final result = DakOcrParser.parse(source);
      expect(result.category, DakCategory.other);
      expect(result.fields['subject'], entry.value);
      expect(result.fields['accused_name'], 'राम');
      final record = DakRecord(category: result.category!,
          receivedDate: '2026-12-01', fields: result.fields);
      expect(record.letterTypeLabel, entry.value);
      expect(record.mainCategoryLabel,
          entry.value.startsWith('BW') ? 'BW' : 'NBW');
      expect(DakIntakeService.fromText(source).single.fields['subject'], entry.value);
    });
  }

  test('a case number is not a BW amount', () {
    expect(DakRecord.letterSubjectValue('BW 12/2026'), 'BW');
    expect(DakRecord.letterSubjectValue('BW, अपराध संख्या 5000/2026'), 'BW');
    expect(DakRecord.letterSubjectValue('BW 15-12-2026'), 'BW');
    expect(DakRecord.letterSubjectValue('NBW 5000'), 'NBW');
  });

  test('different amounts are not merged', () {
    final a = DakIntakeService.fromText('BW 5000\nअभियुक्त: राम').single;
    final b = DakIntakeService.fromText('BW 10000\nअभियुक्त: राम').single;
    expect(() => DakIntakeService.merge([a, b]), throwsFormatException);
  });
}
