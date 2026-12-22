import 'legal_alias_parser.dart';
import 'smart_parser_core.dart';

/// Identity text in Dak is intentionally verbatim. This helper only projects
/// explicit compatible legacy parts; it never infers a person's relationship.
class DakPersonIdentity {
  static const maxLength = 12000;
  static const maxPeople = 100;
  static const _unknown = {'-', '—', 'null', 'unknown', 'n/a', 'अज्ञात'};
  static final _numbered = RegExp(r'^\s*([0-9०-९]+)[.)]\s*(.+)$');
  static final _relative = RegExp(
    r'(^|\s)(?:पुत्री?|पिता|पति|पत्नी|माता|संबंधित व्यक्ति|[swd]/o)(?=\s|[:：])',
    caseSensitive: false,
  );
  static final _address = RegExp(
    r'(^|\s)(?:निवासी|पता|r/o|थाना|जनपद|district|p/s)(?=\s|[:：])',
    caseSensitive: false,
  );
  static final _identityRoles = RegExp(
    r'^(?:\s*\d+[.)]\s*)?(?:आवेदक|प्रार्थी|जमानतदार|विपक्षी|साक्षी|अभियुक्त)\s*[:：]',
  );
  static final _space = RegExp(r'[\s,;:：।.]+');
  static final _stripRank = RegExp(r'^(?:श्रीमान|श्री|श्रीमती|सुश्री)\s+');

  static String clean(String value) {
    final result = value.trim();
    return _unknown.contains(result.toLowerCase()) ? '' : result;
  }

  static String _key(String value) =>
      SmartParserCore.digits(value.trim().toLowerCase())
          .replaceAll(_space, ' ')
          .trim();

  static bool containsPart(String combined, String component) {
    final part = _key(component);
    return part.isNotEmpty && (' ${_key(combined)} ').contains(' $part ');
  }

  static bool hasRelative(String value) => _relative.hasMatch(value);
  static bool hasAddress(String value) => _address.hasMatch(value);

  static String single(
    String person, {
    String relative = '',
    String address = '',
  }) {
    final name = clean(person),
        relation = clean(relative),
        location = clean(address);
    return [
      if (name.isNotEmpty) name,
      if (relation.isNotEmpty &&
          !containsPart(name, relation) &&
          !hasRelative(name))
        hasRelative(relation) ? relation : 'पिता $relation',
      if (location.isNotEmpty &&
          !containsPart(name, location) &&
          !hasAddress(name))
        hasAddress(location) ? location : 'निवासी $location',
    ].join(' ');
  }

  static Map<String, String>? _numberedRows(List<String> lines) {
    final rows = <String, String>{};
    for (final line in lines) {
      final match = _numbered.firstMatch(line);
      if (match == null) return null;
      final index = SmartParserCore.digits(match[1]!);
      if (rows.containsKey(index)) return null;
      rows[index] = match[2]!;
    }
    return rows;
  }

  static bool coversLegacyComponent(String combined, String component) {
    if (containsPart(combined, component)) return true;
    final rows = _numberedRows(combined.split(RegExp(r'\r?\n')));
    final legacy = _numberedRows(component.split(RegExp(r'\r?\n')));
    return rows != null &&
        legacy != null &&
        legacy.entries.every(
          (part) =>
              rows.containsKey(part.key) &&
              containsPart(rows[part.key]!, part.value),
        );
  }

  /// Multiple people are combined only with explicit matching row numbers.
  /// A single unlabelled relative/address must never be applied to every row.
  static String combine(
    String person, {
    String relative = '',
    String address = '',
  }) {
    final identity = clean(person);
    final rows = identity
        .split(RegExp(r'\r?\n'))
        .where((s) => s.trim().isNotEmpty)
        .toList();
    if (rows.length <= 1) {
      if (identity.contains(',') &&
          !hasRelative(identity) &&
          !hasAddress(identity)) {
        return identity; // comma-separated names have no safe component pairing
      }
      if (_numbered.hasMatch(identity) &&
          (relative.contains('\n') || address.contains('\n'))) {
        return identity;
      }
      return single(identity, relative: relative, address: address);
    }
    final names = _numberedRows(rows);
    if (names == null) return identity;
    Map<String, String>? aligned(String component) {
      final lines = clean(component).split(RegExp(r'\r?\n'));
      final parsed = _numberedRows(lines);
      if (parsed == null || !parsed.keys.every(names.containsKey)) return null;
      return parsed;
    }

    final relatives = aligned(relative), addresses = aligned(address);
    return [
      for (final line in rows)
        for (final match in [_numbered.firstMatch(line)!])
          '${match[1]}. ${single(match[2]!, relative: relatives?[SmartParserCore.digits(match[1]!)] ?? '', address: addresses?[SmartParserCore.digits(match[1]!)] ?? '')}',
    ].join('\n');
  }

  static String? _singleName(String value) {
    final raw = clean(value);
    if (raw.isEmpty ||
        raw.contains('\n') ||
        _numbered.hasMatch(raw) ||
        _identityRoles.hasMatch(raw))
      return null;
    final parsed = LegalAliasParser.parse(raw);
    if (parsed != null) return _key(parsed.name.replaceFirst(_stripRank, ''));
    if (hasRelative(raw) || hasAddress(raw)) return null;
    return _key(raw.replaceFirst(_stripRank, ''));
  }

  /// A complete reading can corroborate a bare name only when both refer to
  /// the exact same, single named person. Neither a second fuller reading
  /// (including a residence abbreviation) nor a list is a bare name.
  static bool isBareNameOf(String bare, String complete) {
    if (hasRelative(bare) ||
        hasAddress(bare) ||
        LegalAliasParser.parse(bare) != null ||
        LegalAliasParser.parse(complete) == null) {
      return false;
    }
    final name = _singleName(bare);
    return name != null && name == _singleName(complete);
  }

  /// A name-only export never passes through unknown address/phone text.
  /// If a row cannot be narrowed to a name, omit that row rather than disclose
  /// its stored combined identity under a previously selected name column.
  static String namesOnly(String value) {
    final result = <String>[];
    final lines = clean(value)
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final rows = lines.length > 1 && _numberedRows(lines) == null
        ? lines.take(1)
        : lines;
    for (final raw in rows) {
      final numbered = _numbered.firstMatch(raw);
      var line = LegalAliasParser.withoutPno((numbered?[2] ?? raw).replaceFirst(_identityRoles, '').trim());
      final parsed = LegalAliasParser.parse(line);
      if (parsed != null) {
        line = parsed.name;
      } else {
        // The combined suffix can be invalid even when the leading name is
        // explicit: a relative may have a name containing “पिता”, for
        // example. For name-only output, discard the entire suffix at the
        // first known identity delimiter rather than interpreting any of it.
        var boundary = line.length;
        for (final marker in [_relative, _address]) {
          final start = marker.firstMatch(line)?.start;
          if (start != null && start < boundary) boundary = start;
        }
        if (boundary < line.length) {
          line = line
              .substring(0, boundary)
              .trimRight()
              .replaceFirst(RegExp(r'[,;:：।]+$'), '')
              .trimRight();
        }
      }
      if (line.isEmpty ||
          line.length > 120 ||
          hasRelative(line) ||
          hasAddress(line) ||
          RegExp(
            r'मोबाइल|फोन|phone|mobile|पिन\s*कोड|पुलिस|पोस्ट|ग्राम|गाँव|गांव|मोहल्ला|वार्ड|जिला|गली',
            caseSensitive: false,
          ).hasMatch(line) ||
          !RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$')
              .hasMatch(LegalAliasParser.nameForValidation(line)))
        continue;
      result.add(numbered == null ? line : '${numbered[1]}. $line');
    }
    return result.join('\n');
  }

  static String? witnessPhone(String value) {
    var digits = SmartParserCore.digits(value)
        .trim()
        .replaceAll(RegExp(r'[\s()-]'), '');
    if (digits.startsWith('+91')) {
      digits = digits.substring(3);
    } else if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    return RegExp(r'^[6-9][0-9]{9}$').hasMatch(digits) ? digits : null;
  }
}
