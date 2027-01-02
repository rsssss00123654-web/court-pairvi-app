part of 'case_form_screen.dart';

abstract final class _CaseFormMapping {
  static PairviAiCase appendRemarks(PairviAiCase original, String existingRemarks) {
      // Existing remarks are not overwritten; append explicit new lines.
      final old = existingRemarks.trim();
      final fields = [
        for (final v in original.fields)
          if (v.key == 'remarks' && old.isNotEmpty)
            PairviAiValue(v.key, [...old.split('\n'),
              ...v.value.split('\n').where((line) => !old.split('\n').contains(line))].join('\n'),
              v.evidence,0, confidence: v.confidence)
          else v,
      ];
      return PairviAiCase(fields, original.people);
  }

  static Map<String, String> learningFields(CaseModel model) => {
    'case_no': model.mukadmaNo, 'crime_no': model.crimeNo,
    'year': model.year.toString(), 'cnr': model.cnrNo,
    'sections': model.sections, 'next_date': model.nextDate,
    'chargesheet_date': model.chargesheetDate,
    'cognizance_date': model.cognizanceDate, 'charge_date': model.chargeFrameDate,
    'court': model.courtName, 'thana': model.thana,
  };
}
