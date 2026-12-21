import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/dak_intake_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const surrender =
    'प्रार्थना पत्र आत्मसमर्पण, न्यायालय सीजेएम 18, '
    'अपराध संख्या 25/2025, धारा 323,504 ipc, आवेदक रामू, '
    'तारीख पेशी 17-12-2026।';
const summons =
    'साक्षी सम्मन, न्यायालय सीजेएम 18, मुकदमा संख्या 12/2024, '
    'अपराध संख्या 11/2024, धारा 506 ipc, पक्षकार राम सिंह, '
    'साक्षी हरिशंकर शर्मा, पिता: रामलाल, '
    'पता निवासी शाहपुर थाना जैदपुर बाराबंकी, तारीख पेशी 25-12-2026।';

PairviAiAttachment document(String name, List<int> pages) => PairviAiAttachment(
  name: name,
  bytes: Uint8List.fromList(utf8.encode('%PDF-fixture')),
  mimeType: 'application/pdf',
  pages: pages.length,
  sourcePages: pages,
);

void main() {
  group('Dak typed intake', () {
    test(
      'the two requested letters fill separate category-specific columns',
      () {
        final result = DakIntakeService.fromText('$surrender\n\n$summons');
        expect(result, hasLength(2));
        expect(result[0].category, DakCategory.surrenderApplication);
        expect(result[0].fields, {
          'court_name': 'सीजेएम 18',
          'crime_no': '25/2025',
          'sections': '323,504 ipc',
          'applicant_name': 'रामू',
          'next_date': '2026-12-17',
        });
        expect(result[1].category, DakCategory.witnessSummons);
        expect(result[1].fields, {
          'court_name': 'सीजेएम 18',
          'case_no': '12/2024',
          'crime_no': '11/2024',
          'sections': '506 ipc',
          'parties': 'राम सिंह',
          'recipient_name': 'हरिशंकर शर्मा पिता रामलाल निवासी शाहपुर थाना जैदपुर बाराबंकी',
          'father_name': 'रामलाल',
          'address': 'निवासी शाहपुर थाना जैदपुर बाराबंकी',
          'next_date': '2026-12-25',
        });
        expect(result[0].originalText, surrender);
        expect(result.every((candidate) => !candidate.requiresSource), isTrue);
        expect(result[1].originalText, summons);
        expect(result[1].fields.containsKey('applicant_name'), isFalse);
        for (final candidate in result) {
          for (final quote in candidate.evidence.values) {
            expect(candidate.originalText, contains(quote));
          }
        }
      },
    );

    test('a numbered next heading splits letters without a blank line', () {
      final result = DakIntakeService.fromText('1. $surrender\n2) $summons');
      expect(result, hasLength(2));
      expect(result[0].fields['applicant_name'], 'रामू');
      expect(result[1].fields['recipient_name'], 'हरिशंकर शर्मा पिता रामलाल निवासी शाहपुर थाना जैदपुर बाराबंकी');
    });

    test(
      'two known letter headings separated by a sentence boundary split',
      () {
        final result = DakIntakeService.fromText('$surrender $summons');
        expect(result, hasLength(2));
        expect(result[0].fields['applicant_name'], 'रामू');
        expect(result[1].fields['recipient_name'], 'हरिशंकर शर्मा पिता रामलाल निवासी शाहपुर थाना जैदपुर बाराबंकी');
      },
    );

    test('blank lines before fields stay with the same letter', () {
      final result = DakIntakeService.fromText(
        'प्रार्थना पत्र आत्मसमर्पण\n\nआवेदक: रामू\n\nतारीख पेशी: 17/12/2026',
      );
      expect(result, hasLength(1));
      expect(result.single.fields['applicant_name'], 'रामू');
      expect(result.single.fields['next_date'], '2026-12-17');
    });

    test(
      'unknown category becomes Other while retaining all original facts',
      () {
        const text =
            'अपरिचित पत्र, न्यायालय सीजेएम 18, अपराध संख्या 25/2025, '
            'आवेदक रामू, तारीख पेशी 17-12-2026।';
        final result = DakIntakeService.fromText(text).single;
        expect(result.category, DakCategory.other);
        expect(result.fields, {
          'subject': 'अपरिचित पत्र',
          'court_name': 'सीजेएम 18',
          'next_date': '2026-12-17',
        });
        expect(result.unmappedFields['applicant_name'], 'रामू');
        expect(result.unmappedFields['crime_no'], '25/2025');
        expect(result.originalText, text);
        expect(result.warnings, isNotEmpty);
      },
    );

    test('vehicle application and order share storage but keep distinct letter types', () {
      final application = DakIntakeService.fromText(
        'वाहन रिलीज प्रार्थना पत्र, आवेदक नमूना, वाहन संख्या UP00 XX 1234',
      ).single;
      expect(application.category, DakCategory.vehicleRelease);
      expect(application.fields['applicant_name'], 'नमूना');
      expect(application.fields['vehicle_no'], 'UP00 XX 1234');
      expect(application.fields['subject'], DakRecord.vehicleApplicationType);
      final order = DakIntakeService.fromText(
        'वाहन रिलीज़ आदेश, आवेदक नमूना, वाहन संख्या UP00 XX 1234',
      ).single;
      expect(order.category, DakCategory.vehicleRelease);
      expect(order.fields['subject'], DakRecord.vehicleOrderType);
    });

    test('repeated contradictory fields never take the last value', () {
      final result = DakIntakeService.fromText(
        'प्रार्थना पत्र आत्मसमर्पण, आवेदक राम, आवेदक श्याम, '
        'तारीख पेशी 31-02-2026।',
      ).single;
      expect(result.fields.containsKey('applicant_name'), isFalse);
      expect(result.conflictedFields, contains('applicant_name'));
      expect(result.fields.containsKey('next_date'), isFalse);
      expect(result.unmappedFields.containsKey('applicant_name'), isFalse);
      expect(result.originalText, contains('श्याम'));
    });

    test('comma separated sections and addresses are not fragmented', () {
      final letter = DakOcrParser.parse(
        'साक्षी सम्मन, धारा 323, 504, 506 IPC, '
        'पता ग्राम अ, पोस्ट ब, जिला स, साक्षी नमूना व्यक्ति',
      );
      expect(letter.fields['sections'], '323, 504, 506 IPC');
      expect(letter.fields['address'], 'ग्राम अ, पोस्ट ब, जिला स');
      expect(letter.fields['recipient_name'], 'नमूना व्यक्ति');
    });

    test(
      'existing local AI path now emits a proposal for each typed letter',
      () {
        final result = PairviLocalCommands.interpret(
          '$surrender\n\n$summons',
          form: PairviAiForm.dak,
        );
        expect(result!.cases, hasLength(2));
        expect(result.cases[0].value('applicant_name'), 'रामू');
        expect(result.cases[1].value('recipient_name'),
            'हरिशंकर शर्मा पिता रामलाल निवासी शाहपुर थाना जैदपुर बाराबंकी');
      },
    );
  });

  group('Dak AI intake and source association', () {
    test('Hindi category aliases still require matching source evidence', () {
      expect(
        PairviAiRegistry.normalize(
          'dak_category',
          'सूचना आत्मसमर्पण',
          form: PairviAiForm.dak,
        ),
        'surrenderNotice',
      );
      expect(
        PairviAiRegistry.optionInEvidence(
          'dak_category',
          'surrenderNotice',
          'सूचना आत्मसमर्पण',
        ),
        isTrue,
      );
      expect(
        PairviAiRegistry.optionInEvidence(
          'dak_category',
          'surrenderNotice',
          'प्रार्थना पत्र आत्मसमर्पण',
        ),
        isFalse,
      );
      expect(
        PairviAiRegistry.optionInEvidence(
          'dak_category',
          'other',
          'प्रार्थना पत्र आत्मसमर्पण',
        ),
        isFalse,
      );
    });

    test(
      'unsupported model category remains Other with unclassified facts',
      () {
        final plan = PairviAiDecoder.decode(
          jsonEncode({
            'action': 'caseDraft',
            'query': '',
            'cases': [
              {
                'fields': [
                  {
                    'key': 'dak_category',
                    'value': 'unlistedLetter',
                    'evidence': 'अनुपालन रिपोर्ट',
                    'page': 1,
                  },
                  {
                    'key': 'applicant_name',
                    'value': 'उदाहरण व्यक्ति',
                    'evidence': 'आवेदक उदाहरण व्यक्ति',
                    'page': 1,
                  },
                ],
                'people': [],
              },
            ],
          }),
          instruction: '',
          hasDocument: true,
          caseOnly: true,
          documentPages: 1,
          form: PairviAiForm.dak,
        );
        final result = DakIntakeService.fromPlan(
          plan,
          attachments: [
            document('sample.pdf', [7]),
          ],
        ).single;
        expect(result.category, DakCategory.other);
        expect(result.unmappedFields['applicant_name'], 'उदाहरण व्यक्ति');
        expect(result.originalText, contains('आवेदक उदाहरण व्यक्ति'));
        expect(result.sourcePages.single.page, 7);
        expect(result.requiresSource, isTrue);
      },
    );

    test(
      'duplicate filenames and PDF subsets map to correct original pages',
      () {
        final result = DakIntakeService.fromPlan(
          const PairviAiPlan(
            PairviAiAction.caseDraft,
            cases: [
              PairviAiCase([
                PairviAiValue('court_name', 'CJM18', 'न्यायालय CJM18', 2),
              ], []),
              PairviAiCase([
                PairviAiValue('subject', 'रिपोर्ट', 'रिपोर्ट', 3),
              ], []),
            ],
          ),
          attachments: [
            document('same.pdf', [2, 7]),
            document('same.pdf', [11]),
          ],
        );
        expect(result[0].sourcePages.single.attachmentIndex, 0);
        expect(result[0].sourcePages.single.page, 7);
        expect(result[1].sourcePages.single.attachmentIndex, 1);
        expect(result[1].sourcePages.single.page, 11);
        // Page 2 of the first document was not recognized, so a retryable Other
        // proposal retains it rather than silently forgetting that page.
        expect(result, hasLength(3));
        expect(result[2].sourcePages.single.page, 2);
        expect(result[2].category, DakCategory.other);
      },
    );

    test(
      'an absent original page is reported and never attached to another file',
      () {
        final result = DakIntakeService.fromPlan(
          const PairviAiPlan(
            PairviAiAction.caseDraft,
            cases: [
              PairviAiCase([
                PairviAiValue('subject', 'रिपोर्ट', 'रिपोर्ट', 2),
              ], []),
            ],
          ),
          attachments: [
            document('one.pdf', [5]),
          ],
        );
        expect(result.first.sourcePages, isEmpty);
        expect(result.first.requiresSource, isTrue);
        expect(result.first.warnings.join(' '), contains('पृष्ठ 2'));
        expect(result.last.sourcePages.single.page, 5);
      },
    );

    test(
      'empty extraction retains each original page for retry/manual entry',
      () {
        final result = DakIntakeService.fromPlan(
          const PairviAiPlan(PairviAiAction.caseDraft),
          originalText: 'इस PDF में सारी डाक पढ़ें',
          attachments: [
            document('unreadable.pdf', [3, 4]),
          ],
        );
        expect(result, hasLength(2));
        expect(result.map((item) => item.sourcePages.single.page), [3, 4]);
        expect(result.every((candidate) => candidate.requiresSource), isTrue);
        expect(
          result.every((item) => item.category == DakCategory.other),
          isTrue,
        );
      },
    );

    test('typed plan stores only its own full letter, not the whole batch', () {
      final plan = PairviLocalCommands.interpret(
        '$surrender\n\n$summons',
        form: PairviAiForm.dak,
      )!;
      final result = DakIntakeService.fromPlan(
        plan,
        originalText: '$surrender\n\n$summons',
      );
      expect(result[0].originalText, surrender);
      expect(result[1].originalText, summons);
    });

    test('typed record in a mixed batch does not require an unrelated PDF', () {
      final plan = PairviLocalCommands.interpret(
        surrender,
        form: PairviAiForm.dak,
      )!;
      final result = DakIntakeService.fromPlan(
        plan,
        originalText: surrender,
        attachments: [
          document('unrelated.pdf', [2]),
        ],
      );
      expect(result.first.fields['applicant_name'], 'रामू');
      expect(result.first.requiresSource, isFalse);
      expect(result.first.sourcePages, isEmpty);
      expect(result.last.requiresSource, isTrue);
      expect(result.last.sourcePages.single.page, 2);
    });

    test('ambiguous page-zero source cannot save as a typed-only draft', () {
      final result = DakIntakeService.fromPlan(
        const PairviAiPlan(
          PairviAiAction.caseDraft,
          cases: [
            PairviAiCase([
              PairviAiValue('subject', 'अनुपालन रिपोर्ट', 'अनुपालन रिपोर्ट', 0),
            ], []),
          ],
        ),
        originalText: 'इस PDF में डाक पढ़ें',
        attachments: [
          document('source.pdf', [5]),
        ],
      );
      expect(result.first.requiresSource, isTrue);
      expect(result.first.sourcePages, isEmpty);
      expect(result.first.originalText, 'अनुपालन रिपोर्ट');
    });

    test(
      'durable candidate round trip retains fields, raw text and source pages',
      () {
        final candidate = DakIntakeCandidate(
          category: DakCategory.surrenderApplication,
          fields: const {'applicant_name': 'रामू'},
          originalText: surrender,
          sourcePages: const [
            DakIntakeSourcePage(
              attachmentIndex: 0,
              documentName: 'doc.pdf',
              page: 8,
              uploadedPage: 1,
            ),
          ],
          evidence: const {'applicant_name': 'आवेदक रामू'},
          unmappedFields: const {'address': 'मूल पता'},
          warnings: const ['जाँचें'],
          requiresSource: true,
        );
        final restored = DakIntakeCandidate.fromJson(
          jsonDecode(jsonEncode(candidate.toJson())) as Map<String, dynamic>,
        );
        expect(restored.toJson(), candidate.toJson());
      },
    );
  });

  group('explicit multi-page grouping', () {
    test(
      'operator-selected continuation preserves both pages and all facts',
      () {
        final first = DakIntakeCandidate(
          category: DakCategory.surrenderApplication,
          fields: const {'applicant_name': 'रामू', 'crime_no': '25/2025'},
          originalText: 'प्रार्थना पत्र आत्मसमर्पण\nआवेदक रामू',
          requiresSource: true,
          sourcePages: const [
            DakIntakeSourcePage(
              attachmentIndex: 0,
              documentName: 'doc.pdf',
              page: 8,
              uploadedPage: 1,
            ),
          ],
        );
        final second = DakIntakeCandidate(
          category: DakCategory.other,
          fields: const {'next_date': '2026-12-17'},
          originalText: 'तारीख पेशी 17-12-2026',
          sourcePages: const [
            DakIntakeSourcePage(
              attachmentIndex: 0,
              documentName: 'doc.pdf',
              page: 9,
              uploadedPage: 2,
            ),
          ],
        );
        final merged = DakIntakeService.merge([first, second]);
        expect(merged.category, DakCategory.surrenderApplication);
        expect(merged.requiresSource, isTrue);
        expect(merged.fields, {
          'applicant_name': 'रामू',
          'crime_no': '25/2025',
          'next_date': '2026-12-17',
        });
        expect(merged.sourcePages.map((page) => page.page), [8, 9]);
        expect(merged.originalText, contains('आवेदक रामू'));
        expect(merged.originalText, contains('17-12-2026'));
      },
    );

    test('grouping refuses conflicting names and different categories', () {
      final first = DakIntakeService.fromText(surrender).single;
      final second = DakIntakeService.fromText(
        surrender.replaceAll('रामू', 'श्याम'),
      ).single;
      expect(
        () => DakIntakeService.merge([first, second]),
        throwsFormatException,
      );
      final witness = DakIntakeService.fromText(summons).single;
      expect(
        () => DakIntakeService.merge([first, witness]),
        throwsFormatException,
      );
    });

    test(
      'continuation fills a missing date/link and preserves edited text',
      () {
        final first = DakIntakeCandidate(
          category: DakCategory.surrenderApplication,
          fields: const {'applicant_name': 'रामू'},
          originalText: 'मूल पहला पृष्ठ',
        );
        final second = DakIntakeCandidate(
          category: DakCategory.other,
          fields: const {'next_date': '2026-12-17'},
          originalText: 'मूल दूसरा पृष्ठ',
        );
        final candidate = DakIntakeService.merge([first, second]);
        final merged = DakIntakeService.mergeRecords([
          DakRecord(
            receivedDate: '2026-12-13',
            category: first.category,
            fields: first.fields,
            informationText: 'पहली सूचना में किया सुधार',
            notes: 'पहले पृष्ठ का नोट',
          ),
          DakRecord(
            receivedDate: '2026-12-13',
            category: second.category,
            fields: second.fields,
            dueDate: '2026-12-17',
            caseId: 42,
            informationText: 'दूसरी सूचना में किया सुधार',
            notes: 'दूसरे पृष्ठ का नोट',
          ),
        ], candidate: candidate);
        expect(merged.value('next_date'), '2026-12-17');
        expect(merged.dueDate, '2026-12-17');
        expect(merged.caseId, 42);
        expect(
          merged.informationText,
          'पहली सूचना में किया सुधार\n\nदूसरी सूचना में किया सुधार',
        );
        expect(merged.notes, 'पहले पृष्ठ का नोट\n\nदूसरे पृष्ठ का नोट');
        expect(merged.sourceText, 'मूल पहला पृष्ठ\n\nमूल दूसरा पृष्ठ');
      },
    );

    test(
      'manual deadline survives grouping a category with no date column',
      () {
        final candidate = DakIntakeCandidate(
          category: DakCategory.vehicleRelease,
          fields: const {
            'applicant_name': 'नमूना',
            'vehicle_no': 'UP00 XX 1234',
          },
          originalText: 'वाहन रिलीज आदेश के दोनों पृष्ठ',
        );
        final merged = DakIntakeService.mergeRecords([
          const DakRecord(
            receivedDate: '2026-12-13',
            category: DakCategory.vehicleRelease,
            fields: {'applicant_name': 'नमूना'},
            dueDate: '2026-12-20',
          ),
          const DakRecord(
            receivedDate: '2026-12-13',
            category: DakCategory.vehicleRelease,
            fields: {'vehicle_no': 'UP00 XX 1234'},
            dueDate: '2026-12-20',
          ),
        ], candidate: candidate);
        expect(merged.fields.containsKey('next_date'), isFalse);
        expect(merged.effectiveDueDate, '2026-12-20');
      },
    );

    test(
      'different nonempty deadlines block grouping without clearing either',
      () {
        final candidate = DakIntakeCandidate(
          category: DakCategory.vehicleRelease,
          fields: const {'applicant_name': 'नमूना'},
          originalText: 'वाहन रिलीज आदेश',
        );
        const first = DakRecord(
          receivedDate: '2026-12-13',
          category: DakCategory.vehicleRelease,
          dueDate: '2026-12-20',
        );
        const second = DakRecord(
          receivedDate: '2026-12-13',
          category: DakCategory.vehicleRelease,
          dueDate: '2026-12-21',
        );
        expect(
          () => DakIntakeService.mergeRecords([
            first,
            second,
          ], candidate: candidate),
          throwsFormatException,
        );
        expect(first.dueDate, '2026-12-20');
        expect(second.dueDate, '2026-12-21');
      },
    );

    test('conflicting explicit case links remain separate', () {
      final candidate = DakIntakeCandidate(
        category: DakCategory.other,
        fields: const {},
        originalText: 'पत्र',
      );
      expect(
        () => DakIntakeService.mergeRecords([
          const DakRecord(receivedDate: '2026-12-13', caseId: 1),
          const DakRecord(receivedDate: '2026-12-13', caseId: 2),
        ], candidate: candidate),
        throwsFormatException,
      );
    });
  });
}
