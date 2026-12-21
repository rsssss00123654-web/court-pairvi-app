import '../models/dak_record.dart';
import '../models/witness_event.dart';
import '../utils/legal_alias_parser.dart';
import 'witness_contact.dart';

/// A draft for one explicitly identified witness; never sends a message.
class DakWitnessContact {
  const DakWitnessContact._(this.name, this.phone, this.message);

  final String name;
  final String phone;
  final String message;

  static DakWitnessContact? fromRecord(DakRecord record) {
    if (record.category != DakCategory.witnessSummons) return null;
    final person = record.value('recipient_name').trim();
    // One stored phone cannot safely be assigned to one of several people.
    if (person.isEmpty ||
        RegExp(
          r'[\r\n;।]|\s(?:और|एवं|तथा|and)\s',
          caseSensitive: false,
        ).hasMatch(person))
      return null;
    final noPno = LegalAliasParser.withoutPno(person);
    final name = LegalAliasParser.parse(noPno)?.name ?? noPno;
    if (name.isEmpty ||
        name.length > 120 ||
        !RegExp(r'^[A-Za-z\u0900-\u0963\u0970-\u097f .]+$')
            .hasMatch(LegalAliasParser.nameForValidation(name)) ||
        RegExp(
          r'\b(?:phone|mobile)\b|मोबाइल|पुत्र|निवासी|थाना|जनपद',
          caseSensitive: false,
        ).hasMatch(name))
      return null;
    final phone = WitnessContact.mobile(record.value('witness_phone'));
    final court = record.value('court_name').trim();
    // Use the hearing field, not the generic receipt/reminder due date.
    final date = record.value('next_date').trim();
    if (phone == null || court.isEmpty || !WitnessEvent.validDate(date)) {
      return null;
    }
    final caseNo = record.value('case_no').trim();
    final crime = record.value('crime_no').trim();
    final sections = record.value('sections').trim();
    final hearing = date.split('-').reversed.join('/');
    final details = [
      'न्यायालय $court',
      if (caseNo.isNotEmpty) 'मुकदमा संख्या $caseNo',
      if (crime.isNotEmpty) 'अपराध संख्या $crime',
      if (sections.isNotEmpty) 'धारा $sections',
    ].join(', ');
    return DakWitnessContact._(
      name,
      phone,
      'नमस्कार $name जी, $details। कृपया माननीय न्यायालय में $hearing को उपस्थित होकर साक्ष्य अंकित कराएं।',
    );
  }

  Uri? draftUri({required bool whatsapp}) => whatsapp
      ? WitnessContact.whatsapp(phone, message)
      : WitnessContact.sms(phone, message);
}
