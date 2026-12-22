part of 'dak_ocr_parser.dart';

abstract final class _DakMappingEngine {
  static bool mapSubject(String text, DakCategory? chosen,
      List<DakLabelledValue> labelled, List<DakLabelledValue> tableFacts,
      Set<String> allowed, Map<String, Map<String, String>> values,
      List<String> warnings) {
    var split = false;
    // The heading is direct evidence for the existing subject field. When
    // multiple distinct headings occur, leave all fields for manual review.
    if (allowed.contains('subject')) {
      final headings = <String, String>{};
      for (final line in text.split(RegExp(r'[\r\n]+')).take(14)) {
        final type = DakRecord.letterSubjectType(line);
        if (type == null) continue;
        if (chosen == DakCategory.vehicleRelease && DakRecord.vehicleTypes.contains(type) ||
            chosen == DakCategory.other && (DakRecord.knownOtherTypes.contains(type) || DakRecord.vehicleTypes.contains(type))) {
          headings[DakRecord.letterSubjectValue(line)!] = line.trim();
        }
      }
      for (final item in [...labelled, ...tableFacts]) {
        if (item.key != 'subject') continue;
        final type = DakRecord.letterSubjectType(item.value);
        if (type != null &&
            (chosen == DakCategory.vehicleRelease && DakRecord.vehicleTypes.contains(type) ||
             chosen == DakCategory.other && (DakRecord.knownOtherTypes.contains(type) || DakRecord.vehicleTypes.contains(type)))) {
          headings[DakRecord.letterSubjectValue(item.value)!] = item.evidence;
        }
      }
      if (headings.isNotEmpty &&
          headings.keys.every((key) => DakRecord.letterSubjectType(key) == DakRecord.bwType)) {
        final amounts = DakRecord.bwLabelledAmounts(text);
        final bareEvidence = headings[DakRecord.bwType];
        if (amounts.isNotEmpty || headings.keys.any((key) => key != DakRecord.bwType)) {
          headings.remove(DakRecord.bwType);
          for (final entry in amounts.entries) {
            headings[entry.key] = [if (bareEvidence != null) bareEvidence, entry.value].join('\n');
          }
        }
      }
      if (headings.length == 1) {
        values['subject'] = headings;
        allowed.addAll(chosen!.fieldsForSubject(headings.keys.single));
      } else if (headings.length > 1) {
        warnings.add('पत्र के अलग-अलग प्रकार मिले; मूल पत्र अलग करके जाँचें।');
        split = true;
        allowed.clear();
      }
    }
    return split;
  }
}
