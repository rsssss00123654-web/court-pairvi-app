import '../models/case_model.dart';
import '../models/dak_record.dart';
import 'dak_court_match.dart';
import 'dak_search.dart';

/// Advisory matching only: never merges or changes a case or Dak.
class DakIdentity {
  static String text(String value) => DakSearch.normalize(value);

  static String station(String source) {
    final match = RegExp(r'(?:^|[\n\r,;।])[ \t]*(?:थाना(?: का नाम)?|police station)(?:[ \t]*[:：–-][ \t]*|[ \t]+)([^\n\r,;।]+)', caseSensitive: false)
      .firstMatch(source);
    return match?.group(1)?.trim() ?? '';
  }

  static String number(String value) {
    final match = RegExp(r'^(\d{1,12})(?:/(\d{2,4}))?$').firstMatch(text(value));
    if (match == null) return '';
    final serial = int.tryParse(match.group(1)!);
    if (serial == null || serial <= 0) return '';
    final year = match.group(2);
    return year == null ? '$serial' : '$serial/$year';
  }

  static String caseCrime(CaseModel item) {
    final raw = number(item.crimeNo);
    if (raw.isEmpty || raw.contains('/')) return raw;
    return item.year >= 1900 && item.year <= 2100
      ? '$raw/${item.year}' : raw;
  }

  static bool conflict(String a, String b) =>
      a.isNotEmpty && b.isNotEmpty && a != b;

  static String _key(DakRecord item, String field) {
    final value = item.value(field);
    return switch (field) {
      'crime_no' || 'case_no' => number(value),
      'court_name' => DakCourtMatch.key(value),
      _ => text(value),
    };
  }

  /// Same receipt date/category, strong identity and no conflicting person,
  /// court, police station or date. A shared name alone never suffices.
  static bool possibleDuplicate(DakRecord a, DakRecord b) {
    if ((a.id != null && a.id == b.id) ||
        a.category != b.category || a.receivedDate != b.receivedDate ||
        (a.caseId != null && b.caseId != null && a.caseId != b.caseId) ||
        conflict(text(station(a.sourceText)), text(station(b.sourceText))) ||
        conflict(a.effectiveDueDate, b.effectiveDueDate)) return false;
    final aType = DakRecord.musannaSubjectType(a.value('subject'));
    final bType = DakRecord.musannaSubjectType(b.value('subject'));
    if (aType != null && bType != null && aType != bType) return false;
    const roles = ['recipient_name','applicant_name','accused_name','surety_name',
      'opponent_name','father_name','address','opponent_address','parties'];
    const identifiers = ['crime_no','case_no','appeal_no','vehicle_no','court_name'];
    for (final key in [...roles, ...identifiers]) {
      if (conflict(_key(a,key), _key(b,key))) return false;
    }
    final source = text(a.sourceText);
    if (source.length >= 16 && source == text(b.sourceText)) return true;
    bool equal(String key) => _key(a,key).isNotEmpty && _key(a,key) == _key(b,key);
    final sameCase = a.caseId != null && a.caseId == b.caseId;
    final sameCourtCase = equal('case_no') && equal('court_name');
    final sameCrime = equal('crime_no') && _key(a,'crime_no').contains('/') &&
      (sameCase || (station(a.sourceText).isNotEmpty &&
        text(station(a.sourceText)) == text(station(b.sourceText))));
    final strong = sameCase || sameCourtCase || sameCrime ||
      (equal('appeal_no') && _key(a,'appeal_no').contains('/')) || equal('vehicle_no');
    if (a.category == DakCategory.witnessSummons) {
      return strong && equal('recipient_name') &&
        a.effectiveDueDate.isNotEmpty && a.effectiveDueDate == b.effectiveDueDate;
    }
    return strong && (roles.any(equal) ||
      a.effectiveDueDate.isNotEmpty && a.effectiveDueDate == b.effectiveDueDate);
  }

  static int caseScore(DakRecord dak, CaseModel item) {
    if (item.id == null || item.archivedAtUtc != null || item.deletedAtUtc != null) return 0;
    final crime = number(dak.value('crime_no'));
    final existingCrime = caseCrime(item);
    final caseNo = number(dak.value('case_no'));
    final existingCase = number(item.mukadmaNo);
    final court = DakCourtMatch.key(dak.value('court_name'));
    final existingCourt = DakCourtMatch.key(item.courtName);
    final thana = text(station(dak.sourceText));
    final existingThana = text(item.thana);
    if (conflict(caseNo, existingCase) || conflict(court, existingCourt) ||
        conflict(thana, existingThana)) return 0;
    if (crime.isNotEmpty && existingCrime.isNotEmpty &&
        (crime.split('/').first != existingCrime.split('/').first ||
          crime.contains('/') && existingCrime.contains('/') && crime != existingCrime)) return 0;
    final sameCrime = crime.isNotEmpty && crime == existingCrime && crime.contains('/');
    final sameCase = caseNo.isNotEmpty && caseNo == existingCase;
    final sameCourt = court.isNotEmpty && court == existingCourt;
    final sameStation = thana.isNotEmpty && thana == existingThana;
    if (!(sameCase && sameCourt || sameCrime && (sameStation || sameCourt || sameCase))) return 0;
    return (sameCrime ? 4 : 0) + (sameCase ? 4 : 0) +
      (sameCourt ? 2 : 0) + (sameStation ? 3 : 0);
  }
}
