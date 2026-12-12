/// Local, fail-closed parser for a single user-opened eCourts result.
/// No network, OCR, AI, or database writes are performed here.
class CnrCaseImport {
  CnrCaseImport._(this.fields, this.accused, this.stage);
  final Map<String, String> fields;
  final List<String> accused;
  final String stage;

  static String? normalizeCnr(String value) {
    final normalized = value.trim().toUpperCase();
    return RegExp(r'^[A-Z0-9]{16}$').hasMatch(normalized) ? normalized : null;
  }

  static bool officialUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && uri.scheme == 'https' &&
        uri.host == 'services.ecourts.gov.in' &&
        uri.userInfo.isEmpty && uri.port == 443;
  }

  /// An existing or manually edited date is never selected by default.
  static bool selectDateByDefault({
    required DateTime? current,
    required bool existingOrRestored,
    required bool manuallyEdited,
  }) => current == null && !existingOrRestored && !manuallyEdited;

  static DateTime? parseDate(String input) {
    final value = input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final numeric = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(value);
    final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    final english = RegExp(r'^(\d{1,2})(?:st|nd|rd|th)? ([a-z]+) (\d{4})$').firstMatch(value);
    const months = ['january', 'february', 'march', 'april', 'may', 'june',
      'july', 'august', 'september', 'october', 'november', 'december'];
    int? day, month, year;
    if (numeric != null) {
      day = int.parse(numeric[1]!);
      month = int.parse(numeric[2]!);
      year = int.parse(numeric[3]!);
    } else if (iso != null) {
      year = int.parse(iso[1]!);
      month = int.parse(iso[2]!);
      day = int.parse(iso[3]!);
    } else if (english != null) {
      day = int.parse(english[1]!);
      month = months.indexOf(english[2]!) + 1;
      year = int.parse(english[3]!);
    }
    if (year == null || month == null || day == null ||
        year < 1900 || year > 2100 || month < 1 || month > 12 ||
        day < 1 || day > 31) {
      return null;
    }
    final date = DateTime(year, month, day);
    return date.year == year && date.month == month && date.day == day ? date : null;
  }

  static String _ymd(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String _clean(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _key(String value) => _clean(value).toLowerCase();

  static bool _usable(String value, {int max = 300}) =>
      value.isNotEmpty && value.length <= max &&
      !const {'null', 'nil', 'n/a', 'na', 'not available', '-', '--'}.contains(_key(value));

  static const _headings = {
    'case details', 'case status', 'petitioner and advocate',
    'respondent and advocate', 'acts', 'fir details', 'case history',
    'orders', 'order(s)', 'judgment', 'judgements', 'transfer details',
    'case transfer details', 'interim orders', 'final orders',
    'case transfer', 'process details', 'ia details',
  };

  /// The browser supplies visible text only, with table cells separated by tabs
  /// and rows by newlines. Sections prevent FIR/registration/history mix-ups.
  static CnrCaseImport parse(String text, String requestedCnr) {
    final expected = normalizeCnr(requestedCnr);
    if (expected == null || text.length > 250000) {
      throw const FormatException('अमान्य CNR या बहुत बड़ा परिणाम।');
    }
    final tokens = text.split(RegExp(r'[\t\r\n]+'))
        .map(_clean).where((s) => s.isNotEmpty).toList();
    final sections = <String, List<String>>{};
    List<String>? current;
    for (final token in tokens) {
      final key = _key(token);
      if (_headings.contains(key)) {
        if (sections.containsKey(key)) {
          throw const FormatException('एक से अधिक परिणाम या अस्पष्ट अनुभाग।');
        }
        current = sections[key] = <String>[];
      } else {
        current?.add(token);
      }
    }
    final details = sections['case details'];
    final status = sections['case status'];
    if (details == null || status == null) {
      throw const FormatException('पहले eCourts पर अंग्रेज़ी में पूरा केस परिणाम खोलें।');
    }

    String field(List<String>? section, String label) {
      if (section == null) return '';
      final values = <String>{};
      for (var i = 0; i < section.length - 1; i++) {
        var end = i;
        if (_key(section[i]) != label) {
          if (i + 2 >= section.length ||
              _key('${section[i]} ${section[i + 1]}') != label) {
            continue;
          }
          end++;
        }
        final value = section[end + 1];
        if (_usable(value)) values.add(value);
      }
      return values.length == 1 ? values.single : '';
    }

    final cnrText = field(details, 'cnr number');
    final found = RegExp(r'^[A-Za-z0-9]{16}\b').firstMatch(cnrText)?.group(0);
    if (found == null || normalizeCnr(found) != expected) {
      throw const FormatException('खोले गए केस का CNR दर्ज CNR से मेल नहीं खाता।');
    }
    final registration = field(details, 'registration number');
    if (!RegExp(r'^\d{1,12}/\d{4}$').hasMatch(registration)) {
      throw const FormatException('पंजीकरण संख्या स्पष्ट नहीं है।');
    }

    final fields = <String, String>{'cnr': expected, 'case_no': registration};
    void put(String key, String value, {int max = 300}) {
      if (_usable(value, max: max)) fields[key] = value;
    }

    // Registration is a source fact, not proof of the date of cognizance.
    // Keep it separate from filing, hearing and history dates. The form
    // offers an explicitly labelled, user-confirmed mapping.
    final registrationDate = parseDate(field(details, 'registration date'));
    if (registrationDate != null) {
      put('registration_date', _ymd(registrationDate));
    }

    final fir = sections['fir details'];
    final crime = field(fir, 'fir number');
    final year = field(fir, 'year');
    if (RegExp(r'^\d{1,12}$').hasMatch(crime)) put('crime_no', crime);
    if (RegExp(r'^(19|20)\d{2}$').hasMatch(year)) put('year', year);
    put('thana', field(fir, 'police station'), max: 120);

    final court = field(status, 'court number and judge');
    final cjm = RegExp(r'^(\d+)\s*-\s*chief judicial magistrate$', caseSensitive: false).firstMatch(court);
    put('court', cjm == null ? court : 'CJM-${cjm[1]}', max: 120);

    final date = parseDate(field(status, 'next hearing date'));
    if (date != null) {
      put('next_date', _ymd(date));
    }

    final acts = sections['acts'] ?? const <String>[];
    final actHeader = acts.indexWhere((s) => _key(s) == 'under act(s)');
    final sectionHeader = acts.indexWhere((s) => _key(s) == 'under section(s)');
    if (actHeader >= 0 && sectionHeader == actHeader + 1) {
      final rows = acts.skip(sectionHeader + 1).toList();
      final pairs = <String>[];
      if (rows.isNotEmpty && rows.length.isEven && rows.length <= 40) {
        for (var i = 0; i < rows.length; i += 2) {
          final act = rows[i], numbers = rows[i + 1];
          if (!_usable(act, max: 150) || !_usable(numbers, max: 150) ||
              !RegExp(r'\d').hasMatch(numbers)) {
            pairs.clear();
            break;
          }
          final label = _key(act) == 'indian penal code' ? 'IPC' : act;
          pairs.add('${label} ${numbers}');
        }
      }
      if (pairs.isNotEmpty) put('sections', pairs.join('; '), max: 1000);
    }

    List<String> names(String section) {
      final result = <String>[];
      for (final token in sections[section] ?? const <String>[]) {
        final name = RegExp(r'^\d+\s*[.)]\s*(.+)$').firstMatch(token)?.group(1)?.trim();
        if (name != null && _usable(name, max: 200) &&
            !_key(name).startsWith('advocate')) {
          // Do not guess translations, identities, addresses or custody.
          final clean = name.split(RegExp(r'\s+Advocate\s*[-:]', caseSensitive: false)).first.trim();
          if (_usable(clean, max: 200)) result.add(clean);
        }
      }
      return result.length <= 100 ? result : <String>[];
    }

    final petitioners = names('petitioner and advocate');
    final respondents = names('respondent and advocate');
    if (petitioners.isNotEmpty && respondents.isNotEmpty) {
      put('parties', '${petitioners.join(', ')} बनाम ${respondents.join(', ')}', max: 1500);
    }
    final caseType = _key(field(details, 'case type'));
    final criminal = RegExp(r'\bcriminal\b').hasMatch(caseType);
    return CnrCaseImport._(Map.unmodifiable(fields),
        List.unmodifiable(criminal ? respondents : <String>[]),
        field(status, 'case stage'));
  }
}
