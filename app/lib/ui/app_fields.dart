import '../models/dak_record.dart';

/// Field IDs and stored values are not translated or changed by a UI label.
/// The AI form allowlist and database validators remain the enforcement layer.
enum AppFieldType { text, date, choice, number, phone }

class AppFieldSpec {
  const AppFieldSpec(this.id, this.label, this.type, {this.help});
  final String id, label;
  final AppFieldType type;
  final String? help;
}

class AppFieldRegistry {
  static const all = <AppFieldSpec>[
    AppFieldSpec('case_no', 'मुकदमा संख्या', AppFieldType.text),
    AppFieldSpec('crime_no', 'अपराध संख्या (FIR)', AppFieldType.text),
    AppFieldSpec('year', 'अपराध वर्ष', AppFieldType.number),
    AppFieldSpec('cnr', 'CNR नंबर', AppFieldType.text),
    AppFieldSpec('thana', 'थाना', AppFieldType.text),
    AppFieldSpec('sections', 'अधिनियम और धाराएँ', AppFieldType.text),
    AppFieldSpec('parties', 'पक्षकार', AppFieldType.text),
    AppFieldSpec('court', 'न्यायालय', AppFieldType.choice),
    AppFieldSpec(
      'next_date',
      'अगली पेशी की तारीख',
      AppFieldType.date,
      help: 'अगली तय पेशी; पिछली सुनवाई की तारीख नहीं',
    ),
    AppFieldSpec('officer', 'अभियोजन अधिकारी / पैरोकार', AppFieldType.text),
    AppFieldSpec(
      'chargesheet_date',
      'आरोपपत्र भेजने की तारीख',
      AppFieldType.date,
    ),
    AppFieldSpec('cognizance_date', 'संज्ञान की तारीख', AppFieldType.date),
    AppFieldSpec('charge_date', 'आरोप तय होने की तारीख', AppFieldType.date),
    AppFieldSpec('stage', 'कार्यवाही की स्थिति', AppFieldType.choice),
    AppFieldSpec('file_category', 'फ़ाइल की श्रेणी', AppFieldType.choice),
    AppFieldSpec('chief_exam', 'मुख्य परीक्षा', AppFieldType.text),
    AppFieldSpec('cross_exam', 'जिरह', AppFieldType.text),
    AppFieldSpec('re_exam', 'पुनः परीक्षा', AppFieldType.text),
    AppFieldSpec('remaining_witnesses', 'बाकी साक्षी', AppFieldType.text),
    AppFieldSpec('next_action', 'अगली कार्यवाही', AppFieldType.text),
    AppFieldSpec('remarks', 'पैरवी की टिप्पणी', AppFieldType.text),
    AppFieldSpec('disposal_note', 'निस्तारण का विवरण', AppFieldType.text),
    AppFieldSpec(
      'summon_status',
      'मुकदमे के समन की स्थिति',
      AppFieldType.choice,
    ),
    AppFieldSpec('custody_status', 'अभियुक्त की स्थिति', AppFieldType.choice),
    AppFieldSpec(
      'disposal_status',
      'मुकदमे के निस्तारण की स्थिति',
      AppFieldType.choice,
    ),
    AppFieldSpec(
      'pending_since_date',
      'मुकदमा कब से लंबित है',
      AppFieldType.date,
    ),
    AppFieldSpec('hearing_date', 'कार्यवाही की तारीख', AppFieldType.date),
    AppFieldSpec('order_note', 'कार्यवाही का विवरण', AppFieldType.text),
    AppFieldSpec('task_title', 'क्या काम करना है', AppFieldType.text),
    AppFieldSpec('task_priority', 'काम की प्राथमिकता', AppFieldType.choice),
    AppFieldSpec('task_due_date', 'काम पूरा करने की तारीख', AppFieldType.date),
    AppFieldSpec(
      'event_date',
      'साक्षी की कार्यवाही की तारीख',
      AppFieldType.date,
    ),
    AppFieldSpec(
      'event_status',
      'साक्षी की कार्यवाही की स्थिति',
      AppFieldType.choice,
    ),
    AppFieldSpec('event_reason', 'कारण / टिप्पणी', AppFieldType.text),
    AppFieldSpec('event_witness_name', 'संबंधित साक्षी', AppFieldType.text),
    AppFieldSpec(
      'event_kind',
      'साक्षी की कार्यवाही का प्रकार',
      AppFieldType.choice,
    ),
    AppFieldSpec('name', 'नाम', AppFieldType.text),
    AppFieldSpec('relative_name', 'पिता / संबंधी का नाम', AppFieldType.text),
    AppFieldSpec('relationship', 'संबंध', AppFieldType.choice),
    AppFieldSpec('residence', 'पूरा पता', AppFieldType.text),
    AppFieldSpec('person_police_station', 'व्यक्ति का थाना', AppFieldType.text),
    AppFieldSpec('person_district', 'व्यक्ति का जनपद', AppFieldType.text),
    AppFieldSpec('phone', 'मोबाइल नंबर', AppFieldType.phone),
    AppFieldSpec('pno', 'पुलिस PNO', AppFieldType.text),
    AppFieldSpec('role', 'साक्षी का क्रम / भूमिका', AppFieldType.text),
    // DAK-specific keys remain separate from case/person fields. Existing
    // shared IDs retain their original display labels and storage semantics.
    AppFieldSpec('dak_category', 'डाक श्रेणी', AppFieldType.choice),
    AppFieldSpec('applicant_name', 'आवेदक का नाम', AppFieldType.text),
    AppFieldSpec('court_name', 'न्यायालय का नाम', AppFieldType.text),
    AppFieldSpec('appeal_no', 'अपील नंबर', AppFieldType.text),
    AppFieldSpec('opponent_name', 'विपक्षी का नाम', AppFieldType.text),
    AppFieldSpec('opponent_address', 'विपक्षी का पता', AppFieldType.text),
    AppFieldSpec(
      'recipient_name',
      'प्राप्तकर्ता / साक्षी का नाम',
      AppFieldType.text,
    ),
    AppFieldSpec('witness_phone', 'मोबाइल नंबर', AppFieldType.phone),
    AppFieldSpec('father_name', 'पिता का नाम', AppFieldType.text),
    AppFieldSpec('address', 'पता', AppFieldType.text),
    AppFieldSpec('accused_name', 'अभियुक्त का नाम', AppFieldType.text),
    AppFieldSpec('surety_name', 'जमानतदार का नाम', AppFieldType.text),
    AppFieldSpec('vehicle_no', 'वाहन संख्या', AppFieldType.text),
    AppFieldSpec('subject', 'विषय', AppFieldType.text),
    AppFieldSpec('document_details', 'पत्र का अन्य विवरण', AppFieldType.text),
  ];

  static AppFieldSpec? byId(String id) {
    for (final field in all) {
      if (field.id == id) return field;
    }
    return null;
  }

  static String label(String id) => byId(id)?.label ?? id;

  static String optionLabel(String id, String value) => switch (id) {
    'dak_category' =>
      DakCategory.values
              .where((category) => category.name == value)
              .firstOrNull
              ?.label ??
          value,
    'stage' =>
      const {
            'हाज़िरी': 'हाजिरी',
            'आरोप': 'आरोप निर्धारण',
            'साक्ष्य': 'साक्ष्य / गवाही',
            'बहस': 'बहस',
            'निर्णय': 'निर्णय',
          }[value] ??
          value,
    'task_priority' =>
      const {
            'high': 'जरूरी',
            'normal': 'सामान्य',
            'low': 'कम प्राथमिकता',
          }[value] ??
          value,
    'summon_status' =>
      const {
            'Not Issued': 'समन जारी नहीं हुआ',
            'Issued': 'समन जारी हुआ',
            'P.O. on Leave': 'पीठासीन अधिकारी अवकाश पर',
            'VC Issued': 'VC जारी',
            'Completed': 'कार्यवाही पूरी',
          }[value] ??
          value,
    'file_category' =>
      const {
            'General': 'सामान्य',
            'Waiting OC': 'ऑपरेशन कन्विक्शन में प्रतीक्षारत',
            'Operation Conviction': 'ऑपरेशन कन्विक्शन',
            'Action Plan': 'कार्ययोजना',
            'Monitoring Cell': 'मॉनिटरिंग सेल',
            'CCTNS-100': 'CCTNS-100',
          }[value] ??
          value,
    _ => value,
  };
}
