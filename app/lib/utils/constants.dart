import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class AppConstants {
  static const Color primaryColor = Color(0xFF102A43);
  static const Color accentColor = Color(0xFF2563EB);
  static const Color bgColor = Color(0xFFF1F5F9);

  static const List<String> courts = [
    'DJ / Sessions',
    'ASJ / ADJ',
    'CJM',
    'ACJM',
    'CJ-SD',
    'CJ-JD / JM',
    'FTC',
    'POCSO',
    'SC/ST',
    'NDPS / Special Judge',
    'Gangster Court',
    'MP/MLA Court',
    'JJB (किशोर न्याय बोर्ड)',
    'अन्य (मैन्युअल लिखें)',
  ];

  static const List<String> stages = [
    'हाज़िरी', 'आरोप', 'साक्ष्य', 'बहस', 'निर्णय',
  ];

  static const List<String> fileCategories = [
    'Operation Conviction', 'Waiting OC', 'Action Plan', 'Monitoring Cell', 'CCTNS-100', 'चुनाव से संबंधित', 'ददन / विशेष', 'General',
  ];

  static const List<String> caseSummonStatuses = [
    'Not Issued', 'Issued', 'P.O. on Leave', 'VC Issued', 'बनने के लिए शेष', 'निपटान सूची', 'Completed',
  ];

  static const List<String> custodyOptions = [
    'ज़मानत पर', 'जेल में', 'फरार / वांछित', 'हाज़िरी माफ़ी',
  ];

  static const List<String> disposalOptions = [
    'लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण',
  ];

  static const List<String> suchnaTypes = [
    'चुनाव संबंधित',
    'गौवध अधिनियम',
    'महिला / POCSO अपराध',
    'SC/ST अधिनियम',
    'NDPS / मादक पदार्थ',
    'गैंगस्टर / शस्त्र अधिनियम',
    'Operation Conviction',
    'Action Plan',
    'वरिष्ठ अधिकारी विशेष सूचना',
  ];

  static const List<String> examStatuses = ['अपरीक्षित', 'जिरह जारी', 'परीक्षित'];

  static const List<String> summonStatuses = [
    'लंबित', 'समन जारी', 'तामील', 'BW जारी', 'NBW जारी', 'गवाही पूर्ण',
  ];

  static String toYmd(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

  static String formatDisplayDate(String ymd) {
    try {
      final parsed = DateFormat('yyyy-MM-dd').parseStrict(ymd);
      return DateFormat('dd-MM-yyyy').format(parsed);
    } catch (_) {
      return ymd;
    }
  }

  static String todayYmd() => toYmd(DateTime.now());
  static String addDaysYmd(int days) => toYmd(DateTime.now().add(Duration(days: days)));
}
