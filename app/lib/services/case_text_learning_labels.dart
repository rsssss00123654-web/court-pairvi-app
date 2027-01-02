part of 'case_text_entry.dart';

class _CaseTeachableLabels {
  _CaseTeachableLabels(this.teachable);
  final Map<String, ({String label, String value})> teachable;
  final conflictedLabels = <String>{};
  void offerLabel(String label, String value) {
      if (CaseTextEntry._missing(value) || CaseTextEntry._uncertain(value) ||
          !CaseParserLearning.safePasteLabel(label,value) ||
          CaseTextEntry._knownKey(label) != null || CaseTextEntry._roleKind(label) != null ||
          CaseTextEntry._unsupportedRole.hasMatch(label) ||
          !CaseParserLearning.pasteFields.keys.any((key) =>
              CaseParserLearning.validPasteTarget(label,value,key))) return;
      final id = FlexiblePasteText.labelKey(label);
      if (conflictedLabels.contains(id)) return;
      final previous = teachable[id];
      if (previous != null && previous.value != value) {
        teachable.remove(id);
        conflictedLabels.add(id);
        return;
      }
      if (previous == null && teachable.length >= 12) return;
      teachable[id] = (label:label,value:value);
    }
}
