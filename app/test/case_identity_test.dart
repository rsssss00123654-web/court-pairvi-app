import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/case_identity.dart';

void main() {
  const existing = <String, Object?>{
    'cnr_no': 'UPAB 123456789012',
    'year': 2026,
    'court_name': 'ASJ',
    'mukadma_no': '12/2026',
    'thana': 'Hazratganj',
    'crime_no': '34/2026',
  };

  group('CaseIdentity', () {
    test('normalizes case and whitespace in CNR', () {
      expect(
        CaseIdentity.matches(existing, {
          ...existing,
          'cnr_no': ' upab 123456789012 ',
        }),
        isTrue,
      );
    });

    test('does not treat a shared FIR alone as a duplicate', () {
      expect(
        CaseIdentity.matches(existing, {
          ...existing,
          'cnr_no': '',
          'mukadma_no': '13/2026',
        }),
        isFalse,
      );
    });

    test('different known CNR values identify different cases', () {
      expect(
        CaseIdentity.matches(existing, {
          ...existing,
          'cnr_no': 'OTHER-CNR',
        }),
        isFalse,
      );
    });

    test('matches complete composite identity when CNR is unavailable', () {
      expect(
        CaseIdentity.matches(existing, {...existing, 'cnr_no': ''}),
        isTrue,
      );
    });

    test('same normalized CNR is decisive even if other fields differ', () {
      expect(
        CaseIdentity.matches(existing, {
          ...existing,
          'cnr_no': ' upab123456789012 ',
          'mukadma_no': '99/2030',
          'year': 2030,
        }),
        isTrue,
      );
    });

    test('composite matching requires every identity field', () {
      final withoutCnr = {...existing, 'cnr_no': ''};
      expect(
        CaseIdentity.matches(withoutCnr, {
          ...withoutCnr,
          'court_name': '',
        }),
        isFalse,
      );
    });

    test('unknown or contradictory FIR years cannot establish a duplicate', () {
      final noYear = {...existing, 'cnr_no': '', 'year': 0, 'crime_no': '34'};
      expect(CaseIdentity.matches(noYear, noYear), isFalse);
      final conflict = {...existing, 'cnr_no': '', 'crime_no': '34/2025'};
      expect(CaseIdentity.matches(conflict, conflict), isFalse);
      final blank = {...existing, 'cnr_no': '', 'crime_no': 'unknown'};
      expect(CaseIdentity.matches(blank, blank), isFalse);
    });

    test('incomplete identities are not duplicates', () {
      expect(CaseIdentity.matches({}, {}), isFalse);
    });
  });
}
