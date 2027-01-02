import '../models/dak_record.dart';
import 'dak_person_identity.dart';

/// Local, deterministic GD wording. The approved information is the source of
/// truth; generating a new draft never reads notes, linked cases or AI state.
class GdTextBuilder {
  static const maxInformationChars = DakRecord.maxInformationLength;
  static const maxBodyChars = 200000;
  static const maxItems = 100;

  /// Keep canonical information byte-for-byte at the Dart string level,
  /// including punctuation, spacing and newlines entered by the operator.
  static String information(DakRecord record) {
    final information = record.informationText;
    if (information.length > maxInformationChars) {
      throw const FormatException('डाक की सूचना 20,000 अक्षरों तक रखें।');
    }
    return information.trim().isNotEmpty ? information : fromFields(record);
  }

  /// An editable fallback using only explicitly filled category fields. A
  /// category-only sentence remains useful when source details are absent.
  static String fromFields(DakRecord record) {
    String value(String key) {
      if (!record.activeFieldKeys.contains(key)) return '';
      final raw = record.value(key);
      if (raw.length > DakRecord.fieldValueLimit(key)) {
        throw const FormatException(
          'डाक के किसी फील्ड की जानकारी बहुत लंबी है।',
        );
      }
      return raw.trim();
    }

    final parts = <String>[];
    String identity(String key) {
      // Validate the stored fields before projecting them. A role's combined
      // text is never assembled from a different person's legacy columns.
      value(key);
      for (final component in ['father_name', 'address', 'opponent_address']) {
        value(component);
      }
      return record.personIdentityKeys.contains(key)
          ? record.personIdentity(key)
          : value(key);
    }

    void add(String label, String key) {
      final text = value(key);
      if (text.isNotEmpty) parts.add('$label $text');
    }

    void addPerson(String label, String key) {
      final text = identity(key);
      if (text.isNotEmpty) parts.add('$label $text');
    }

    void addUnassigned(String label, String field) {
      final component = value(field);
      if (component.isEmpty) return;
      // Preserve explicit, unassigned legacy facts separately. Never append
      // a lone address to each of several people or infer a missing relation.
      if (record.personIdentityKeys.any(
        (key) =>
            DakPersonIdentity.coversLegacyComponent(identity(key), component),
      ))
        return;
      parts.add('$label $component');
    }

    void courtAndCase({bool caseNumber = false}) {
      add('न्यायालय', 'court_name');
      if (caseNumber) add('मुकदमा संख्या', 'case_no');
      add('अपराध संख्या', 'crime_no');
      add('धारा', 'sections');
    }

    switch (record.category) {
      case DakCategory.surrenderApplication:
        parts.add('प्रार्थना पत्र आत्मसमर्पण');
        courtAndCase();
        addPerson('आवेदक', 'applicant_name');
      case DakCategory.surrenderNotice:
        parts.add('सूचना आत्मसमर्पण');
        addPerson('अभियुक्त', 'accused_name');
        addPerson('जमानतदार', 'surety_name');
        courtAndCase();
        addPerson('आवेदक', 'applicant_name');
      case DakCategory.highCourt:
        parts.add('उच्च न्यायालय से संबंधित पत्र');
        add('न्यायालय', 'court_name');
        add('अपील संख्या', 'appeal_no');
        add('पक्षकार', 'parties');
        addPerson('विपक्षी', 'opponent_name');
      case DakCategory.mediation:
        parts.add('मध्यस्थता केन्द्र का नोटिस');
        add('न्यायालय', 'court_name');
        addPerson('संबंधित व्यक्ति', 'recipient_name');
        addUnassigned('पिता:', 'father_name');
        addUnassigned('पता', 'address');
      case DakCategory.suretyVerification:
        parts.add('जमानतदार सत्यापन');
        courtAndCase();
        addPerson('अभियुक्त', 'accused_name');
        addPerson('जमानतदार', 'surety_name');
        addUnassigned('पता', 'address');
      case DakCategory.witnessSummons:
        parts.add('साक्षी सम्मन');
        courtAndCase(caseNumber: true);
        addPerson('अभियुक्त', 'accused_name');
        addPerson('जमानतदार', 'surety_name');
        add('पक्षकार', 'parties');
        addPerson('साक्षी', 'recipient_name');
        addUnassigned('पिता:', 'father_name');
        addUnassigned('पता', 'address');
      case DakCategory.anticipatoryBail:
        parts.add('अग्रिम जमानत से संबंधित पत्र');
        courtAndCase();
        addPerson('आवेदक', 'applicant_name');
      case DakCategory.application1734:
        parts.add('धारा 173(4) प्रार्थना पत्र');
        add('न्यायालय', 'court_name');
        final claimant = identity('applicant_name');
        final opposition = identity('opponent_name');
        if (claimant.isNotEmpty && opposition.isNotEmpty) {
          parts.add('वादी $claimant बनाम $opposition');
        } else if (claimant.isNotEmpty) {
          parts.add('वादी $claimant');
        } else if (opposition.isNotEmpty) {
          parts.add('विपक्षी $opposition');
        }
        addUnassigned('आवेदक के पिता:', 'father_name');
        addUnassigned('आवेदक का पता:', 'address');
        addUnassigned('विपक्षीगण का पता:', 'opponent_address');
      case DakCategory.vehicleRelease:
        // The category alone cannot establish whether this is an application
        // or a court order. Exact document wording belongs in informationText.
        final vehicleType = DakRecord.musannaSubjectType(value('subject'));
        parts.add(
          DakRecord.vehicleTypes.contains(vehicleType)
              ? vehicleType!
              : 'वाहन रिलीज़',
        );
        courtAndCase(caseNumber: true);
        add('वाहन संख्या', 'vehicle_no');
        addPerson(
          vehicleType != DakRecord.vehicleApplicationType
              ? 'आवेदक/जमानतदार'
              : 'आवेदक',
          'applicant_name',
        );
        add('विवरण', 'document_details');
      case DakCategory.other:
        final otherType = DakRecord.musannaSubjectType(value('subject'));
        if (otherType != null) {
          parts.add(otherType);
        } else if (DakRecord.warrantGroup(value('subject')) != null) {
          parts.add(record.letterTypeLabel);
        } else {
          parts.add('अन्य डाक');
          add('विषय', 'subject');
        }
        courtAndCase(caseNumber: true);
        add('वाहन संख्या', 'vehicle_no');
        addPerson(
          otherType == DakRecord.vehicleOrderType ||
              otherType == DakRecord.vehicleUnspecifiedType
            ? 'आवेदक/जमानतदार' : 'आवेदक',
          'applicant_name',
        );
        add('पक्षकार', 'parties');
        addPerson('अभियुक्त', 'accused_name');
        addPerson(switch (DakRecord.letterSubjectType(value('subject'))) {
          DakRecord.plaintiffNoticeType => 'वादी',
          DakRecord.deathReportType ||
          DakRecord.progressType => 'संबंधित व्यक्ति',
          _ => 'प्राप्तकर्ता',
        }, 'recipient_name');
        addUnassigned('पता', 'address');
        add('विवरण', 'document_details');
    }

    // A generic work deadline is not a hearing date, including legacy records
    // whose category acquired an optional hearing-date field later.
    final date = value('next_date');
    if (record.activeFieldKeys.contains('next_date') &&
        DakRecord.validDate(date)) {
      parts.add(
        'तारीख पेशी ${date.substring(8, 10)}-${date.substring(5, 7)}-${date.substring(0, 4)}',
      );
    }
    final result = '${parts.join(', ')}।';
    if (result.length > maxInformationChars) {
      throw const FormatException('डाक की सूचना 20,000 अक्षरों तक रखें।');
    }
    return result;
  }

  /// Join immutable source snapshots without numbering, headers, trimming or
  /// rewriting their words. Empty strings contribute no paragraph.
  static String combine(Iterable<String> paragraphs) {
    final result = StringBuffer();
    var items = 0;
    var length = 0;
    var written = false;
    for (final paragraph in paragraphs) {
      if (++items > maxItems || paragraph.length > maxInformationChars) {
        throw const FormatException(
          'एक GD रिपोर्ट में अधिकतम 100 डाक चुनें और हर सूचना 20,000 अक्षरों तक रखें।',
        );
      }
      if (paragraph.isEmpty) continue;
      length += paragraph.length + (written ? 2 : 0);
      if (length > maxBodyChars) {
        throw const FormatException('GD रिपोर्ट 2,00,000 अक्षरों तक रखें।');
      }
      if (written) result.write('\n\n');
      result.write(paragraph);
      written = true;
    }
    return result.toString();
  }
}
