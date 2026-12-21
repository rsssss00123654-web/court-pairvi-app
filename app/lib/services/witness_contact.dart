import '../models/case_register_tools.dart';
import '../utils/smart_parser_core.dart';

/// Prepare one reviewed recipient at a time. No implicit send or truncation.
class WitnessContact {
  static String? mobile(String raw) {
    var value = SmartParserCore.digits(raw).trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (value.startsWith('+91')) value = value.substring(3);
    else if (value.length == 12 && value.startsWith('91')) value = value.substring(2);
    else if (value.length == 11 && value.startsWith('0')) value = value.substring(1);
    return RegExp(r'^[6-9]\d{9}$').hasMatch(value) ? value : null;
  }

  static bool validHearing(String date,String status) =>
      CaseRegisterTools.validDate(date) && CaseRegisterTools.needsHearingReview(status);

  static String message({required String name,required String court,
      required String crime, required String sections,required String date}) =>
      'नमस्कार $name जी, न्यायालय $court, अपराध संख्या $crime, धारा $sections। '
      'अग्रिम तिथि $date को कृपया माननीय न्यायालय में उपस्थित होकर साक्ष्य अंकित कराएं।';

  static Uri? whatsapp(String raw,String text) {
    final number = mobile(raw);
    return number == null ? null : Uri.https('wa.me','/91$number',{'text':text});
  }

  static Uri? sms(String raw,String text) {
    final number = mobile(raw);
    return number == null ? null : Uri.parse('sms:+91$number?body=${Uri.encodeComponent(text)}');
  }
}
