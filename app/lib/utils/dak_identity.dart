import '../models/case_model.dart';
import '../models/dak_record.dart';
import 'dak_court_match.dart';
import 'dak_search.dart';
import 'legal_alias_parser.dart';
import 'smart_parser_core.dart';

/// Advisory matching only: never merges or changes a case or Dak.
class DakIdentity {
  static String text(String value) => DakSearch.normalize(value);

  static String station(String source) {
    final match = RegExp(
      r'(?:^|[\n\r,;।])[ \t]*(?:थाना(?: का नाम)?|police station)(?:[ \t]*[:：–-][ \t]*|[ \t]+)([^\n\r,;।]+)',
      caseSensitive: false,
    ).firstMatch(source);
    return match?.group(1)?.trim() ?? '';
  }

  static String number(String value) =>
      SmartParserCore.canonicalNumber(value) ?? '';

  static bool _conflictingCrimeYear(CaseModel item) {
    final raw = number(item.crimeNo);
    final parts = raw.split('/');
    return parts.length == 2 && parts.last.length == 4 &&
        item.year >= 1900 && item.year <= 2100 &&
        parts.last != item.year.toString();
  }

  static String caseCrime(CaseModel item) {
    final raw = number(item.crimeNo);
    if (_conflictingCrimeYear(item)) return '';
    if (raw.isEmpty || raw.contains('/')) return raw;
    return item.year >= 1900 && item.year <= 2100 ? '$raw/${item.year}' : raw;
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

  static const _personRoles = [
    'recipient_name',
    'applicant_name',
    'accused_name',
    'surety_name',
    'opponent_name',
  ];

  static String _personLine(String line) =>
      line.trim().replaceFirst(RegExp(r'^[0-9०-९]+[.)]\s*'), '').trim();

  static String _relativeKind(String? value) => switch (value) {
    'पिता' || 'पुत्र' || 'पुत्री' => 'father',
    'पति' || 'पत्नी' => 'spouse',
    _ => value ?? '',
  };

  /// Advisory duplicate matching must compare actual names, not the newly
  /// formatted display string. Explicit conflicting details still disqualify.
  /// Do not align multiple people by position or join a pair of doubtful names.
  static bool _samePeople(String a, String b) {
    if (text(a) == text(b)) return true;
    List<String> lines(String value) => value
        .split(RegExp(r'[\r\n]+'))
        .map(_personLine)
        .where((line) => line.isNotEmpty)
        .toList();
    final left = lines(a), right = lines(b);
    if (left.length != right.length || left.isEmpty) return false;
    ({String name, LegalPersonIdentity? identity}) person(String raw) {
      final parsed = LegalAliasParser.parse(raw);
      return (name: text(parsed?.name ?? raw), identity: parsed);
    }

    final remaining = right.map(person).toList();
    final usedNames = <String>{};
    for (final line in left) {
      final x = person(line);
      if (!usedNames.add(x.name)) return false;
      final candidates = remaining.where((y) => y.name == x.name).toList();
      if (candidates.length != 1) return false;
      final y = candidates.single;
      bool different(String? one, String? two) =>
          conflict(text(one ?? ''), text(two ?? ''));
      final leftInfo = x.identity, rightInfo = y.identity;
      if (different(
            _relativeKind(leftInfo?.relationship),
            _relativeKind(rightInfo?.relationship),
          ) ||
          different(leftInfo?.relativeName, rightInfo?.relativeName) ||
          different(leftInfo?.residence, rightInfo?.residence) ||
          different(leftInfo?.policeStation, rightInfo?.policeStation) ||
          different(leftInfo?.district, rightInfo?.district))
        return false;
      remaining.remove(y);
    }
    return remaining.isEmpty;
  }

  static bool _roleMatch(DakRecord a, DakRecord b, String role) =>
      a.value(role).trim().isNotEmpty &&
      b.value(role).trim().isNotEmpty &&
      _samePeople(a.personIdentity(role), b.personIdentity(role));

  /// Same receipt date/category, strong identity and no conflicting person,
  /// court, police station or date. A shared name alone never suffices.
  static bool possibleDuplicate(DakRecord a, DakRecord b) {
    if ((a.id != null && a.id == b.id) ||
        a.category != b.category ||
        a.receivedDate != b.receivedDate ||
        (a.caseId != null && b.caseId != null && a.caseId != b.caseId) ||
        conflict(text(station(a.sourceText)), text(station(b.sourceText))) ||
        conflict(a.effectiveDueDate, b.effectiveDueDate))
      return false;
    final aType = DakRecord.letterSubjectType(a.value('subject'));
    final bType = DakRecord.letterSubjectType(b.value('subject'));
    if (aType != null && bType != null && aType != bType) return false;
    if (aType == DakRecord.bwType && bType == DakRecord.bwType &&
        a.letterTypeLabel != b.letterTypeLabel) return false;
    for (final role in _personRoles) {
      if (a.value(role).trim().isNotEmpty &&
          b.value(role).trim().isNotEmpty &&
          !_roleMatch(a, b, role))
        return false;
    }
    // Even legacy details without a visible owner remain conflict evidence.
    const legacy = ['father_name', 'address', 'opponent_address', 'parties'];
    const identifiers = [
      'crime_no',
      'case_no',
      'appeal_no',
      'vehicle_no',
      'court_name',
      'document_details',
    ];
    for (final key in [...legacy, ...identifiers]) {
      if (conflict(_key(a, key), _key(b, key))) return false;
    }
    final source = text(a.sourceText);
    if (source.length >= 16 && source == text(b.sourceText)) return true;
    bool equal(String key) =>
        _key(a, key).isNotEmpty && _key(a, key) == _key(b, key);
    final sameCase = a.caseId != null && a.caseId == b.caseId;
    final sameCourtCase = equal('case_no') && equal('court_name');
    final sameCrime =
        equal('crime_no') &&
        _key(a, 'crime_no').contains('/') &&
        (sameCase ||
            (station(a.sourceText).isNotEmpty &&
                text(station(a.sourceText)) == text(station(b.sourceText))));
    final strong =
        sameCase ||
        sameCourtCase ||
        sameCrime ||
        (equal('appeal_no') && _key(a, 'appeal_no').contains('/')) ||
        equal('vehicle_no');
    if (a.category == DakCategory.witnessSummons) {
      return strong &&
          _roleMatch(a, b, 'recipient_name') &&
          a.effectiveDueDate.isNotEmpty &&
          a.effectiveDueDate == b.effectiveDueDate;
    }
    return strong &&
        (_personRoles.any((role) => _roleMatch(a, b, role)) ||
            equal('parties') ||
            a.effectiveDueDate.isNotEmpty &&
                a.effectiveDueDate == b.effectiveDueDate);
  }

  /// A unique corroborated match may be offered for confirmation. Never
  /// choose the highest score when two or more plausible cases exist.
  static CaseModel? uniqueCase(DakRecord dak, Iterable<CaseModel> cases) {
    final matches = cases
        .where((item) => caseScore(dak, item) > 0)
        .take(2)
        .toList();
    return matches.length == 1 ? matches.single : null;
  }

  /// Only blank document fields; dates, status and legal person roles are
  /// never inherited automatically from a linked case.
  static Map<String, String> linkedFill(DakRecord dak, CaseModel item) {
    if (item.id == null ||
        item.archivedAtUtc != null ||
        item.deletedAtUtc != null ||
        dak.caseId != item.id ||
        _conflictingCrimeYear(item) ||
        dak.category == DakCategory.application1734) {
      return const {};
    }
    final values = {
      'case_no': item.mukadmaNo,
      'crime_no': caseCrime(item),
      'sections': item.sections,
      'court_name': item.courtName,
      'parties': item.parties,
    };
    // An explicitly linked but inconsistent case is not a source for bulk
    // fill. Individual suggestions still require explicit review.
    if (conflict(number(dak.value('case_no')), number(item.mukadmaNo)) ||
        conflict(number(dak.value('crime_no')), caseCrime(item)) ||
        conflict(
          DakCourtMatch.key(dak.value('court_name')),
          DakCourtMatch.key(item.courtName),
        ) ||
        conflict(text(station(dak.sourceText)), text(item.thana)))
      return const {};
    return {
      for (final entry in values.entries)
        if (dak.activeFieldKeys.contains(entry.key) &&
            dak.value(entry.key).trim().isEmpty &&
            entry.value.trim().isNotEmpty &&
            entry.value.length <= (DakRecord.personFieldKeys.contains(entry.key) ? DakRecord.fieldValueLimit(entry.key) : 500))
          entry.key: entry.value.trim(),
    };
  }

  /// Historical name/address suggestions are restricted to the same explicit
  /// case link and document type; addresses require a unique matching role.
  static List<String> priorRoleValues(
    DakRecord current,
    String key,
    Iterable<DakRecord> records,
  ) {
    if (current.caseId == null ||
        !current.activeFieldKeys.contains(key) ||
        !DakRecord.personFieldKeys.contains(key))
      return const [];
    String? owner;
    if (key == 'opponent_address') {
      owner = 'opponent_name';
    } else if (key == 'address' || key == 'father_name') {
      owner = switch (current.category) {
        DakCategory.witnessSummons || DakCategory.mediation => 'recipient_name',
        DakCategory.application1734 => 'applicant_name',
        DakCategory.other
            when DakRecord.letterSubjectType(current.value('subject')) ==
                DakRecord.mobileApplicationType =>
          'applicant_name',
        _ => null,
      };
      if (owner == null) return const [];
    }
    if (owner != null &&
        (current.value(owner).trim().isEmpty ||
            RegExp(
              r'[\r\n,;।]|(?:\s)(?:और|एवं|तथा|and)(?:\s)',
              caseSensitive: false,
            ).hasMatch(current.value(owner))))
      return const [];
    final seen = <String>{};
    final result = <String>[];
    for (final item in records) {
      if (item.id != null && item.id == current.id ||
          item.caseId != current.caseId ||
          item.category != current.category ||
          item.letterTypeLabel != current.letterTypeLabel)
        continue;
      if (owner != null &&
          text(item.value(owner)) != text(current.value(owner)))
        continue;
      final value = item.value(key).trim();
      if (value.isEmpty || value.length > DakRecord.fieldValueLimit(key) || !seen.add(text(value)))
        continue;
      result.add(value);
      if (result.length == 12) break;
    }
    final query = text(current.value(key));
    if (query.isEmpty) return result;
    return [
      ...result.where((value) => text(value).contains(query)),
      ...result.where((value) => !text(value).contains(query)),
    ];
  }

  static int caseScore(DakRecord dak, CaseModel item) {
    if (item.id == null ||
        item.archivedAtUtc != null ||
        item.deletedAtUtc != null ||
        _conflictingCrimeYear(item))
      return 0;
    final crime = number(dak.value('crime_no'));
    final existingCrime = caseCrime(item);
    final caseNo = number(dak.value('case_no'));
    final existingCase = number(item.mukadmaNo);
    final court = DakCourtMatch.key(dak.value('court_name'));
    final existingCourt = DakCourtMatch.key(item.courtName);
    final thana = text(station(dak.sourceText));
    final existingThana = text(item.thana);
    if (conflict(caseNo, existingCase) ||
        conflict(court, existingCourt) ||
        conflict(thana, existingThana))
      return 0;
    if (crime.isNotEmpty &&
        existingCrime.isNotEmpty &&
        (crime.split('/').first != existingCrime.split('/').first ||
            crime.contains('/') &&
                existingCrime.contains('/') &&
                crime != existingCrime))
      return 0;
    final sameCrime =
        crime.isNotEmpty && crime == existingCrime && crime.contains('/');
    final sameCase = caseNo.isNotEmpty && caseNo == existingCase;
    final sameCourt = court.isNotEmpty && court == existingCourt;
    final sameStation = thana.isNotEmpty && thana == existingThana;
    if (!(sameCase && sameCourt ||
        sameCrime && (sameStation || sameCourt || sameCase)))
      return 0;
    return (sameCrime ? 4 : 0) +
        (sameCase ? 4 : 0) +
        (sameCourt ? 2 : 0) +
        (sameStation ? 3 : 0);
  }
}
