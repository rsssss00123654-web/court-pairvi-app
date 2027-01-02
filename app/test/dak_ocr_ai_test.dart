import 'dart:convert';

import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:court_pairvi_register/services/pairvi_ai_context.dart';
import 'package:court_pairvi_register/services/pairvi_ai_form_policy.dart';
import 'package:court_pairvi_register/services/pairvi_ai_fusion.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';
import 'package:court_pairvi_register/utils/printed_ocr_parser.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> _value(
  String key,
  String value,
  String evidence, [
  int page = 0,
]) => {'key': key, 'value': value, 'evidence': evidence, 'page': page};

PairviAiPlan _decode(
  List<Map<String, Object>> fields, {
  String instruction = '',
  bool document = false,
}) => PairviAiDecoder.decode(
  jsonEncode({
    'action': 'caseDraft',
    'query': '',
    'cases': [
      {'fields': fields, 'people': []},
    ],
  }),
  instruction: instruction,
  hasDocument: document,
  caseOnly: true,
  documentPages: 4,
  form: PairviAiForm.dak,
);

void main() {
  group('synthetic correspondence OCR fixtures', () {
    test('verification and summons preserve distinct roles and dates', () {
      final verification = DakOcrParser.parse(
        'जमानत सत्यापन\nअभियुक्त: राम\nजमानतदार: मोहन\nपता: ग्राम उदाहरण',
      );
      expect(verification.category, DakCategory.suretyVerification);
      expect(verification.fields['address'], isNull);
      expect(verification.rawText, contains('ग्राम उदाहरण'));
      expect(verification.fields['surety_name'], 'मोहन');
      final summons = DakOcrParser.parse(
        'साक्षी सम्मन\nअभियुक्त: राम\nसाक्षी: श्याम\nपेशी तिथि: १५/०२/२०२७',
      );
      expect(summons.fields['accused_name'], 'राम');
      expect(summons.fields['recipient_name'], 'श्याम');
      expect(summons.fields['next_date'], '2027-02-15');
    });

    test('plaintiff in OCR or table cannot become a witness', () {
      for (final text in [
        'साक्षी सम्मन\nवादी: अलग व्यक्ति\nपिता: अन्य व्यक्ति\nपता: अलग ग्राम',
        'साक्षी सम्मन\n| वादी | पिता | पता |\n| अलग व्यक्ति | अन्य व्यक्ति | अलग ग्राम |',
      ]) {
        final result = DakOcrParser.parse(text);
        expect(result.fields['recipient_name'], isNull);
        expect(result.fields['father_name'], isNull);
        expect(result.fields['address'], isNull);
      }
      expect(DakOcrParser.hasFieldRole('recipient_name', 'राम', 'वादी: राम',
          witnessOnly: true), isFalse);
      expect(DakOcrParser.hasFieldRole('recipient_name', 'राम', 'साक्षी: राम',
          witnessOnly: true), isTrue);
    });
    test('invalid physical page mapping is rejected cleanly', () {
      final draft = OcrDraft(const [], '--- पृष्ठ 1 ---\nसाक्षी सम्मन',
          pageCount: 2, sourcePageNumbers: const [1]);
      expect(() => DakOcrParser.parseDraft(draft), throwsFormatException);
    });

    test('173(4) accepts an unprefixed heading and separate addresses', () {
      final letter = DakOcrParser.parse(
        '१७३(४) प्रार्थना पत्र\nप्रार्थी: उदाहरण\nप्रार्थी का पता: ग्राम अ\n'
        'विपक्षीगण के नाम: प्रथम, द्वितीय\nविपक्षीगण के पते: ग्राम ब, ग्राम स',
      );
      expect(letter.category, DakCategory.application1734);
      expect(letter.fields['address'], 'ग्राम अ');
      expect(letter.fields['opponent_address'], 'ग्राम ब, ग्राम स');
    });

    test('all category headings resolve independently', () {
      for (final category in DakCategory.values) {
        final result = DakOcrParser.parse(category.label);
        expect(result.category, category, reason: category.name);
        expect(result.categories, [category]);
      }
    });

    test(
      'document heading variants stay explicit and illegible names stay empty',
      () {
        expect(
          DakOcrParser.parse('मीडिएशन सेन्टर\nनोटिस बनामः-\n...').category,
          DakCategory.mediation,
        );
        expect(
          DakOcrParser.parse('ए०डी०आर० भवन\nनियत किया गया है').category,
          DakCategory.mediation,
        );
        final application = DakOcrParser.parse(
          'प्रार्थना पत्र वास्ते आख्या बाबत आत्मसमर्पण\n'
          'अस्पष्ट हस्तलेख',
        );
        expect(application.category, DakCategory.surrenderApplication);
        expect(application.fields, isEmpty);
        expect(
          DakOcrParser.parse('अस्पष्ट हस्तलेख').needsCategoryReview,
          isTrue,
        );
      },
    );

    test(
      'surrender keeps only five fields and absent crime/sections empty',
      () {
        final result = DakOcrParser.parse(
          'प्रार्थना पत्र आत्मसमर्पण\n'
          'आवेदक का नाम: नमूना व्यक्ति\nन्यायालय का नाम: CJM-18\n'
          'तारीख पेशी: २१/१२/२०२६\nप्राप्तकर्ता: दूसरा व्यक्ति\n'
          'पता: नमूना पता\nस्थिति: निस्तारित',
        );
        expect(result.category, DakCategory.surrenderApplication);
        expect(result.fields, {
          'applicant_name': 'नमूना व्यक्ति',
          'court_name': 'CJM-18',
          'next_date': '2026-12-21',
        });
        expect(result.fields.containsKey('crime_no'), isFalse);
        expect(result.fields.containsKey('sections'), isFalse);
        expect(result.evidence['next_date'], contains('२१/१२/२०२६'));
      },
    );

    test('notice and application never share an ambiguous auto-category', () {
      final notice = DakOcrParser.parse('आत्मसमर्पण सूचना\nआवेदक: राम');
      expect(notice.category, DakCategory.surrenderNotice);
      final ambiguous = DakOcrParser.parse(
        'आत्मसमर्पण सूचना\n'
        'प्रार्थना पत्र आत्मसमर्पण\nआवेदक: राम',
      );
      expect(ambiguous.needsCategoryReview, isTrue);
      expect(ambiguous.fields, isEmpty);
      expect(ambiguous.warnings, isNotEmpty);
    });

    test('High Court letterhead is distinct from the explicit receiving court', () {
      final missing = DakOcrParser.parse(
        'उच्च न्यायालय: इलाहाबाद\nअपील संख्या: 12/2026',
      );
      expect(missing.category, DakCategory.highCourt);
      expect(missing.missingReviewKeys, contains('court_name'));
      expect(missing.fields['court_name'], isNull);
      final explicit = DakOcrParser.parse(
        'उच्च न्यायालय: इलाहाबाद\nप्राप्तकर्ता न्यायालय: ACJM-12\nअपील संख्या: 12/2026',
      );
      expect(explicit.category, DakCategory.highCourt);
      expect(explicit.fields['court_name'], 'ACJM-12');
    });

    test('high court and ADR fields are category-specific', () {
      final high = DakOcrParser.parse(
        'उच्च न्यायालय से संबंधित\n'
        'अपील नंबर: CRLA 41/2026\nवादी बनाम: राज्य बनाम नमूना\n'
        'तारीख पेशी: 22.12.2026\nअपराध संख्या: 999/2026',
      );
      expect(high.fields, {
        'appeal_no': 'CRLA 41/2026',
        'parties': 'राज्य बनाम नमूना',
        'next_date': '2026-12-22',
      });
      final adr = DakOcrParser.parse(
        'मध्यस्थता केन्द्र के नोटिस\n'
        'प्राप्तकर्ता: नमूना\nपिता का नाम: उदाहरण\nपता: ग्राम परीक्षण\n'
        'न्यायालय का नाम: ADR\nआवेदक: यह भूमिका अलग है',
      );
      expect(adr.fields, {
        'court_name': 'ADR',
        'recipient_name': 'नमूना पिता उदाहरण निवासी ग्राम परीक्षण',
        'father_name': 'उदाहरण',
        'address': 'ग्राम परीक्षण',
      });
    });

    test('existing shorthand extraction re-used without procedural section inference', () {
      final result = DakOcrParser.parse(
        'अग्रिम जमानत प्रार्थना पत्र अन्तर्गत धारा 482\n'
        '2- मु०अ०सं०-0078/2026 अन्तर्गत धारा- 316(2), 318(4) BNS\n'
        'आवेदक का नाम- नमूना व्यक्ति\nतारीख पेशी- 17/12/2026',
      );
      expect(result.fields['crime_no'], '0078/2026');
      expect(result.fields['sections'], '316(2), 318(4) BNS');
      expect(result.fields['next_date'], '2026-12-17');
      expect(result.fields['applicant_name'], 'नमूना व्यक्ति');
    });

    test('invalid and generic dates are never converted to hearing dates', () {
      final result = DakOcrParser.parse(
        'आत्मसमर्पण सूचना\n'
        'दिनांक: 12/12/2026\nतारीख पेशी: 31/02/2026',
      );
      expect(result.fields.containsKey('next_date'), isFalse);
    });

    test('a High Court citation inside another letter is not its category', () {
      final result = DakOcrParser.parse(
        'प्रार्थना पत्र आत्मसमर्पण\n'
        'इस आवेदन में माननीय उच्च न्यायालय के आदेश का उल्लेख है।\nआवेदक: नमूना',
      );
      expect(result.categories, [DakCategory.surrenderApplication]);
      expect(result.fields['applicant_name'], 'नमूना');
    });

    test('two letters in one PDF remain distinct page proposals', () {
      final source = PrintedOcrParser.parsePages([
        'आत्मसमर्पण सूचना\nआवेदक: पहला व्यक्ति\nअपराध संख्या: 12/2026',
        'वाहन रिलीज आदेश\nआवेदक: दूसरा व्यक्ति\nवाहन संख्या: UP32 AA 1234',
      ]).withSourceDocuments(['document-a', 'document-a']);
      final result = DakOcrParser.parseDraft(source);
      expect(result.length, 2);
      expect(result.map((r) => r.page), [1, 2]);
      expect(result.map((r) => r.category), [
        DakCategory.surrenderNotice,
        DakCategory.vehicleRelease,
      ]);
      expect(result.first.fields['applicant_name'], 'पहला व्यक्ति');
      expect(result.last.fields['applicant_name'], 'दूसरा व्यक्ति');
      expect(result.last.fields.containsKey('crime_no'), isFalse);
      expect(result.first.sourceDocument, 'document-a');
    });

    test('two standalone headings on one page require crop even after category choice', () {
      const text =
          'आत्मसमर्पण सूचना\nआवेदक: पहला व्यक्ति\n'
          'आत्मसमर्पण सूचना\nअपराध संख्या: 77/2026';
      for (final category in [null, DakCategory.surrenderNotice]) {
        final result = DakOcrParser.parse(text, category: category);
        expect(result.requiresDocumentSplit, isTrue);
        expect(result.fields, isEmpty);
      }
    });

    test('alternate OCR disagreement and within-stream conflict both stay unfilled', () {
      final source = PrintedOcrParser.parseAlternatives([
        [
          'आत्मसमर्पण सूचना\nआवेदक: राम\nअपराध संख्या: 12/2026',
          'आत्मसमर्पण सूचना\nआवेदक: श्याम\nअपराध संख्या: 12/2026',
        ],
        [
          'वाहन रिलीज आदेश\nआवेदक: राम\nआवेदक: श्याम',
          'वाहन रिलीज आदेश\nआवेदक: राम',
        ],
      ]);
      final result = DakOcrParser.parseDraft(source);
      expect(result.first.fields, {'crime_no': '12/2026'});
      expect(result.first.conflictedFields, contains('applicant_name'));
      expect(result.last.fields.containsKey('applicant_name'), isFalse);
      expect(result.last.conflictedFields, contains('applicant_name'));
    });

    test(
      'unknown category stays review-only and manual choice retains conflicts',
      () {
        final source = PrintedOcrParser.parseAlternatives([
          ['अपरिचित पत्र\nआवेदक: राम', 'अपरिचित पत्र\nआवेदक: श्याम'],
        ]);
        final unknown = DakOcrParser.parseDraft(source).single;
        expect(unknown.needsCategoryReview, isTrue);
        expect(unknown.fields, isEmpty);
        final selected = DakOcrParser.parseDraft(
          source,
          category: DakCategory.surrenderApplication,
        ).single;
        expect(selected.fields.containsKey('applicant_name'), isFalse);
        expect(selected.conflictedFields, contains('applicant_name'));
      },
    );

    test('offline draft fallback retains unknown-page fields and source', () {
      const text =
          'अपरिचित पत्र\nन्यायालय: CJM-18\n'
          'तारीख पेशी: 17/12/2026\nआवेदक: नमूना';
      final source = PrintedOcrParser.parse(text)
          .withSourceDocuments(['unknown-photo'])
          .withSourcePageNumbers([7]);
      final result = DakOcrParser.parseDraft(
        source,
        fallbackToOther: true,
      ).single;
      expect(result.category, DakCategory.other);
      expect(result.needsCategoryReview, isFalse);
      expect(result.fields, {
        'court_name': 'CJM-18',
        'next_date': '2026-12-17',
      });
      expect(result.rawText, text);
      expect(result.page, 7);
      expect(result.sourceDocument, 'unknown-photo');
      expect(
        result.warnings,
        contains('श्रेणी उपलब्ध नहीं है; डाक अन्य में रखी गई है।'),
      );
    });

    test(
      'unknown alternate OCR pages use Other without resolving conflicts',
      () {
        final source = PrintedOcrParser.parseAlternatives([
          [
            'अपरिचित पत्र\nन्यायालय: CJM-18\nतारीख पेशी: 17/12/2026',
            'अपरिचित पत्र\nन्यायालय: CJM-19\nतारीख पेशी: 17/12/2026',
          ],
          ['साक्षी सम्मन\nसाक्षी: नमूना व्यक्ति'],
        ]).withSourcePageNumbers([3, 8]);
        final result = DakOcrParser.parseDraft(source, fallbackToOther: true);
        expect(result.map((page) => page.category), [
          DakCategory.other,
          DakCategory.witnessSummons,
        ]);
        expect(result.map((page) => page.page), [3, 8]);
        expect(result.first.fields, {'next_date': '2026-12-17'});
        expect(result.first.conflictedFields, contains('court_name'));
        expect(result.last.fields['recipient_name'], 'नमूना व्यक्ति');
      },
    );

    test(
      'Other fallback preserves ambiguous known categories and manual choice',
      () {
        final source = PrintedOcrParser.parseAlternatives([
          [
            'प्रार्थना पत्र आत्मसमर्पण\nआवेदक: नमूना',
            'साक्षी सम्मन\nसाक्षी: नमूना साक्षी',
          ],
        ]);
        final ambiguous = DakOcrParser.parseDraft(
          source,
          fallbackToOther: true,
        ).single;
        expect(ambiguous.needsCategoryReview, isTrue);
        expect(ambiguous.fields, isEmpty);
        expect(
          ambiguous.categories,
          containsAll([
            DakCategory.surrenderApplication,
            DakCategory.witnessSummons,
          ]),
        );
        final selected = DakOcrParser.parseDraft(
          source,
          category: DakCategory.surrenderApplication,
          fallbackToOther: true,
        ).single;
        expect(selected.category, DakCategory.surrenderApplication);
        expect(selected.fields, {'applicant_name': 'नमूना'});
      },
    );
  });

  group('existing AI pipeline DAK isolation', () {
    test(
      'name evidence preserves explicit applicant, surety and father roles',
      () {
        final wrong = _decode([
          _value('applicant_name', 'राम', 'जमानतदार का नाम: राम', 1),
          _value('father_name', 'राम', 'राम पुत्र श्याम', 1),
          _value('recipient_name', 'श्याम', 'आवेदक: श्याम', 1),
        ], document: true);
        expect(wrong.cases, isEmpty);
        final correct = _decode([
          _value('applicant_name', 'राम', 'आवेदक का नाम: राम', 1),
          _value('father_name', 'श्याम', 'राम पुत्र श्याम', 1),
          _value('surety_name', 'मोहन', 'जमानतदार का नाम: मोहन', 1),
        ], document: true);
        expect(correct.cases.single.value('applicant_name'), 'राम');
        expect(correct.cases.single.value('father_name'), 'श्याम');
        expect(correct.cases.single.value('surety_name'), 'मोहन');
      },
    );

    test('hearing date role is bound to value, and issue/past/cancelled dates stay empty', () {
      const quote = 'जारी दिनांक: 01/12/2026; तारीख पेशी: 05/12/2026';
      expect(
        DakOcrParser.hasHearingDateRole(quote, expectedDate: '2026-12-01'),
        isFalse,
      );
      expect(
        DakOcrParser.hasHearingDateRole(quote, expectedDate: '2026-12-05'),
        isTrue,
      );
      for (final evidence in [
        quote,
        'पिछली पेशी: 01/12/2026',
        'hearing date 01/12/2026 cancelled',
        'पत्र जारी दिनांक: 01/12/2026; पेशी अभी तय नहीं है',
      ]) {
        final plan = _decode([
          _value('next_date', '2026-12-01', evidence, 1),
        ], document: true);
        expect(plan.cases, isEmpty, reason: evidence);
      }
      final local = DakOcrParser.parse(
        'आत्मसमर्पण सूचना\n'
        'पत्र जारी दिनांक: 01/12/2026\nपिछली पेशी: 02/12/2026\n'
        'तारीख पेशी: 05/12/2026',
      );
      expect(local.fields['next_date'], '2026-12-05');
    });

    test('inline typing never strips previous hearing qualifiers', () {
      for (final typed in [false, true]) {
        for (final old in [
          'पिछली पेशी: 02/12/2026',
          'पूर्व तारीख पेशी: 02/12/2026',
          'previous hearing date: 02/12/2026',
        ]) {
          final onlyOld = DakOcrParser.parse(
            'आत्मसमर्पण सूचना\n$old', typed: typed);
          expect(onlyOld.fields['next_date'], isNull, reason: old);
          final mixed = DakOcrParser.parse(
            'आत्मसमर्पण सूचना\n$old\nतारीख पेशी: 05/12/2026',
            typed: typed);
          expect(mixed.fields['next_date'], '2026-12-05', reason: old);
        }
      }
    });

    test('request is draft-only and excludes case identities and mutation metadata', () {
      final body = PairviAiClient.requestBody(
        'डाक पढ़ें',
        caseOnly: false,
        form: PairviAiForm.dak,
      );
      final schema =
          (body['generationConfig'] as Map)['responseJsonSchema'] as Map;
      expect(((schema['properties'] as Map)['action'] as Map)['enum'], [
        'caseDraft',
      ]);
      final allowed = PairviAiRegistry.fieldsFor(PairviAiForm.dak);
      final prompt =
          ((body['systemInstruction'] as Map)['parts'] as List).first['text']
              as String;
      expect(
        prompt,
        isNot(contains('prefer charge-sheet case and person details')),
      );
      expect(prompt, contains('never join pages automatically'));
      expect(
        allowed.keys,
        containsAll(['dak_category', 'applicant_name', 'court_name']),
      );
      for (final forbidden in [
        'year',
        'cnr',
        'thana',
        'case_id',
        'serial_number',
        'reminder_at_utc',
        'status',
        'court',
      ]) {
        expect(allowed.containsKey(forbidden), isFalse, reason: forbidden);
      }
      final context = PairviAiContext(
        form: PairviAiForm.dak,
        currentValues: {
          'applicant_name': 'PRIVATE VALUE',
          'next_date': '2026-12-20',
        },
      );
      expect(
        context.suggestions.map((p) => p.instruction).join(' '),
        isNot(contains('PRIVATE VALUE')),
      );
    });

    test(
      'decoder requires evidence for category and filters fields by category',
      () {
        const text =
            'प्रार्थना पत्र आत्मसमर्पण\nआवेदक: राम\nपता: PRIVATE ADDRESS';
        final plan = _decode([
          _value(
            'dak_category',
            'surrenderApplication',
            'प्रार्थना पत्र आत्मसमर्पण',
          ),
          _value('applicant_name', 'राम', 'आवेदक: राम'),
          _value('address', 'PRIVATE ADDRESS', 'पता: PRIVATE ADDRESS'),
          _value('case_id', '20', '20'),
        ], instruction: text);
        expect(plan.cases.single.fields.map((f) => f.key), [
          'dak_category',
          'applicant_name',
        ]);
        final unsupported = _decode([
          _value('dak_category', 'surrenderApplication', 'साधारण पत्र'),
        ], instruction: 'साधारण पत्र');
        expect(unsupported.cases, isEmpty);
      },
    );

    test('date evidence and global page bounds use shared validator', () {
      final plan = _decode([
        _value('next_date', '2026-12-22', 'तारीख पेशी 21/12/2026', 1),
        _value('applicant_name', 'राम', 'आवेदक राम', 5),
        _value('court_name', 'CJM-18', 'न्यायालय CJM-18', 4),
      ], document: true);
      expect(plan.cases.single.fields.map((f) => f.key), ['court_name']);
      expect(plan.cases.single.fields.single.page, 4);
    });

    test(
      'notice issue date cannot become hearing date despite matching digits',
      () {
        final plan = _decode([
          _value('next_date', '2026-12-12', 'पत्र जारी दिनांक 12/12/2026', 1),
          _value('applicant_name', 'राम', 'आवेदक राम', 1),
        ], document: true);
        expect(plan.cases.single.value('next_date'), isEmpty);
        final hearing = _decode([
          _value('next_date', '2026-12-22', 'तारीख पेशी 22/12/2026', 1),
        ], document: true);
        expect(hearing.cases.single.value('next_date'), '2026-12-22');
      },
    );

    test(
      'a model record mixing source pages is split before schema validation',
      () {
        final plan = _decode([
          _value(
            'dak_category',
            'surrenderApplication',
            'प्रार्थना पत्र आत्मसमर्पण',
            1,
          ),
          _value('applicant_name', 'राम', 'आवेदक राम', 1),
          _value('dak_category', 'vehicleRelease', 'वाहन रिलीज आदेश', 2),
          _value('vehicle_no', 'UP00 XX 1234', 'वाहन संख्या UP00 XX 1234', 2),
        ], document: true);
        expect(plan.cases.length, 2);
        expect(plan.cases.first.value('applicant_name'), 'राम');
        expect(plan.cases.first.value('vehicle_no'), isEmpty);
        expect(plan.cases.last.value('vehicle_no'), 'UP00 XX 1234');
        expect(plan.cases.last.value('applicant_name'), isEmpty);
        expect(
          plan.cases.every(
            (record) => record.fields.map((f) => f.page).toSet().length == 1,
          ),
          isTrue,
        );
      },
    );

    test(
      'form policy cannot import unrelated category fields or forged values',
      () {
        const original = PairviAiCase([
          PairviAiValue(
            'dak_category',
            'surrenderApplication',
            'आत्मसमर्पण आवेदन',
            1,
          ),
          PairviAiValue('applicant_name', 'राम', 'आवेदक राम', 1),
          PairviAiValue('address', 'पता', 'पता', 1),
        ], []);
        final valid = PairviAiFormPolicy.validate(
          original: original,
          selected: original,
          form: PairviAiForm.dak,
        );
        expect(valid.fields.map((f) => f.key), [
          'dak_category',
          'applicant_name',
        ]);
        expect(
          () => PairviAiFormPolicy.validate(
            original: original,
            selected: const PairviAiCase([
              PairviAiValue(
                'applicant_name',
                'अन्य व्यक्ति',
                'अन्य व्यक्ति',
                1,
              ),
            ], []),
            form: PairviAiForm.dak,
          ),
          throwsA(isA<PairviAiException>()),
        );
      },
    );

    test(
      'same-valued letters on different pages never merge across providers',
      () {
        PairviAiPlan letter(int page) => PairviAiPlan(
          PairviAiAction.caseDraft,
          cases: [
            PairviAiCase([
              PairviAiValue('applicant_name', 'राम', 'आवेदक राम', page),
            ], const []),
          ],
        );
        final separate = PairviAiFusion.combine([
          PairviProviderResult(PairviAiProvider.gemini, letter(1)),
          PairviProviderResult(PairviAiProvider.groq, letter(2)),
        ], form: PairviAiForm.dak);
        expect(separate.cases.length, 2);
        expect(separate.hasConflict, isTrue);
        final same = PairviAiFusion.combine([
          PairviProviderResult(PairviAiProvider.gemini, letter(1)),
          PairviProviderResult(PairviAiProvider.groq, letter(1)),
        ], form: PairviAiForm.dak);
        expect(same.cases.length, 1);
        expect(same.hasConflict, isFalse);
        expect(
          PairviAiFusion.compareRecheck(
            letter(1),
            letter(2),
            form: PairviAiForm.dak,
          ),
          isFalse,
        );
        expect(
          PairviAiFusion.compareRecheck(
            letter(1),
            letter(1),
            form: PairviAiForm.dak,
          ),
          isTrue,
        );
        final changedQuote = PairviAiPlan(
          PairviAiAction.caseDraft,
          cases: [
            const PairviAiCase([
              PairviAiValue(
                'applicant_name',
                'राम',
                'दूसरे पत्र में आवेदक राम',
                1,
              ),
            ], []),
          ],
        );
        expect(
          PairviAiFusion.compareRecheck(
            letter(1),
            changedQuote,
            form: PairviAiForm.dak,
          ),
          isFalse,
        );
        // Existing case-only comparisons retain their original semantics.
        expect(PairviAiFusion.compareRecheck(letter(1), letter(2)), isTrue);
      },
    );

    test(
      'labelled DAK text uses local parsing without permitting navigation',
      () {
        final plan = PairviLocalCommands.interpret(
          'आत्मसमर्पण सूचना\nआवेदक: राम',
          form: PairviAiForm.dak,
        );
        expect(plan!.action, PairviAiAction.caseDraft);
        expect(plan.cases.single.value('applicant_name'), 'राम');
        expect(
          PairviLocalCommands.interpret('खोजें राम', form: PairviAiForm.dak),
          isNull,
        );
      },
    );
  });
}
