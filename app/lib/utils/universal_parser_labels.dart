import 'smart_parser_core.dart';

/// Explicit multilingual court vocabulary shared by Case and Dak.
/// Only headings are aliases: values, names and identifiers are unchanged.
abstract final class UniversalParserLabels {
  static final _historicalHearing = RegExp(
    r'पिछल|(?:पूर्व|गत|बीती)\s*(?:(?:तारीख|दिनांक)\s*)?(?:पेशी|सुनवाई|तिथि)|निरस्त|रद्द|नहीं|\b(?:previous|last|prior|old|cancelled|canceled|not|vacated)\b',
    caseSensitive: false,
  );

  static bool historicalHearingLabel(String raw) =>
      _historicalHearing.hasMatch(raw.replaceAll('_', ' '));

  static const hearingHeadingPattern = r'(?:next hearing|date of next hearing|next listing date|scheduled hearing date|अगली सुनवाई का दिनांक|अगली सुनवाई की दिनांक|पेशी के लिए निर्धारित तिथि|tarikh peshi|agli peshi|peshi date|नियत\s*(?:तिथि|दिनांक)|तारीख\s*पेशी|दिनांक\s*पेशी|अग्रिम\s*पेशी|पेशी(?:\s*(?:की\s*तारीख|तिथि|दिनांक))?|अगली\s*(?:सुनवाई|तारीख|तिथि)|अग्रिम\s*(?:तिथि|तारीख)|next[_\s]+(?:hearing\s+)?date|hearing\s+date|date\s+of\s+(?:hearing|appearance)|appearance\s+date|उपस्थित(?:ि)?\s*(?:होने\s*)?(?:की\s*)?(?:तिथि|तारीख))';

  static const explicitNextHeadingPattern =
      r'अगली\s*पेशी(?:\s*की\s*(?:तारीख|तिथि))?|अगली\s*सुनवाई(?:\s*(?:का|की)\s*(?:दिनांक|तिथि|तारीख))?|अग्रिम\s*(?:तिथि|तारीख|पेशी)|अगली\s*(?:तिथि|तारीख)|नियत\s*(?:तिथि|दिनांक)|(?:तारीख|दिनांक)\s*पेशी|पेशी\s*(?:तिथि|तारीख|दिनांक|की\s*तारीख)|next\s*(?:hearing\s*)?date|date of next hearing|next listing date|scheduled hearing date|पेशी के लिए निर्धारित तिथि|tarikh peshi|agli peshi|peshi date';

  static bool hasHearingDateRole(String evidence, {String? expectedDate}) {
    final text = SmartParserCore.digits(evidence).replaceAll('／', '/');
    final matches = RegExp(
      hearingHeadingPattern + r'\s*[:：.\-–]?\s*(?:को\s*)?(\d{4}-\d{2}-\d{2}|\d{1,2}[-/.]\d{1,2}[-/.](?:\d{4}|\d{2})|\d{1,2}(?:st|nd|rd|th)?[ -]+[a-z\u0900-\u097f]+\.?[ -]+\d{4})(?!\d)',
      caseSensitive: false,
    ).allMatches(text);
    for (final match in matches) {
      final date = SmartParserCore.isoDate(match.group(1)!, shortYear: true);
      if (date == null || (expectedDate != null && date != expectedDate)) continue;
      final lineStart = text.lastIndexOf('\n', match.start);
      final lineEnd = text.indexOf('\n', match.end);
      final line = text.substring(lineStart < 0 ? 0 : lineStart + 1,
          lineEnd < 0 ? text.length : lineEnd);
      if (!historicalHearingLabel(line)) return true;
    }
    return false;
  }

  /// A reusable hearing heading cannot describe an old, cancelled,
  /// issue or judgment date. Restrict every token to generic vocabulary.
  static bool safeHearingLabel(String raw) {
    final tokens = raw.trim().toLowerCase().split(RegExp(r'[\s./()-]+'))
        .where((word) => word.isNotEmpty).toSet();
    const dateWords = {'तिथि','दिनांक','तारीख','दिन','दिवस','date','day'};
    const hearing = {'पेशी','सुनवाई','अगली','अग्रिम','नियत','hearing','listing','next','scheduled'};
    const allowed = {...dateWords, ...hearing, 'की','का','के','लिए','निर्धारित',
      'of','the','for','on'};
    return raw.length <= 48 && tokens.every(allowed.contains) &&
        tokens.any(dateWords.contains) && tokens.any(hearing.contains);
  }

  // Dispatch/transmission wording is distinct from preparation or signature.
  static const dispatchDatePattern =
      r'(?:(?:न्यायालय\s+में\s+)?आरोप\s*[- ]?पत्र\s*(?:प्रेषित(?:\s+करने)?|प्रेषण|भेजने)\s*(?:(?:का|की)\s*)?(?:दिनांक|तिथि|तारीख)|(?:date\s+of\s+)?charge\s*sheet\s+dispatch(?:\s+date)?)';

  static bool isDispatchDateLabel(String raw) => RegExp(
    '^$dispatchDatePattern' + r'$', caseSensitive: false,
  ).hasMatch(raw.trim());

  static const commonFields = <String, String>{
    'fir number': 'crime_no',
    'fir reference number': 'crime_no',
    'fir registration number': 'crime_no',
    'mukadma sankhya': 'case_no',
    'mukadma number': 'case_no',
    'apradh sankhya': 'crime_no',
    'apradh number': 'crime_no',
    'case reference number': 'case_no',
    'वाद क्रमांक': 'case_no',
    'dharayein': 'sections',
    'dhara': 'sections',
    'applicable sections': 'sections',
    'लागू धाराएँ': 'sections',
    'next hearing': 'next_date',
    'date of next hearing': 'next_date',
    'next listing date': 'next_date',
    'scheduled hearing date': 'next_date',
    'अगली सुनवाई का दिनांक': 'next_date',
    'अगली सुनवाई की दिनांक': 'next_date',
    'पेशी के लिए निर्धारित तिथि': 'next_date',
    'tarikh peshi': 'next_date',
    'agli peshi': 'next_date',
    'peshi date': 'next_date',
  };

  /// Do not use ambiguous generic 'date', 'number', 'name' or 'mobile'.
  static const caseFields = <String, String>{
    'name of court': 'court',
    'nyayalay': 'court',
    'nyayalaya': 'court',
    'courtroom number': 'court_number',
    'case police station': 'thana',
    'police station of case': 'thana',
    'abhiyukt ka naam': 'accused',
    'sakshi ka naam': 'witness',
    'gawah ka naam': 'witness',
    'pita ka naam': 'father',
    'pura pata': 'residence',
    'name of accused': 'accused',
    'name of witness': 'witness',
    'name of complainant': 'plaintiff',
    'cnr no': 'cnr',
    'date of cognizance': 'cognizance_date',
    'date of framing of charge': 'charge_date',
    'date of charge sheet dispatch': 'chargesheet_date',
  };

  static const dakFields = <String, String>{
    'name of court': 'court_name',
    'nyayalay': 'court_name',
    'nyayalaya': 'court_name',
    'abhiyukt ka naam': 'accused_name',
    'sakshi ka naam': 'recipient_name',
    'gawah ka naam': 'recipient_name',
    'avedak ka naam': 'applicant_name',
    'prarthi ka naam': 'applicant_name',
    'pita ka naam': 'father_name',
    'name of accused': 'accused_name',
    'name of witness': 'recipient_name',
    'name of applicant': 'applicant_name',
    'name of petitioner': 'applicant_name',
    'name of respondent': 'opponent_name',
    'name of surety': 'surety_name',
    'नाम आवेदक': 'applicant_name',
    'नाम अभियुक्त': 'accused_name',
    'registration number of vehicle': 'vehicle_no',
    'vehicle registration number': 'vehicle_no',
    'mobile device details': 'document_details',
    'phone model': 'document_details',
    'appeal reference number': 'appeal_no',
  };
}
