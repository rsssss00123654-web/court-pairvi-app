part of 'case_text_entry.dart';

class _CaseScalarFields {
  _CaseScalarFields(this.fields, this.clashes, this.warnings, this.remarkLines);
  final Map<String, PairviAiValue> fields;
  final Set<String> clashes, warnings, remarkLines;
  void add(String key, String raw, String source) {
      if (CaseTextEntry._missing(raw)) return;
      final value = CaseTextEntry._uncertain(raw) ? null :
          const {'next_date','chargesheet_date','cognizance_date','charge_date'}.contains(key)
          ? SmartParserCore.isoDate(raw, shortYear:key == 'next_date')
          : (key == 'case_no' || key == 'crime_no')
            ? SmartParserCore.caseNumber(raw)
            : PairviAiRegistry.normalize(key, raw);
      if (value == null) {
        if (source.length <= 1000) remarkLines.add(source.trim());
        warnings.add(PairviAiRegistry.label(key) + ': मान स्पष्ट नहीं, स्वयं जाँचें।');
        return;
      }
      final old = fields[key];
      if (old != null && !ParserConflicts.agrees([old.value, value], CaseTextEntry._compact)) {
        clashes.add(key);
        warnings.add(PairviAiRegistry.label(key) + ': अलग मान मिले (' + old.value +
          ' / ' + value + ')।');
      } else {
        fields.putIfAbsent(key, () => PairviAiValue(key,value,source,0));
      }
    }

}
