import 'smart_parser_core.dart';

/// Explicit legal aliases supplied by the owner. Person-local metadata must
/// never be promoted to case-level police station/district automatically.
class LegalPersonIdentity {
  final String name;
  final String? relationship, relativeName, residence, policeStation, district;
  const LegalPersonIdentity({
    required this.name,
    this.relationship,
    this.relativeName,
    this.residence,
    this.policeStation,
    this.district,
  });

  String get reviewText => [
    if (relationship != null) 'संबंध: $relationship',
    if (relativeName != null) 'संबंधित व्यक्ति: $relativeName',
    if (residence != null) 'निवास: $residence',
    if (policeStation != null) 'थाना: $policeStation',
    if (district != null) 'जनपद: $district',
  ].join('\n');
}

class LegalAliasParser {
  // Only an explicitly labelled identifier; do not guess digits or use phones.
  static final pnoPattern = RegExp(
    r'(?:^|\s)(?:P\s*\.?\s*N\s*\.?\s*[O0]\.?|पी\s*एन\s*ओ)\s*[:：.\-–]?\s*([0-9०-९]{6,12})(?=\s|$|[,;])',
    caseSensitive: false,
  );
  static String? pno(String text) {
    final matches = pnoPattern.allMatches(text).toList();
    if (matches.length != 1) return null;
    return SmartParserCore.digits(matches.single.group(1)!);
  }

  static String withoutPno(String text) =>
      text.replaceAll(pnoPattern, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static String withPno(String name, String? number) =>
      number == null || number.trim().isEmpty ? name : '$name PNO ${number.trim()}';

  // These printed police-rank abbreviations use ०/0 as punctuation. Permit
  // that narrow leading form for validation, without accepting badge numbers
  // or arbitrary digits as a person's name. The actual text is unchanged.
  static final _policePrefix = RegExp(
    r'^(?:उ[०0.]\s*नि[०0.]|हे[०0.]\s*का[०0.]|का[०0.]|नि[०0.])(?=\s)',
  );
  static String nameForValidation(String value) => value.replaceFirstMapped(
    _policePrefix,
    (match) => match.group(0)!.replaceAll(RegExp(r'[०0]'), '.'),
  );

  static final _markers = RegExp(
    r'(?:^|\s)(पुत्री|पुत्र|पत्नी|पिता|पति|माता|संबंधित व्यक्ति|निवासी|नि[०0.]|थाना|जनपद|district|[swd]\/o|r\/o|p\/s|ps)(?=\s|[:：])',
    caseSensitive: false,
  );

  /// Delimit a multi-part residence in the combined editable identity.
  /// Markers inside these brackets belong to the quoted address, not the
  /// outer person's independently labelled police station or district.
  static String formatResidence(String value) =>
      _markers.hasMatch(value) || value.contains('स्थायी पता:') || value.length > 350
          ? '【$value】' : value;

  static String _clean(String text) =>
      text.trim().replaceFirst(RegExp(r'^[:：]\s*'), '').trim();

  static bool _name(String value) =>
      value.isNotEmpty &&
      value.length <= 120 &&
      RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097F .]+$')
          .hasMatch(nameForValidation(value)) &&
      !RegExp(
        r'(?:पुत्र|पुत्री|पत्नी|निवासी|पता|मोबाइल|थाना|जनपद|विवेचक|धारा|दिनांक)',
      ).hasMatch(value);

  static String? districtName(String text) {
    final value = text.trim();
    if (value.toUpperCase() == 'BBK' || value == 'बाराबंकी') return 'बाराबंकी';
    return null;
  }

  static LegalPersonIdentity? parse(String text) {
    final input = text.trim();
    if (input.length > 3000 ||
        input.length > 500 && !RegExp(r'निवासी\s+【[^】]+】').hasMatch(input) ||
        input.contains('\n') ||
        input.contains('|') ||
        input.contains('\t'))
      return null;
    final prefixEnd = _policePrefix.firstMatch(input)?.end ?? 0;
    final addressSpans = RegExp(r'(?:^|\s)(?:निवासी|नि[०0.]|r/o)\s+【[^】]*】',
      caseSensitive: false).allMatches(input).toList();
    final matches = _markers
        .allMatches(input)
        .where((match) => match.start >= prefixEnd &&
            !addressSpans.any((span) => match.start > span.start && match.start < span.end))
        .toList();
    if (matches.isEmpty) return null;
    final name = input.substring(0, matches.first.start).trim();
    if (!_name(name)) return null;
    String? relationship, relativeName, residence, station, district;
    for (var i = 0; i < matches.length; i++) {
      final marker = matches[i].group(1)!.toLowerCase();
      var value = _clean(
        input.substring(
          matches[i].end,
          i + 1 < matches.length ? matches[i + 1].start : input.length,
        ),
      );
      if (value.isEmpty) return null;
      if (const [
        'पुत्र',
        'पुत्री',
        'पत्नी',
        'पिता',
        'पति',
        'माता',
        'संबंधित व्यक्ति',
        's/o',
        'w/o',
        'd/o',
      ].contains(marker)) {
        if (relationship != null || !_name(value)) return null;
        relationship = marker == 'संबंधित व्यक्ति'
            ? ''
            : const {'s/o': 'पुत्र', 'w/o': 'पत्नी', 'd/o': 'पुत्री'}[marker] ??
                  marker;
        relativeName = value;
      } else if (marker == 'जनपद' || marker == 'district') {
        if (district != null) return null;
        district = districtName(value) ?? value;
      } else {
        // A standalone, explicitly supplied district alias is allowed as a
        // suffix only after a station/address marker, never inside a name.
        if (i == matches.length - 1) {
          final suffix = RegExp(
            r'\s+(BBK|बाराबंकी)$',
            caseSensitive: false,
          ).firstMatch(value);
          if (suffix != null) {
            if (district != null) return null;
            district = districtName(suffix.group(1)!);
            value = value.substring(0, suffix.start).trim();
            if (value.isEmpty) return null;
          }
        }
        if (marker == 'थाना' || marker == 'ps' || marker == 'p/s') {
          if (station != null) return null;
          station = value;
        } else {
          if (residence != null) return null;
          residence = value.startsWith('【') && value.endsWith('】')
              ? value.substring(1, value.length - 1).trim() : value;
        }
      }
    }
    return LegalPersonIdentity(
      name: name,
      relationship: relationship,
      relativeName: relativeName,
      residence: residence,
      policeStation: station,
      district: district,
    );
  }
}
