/// Shared human/AI vocabulary. Registration describes an action; it does not
/// grant permission or execute it. Screens keep their existing guards and Save.
class AppActionSpec {
  const AppActionSpec(
    this.id,
    this.label,
    this.description, {
    this.aliases = const [],
    this.aiActionName,
    this.confirmBeforeExecute = true,
  });
  final String id, label, description;
  final List<String> aliases;
  final String? aiActionName;
  final bool confirmBeforeExecute;
}

class AppActionRegistry {
  static const all = <AppActionSpec>[
    AppActionSpec('home.open', 'होम', 'आज का काम और जरूरी जानकारी'),
    AppActionSpec(
      'dak.open',
      'डाक रजिस्टर',
      'प्राप्त पत्र, नोटिस और उनकी कार्यवाही देखें',
      aliases: ['डाक', 'dak', 'mail', 'डाक खोलें'],
    ),
    AppActionSpec(
      'dak.create',
      'नई डाक जोड़ें',
      'श्रेणी चुनें, दस्तावेज जोड़ें और जाँचकर सुरक्षित करें',
      aliases: ['डाक जोड़ें', 'add dak'],
    ),
    AppActionSpec(
      'gd.open',
      'रोज़नामचा आम (GD)',
      'डाक की सूचना से सादे पन्ने की रिपोर्ट और दर्ज रिपोर्टों का इतिहास',
      aliases: [
        'GD',
        'जीडी',
        'रोज़नामचा',
        'रोजनामचा',
        'daily report',
        'डाक रिपोर्ट',
      ],
    ),
    AppActionSpec(
      'case.create',
      'नया मुकदमा जोड़ें',
      'खुद लिखें या जाँचकर AI से भरें',
      aliases: ['नया केस जोड़ें', 'नया केस तैयार करें', 'add case'],
      aiActionName: 'caseDraft',
    ),
    AppActionSpec(
      'case.search',
      'मुकदमा खोजें',
      'नाम, मुकदमा या अपराध संख्या से खोजें',
      aliases: ['मुकदमा ढूँढें', 'search'],
      aiActionName: 'search',
    ),
    AppActionSpec(
      'register.open',
      'रजिस्टर खोलें',
      'मुकदमों की सूची देखें और छाँटें',
      aliases: ['रजिस्टर', 'open register'],
      aiActionName: 'register',
    ),
    AppActionSpec(
      'hearing.today',
      'आज की पेशियाँ',
      'आज तारीख लगे मुकदमे देखें',
      aliases: ['आज की पेशी', 'आज की पेशी दिखाओ'],
      aiActionName: 'today',
    ),
    AppActionSpec(
      'case.incomplete',
      'अधूरी जानकारी जाँचें',
      'जिन मुकदमों की जानकारी बाकी है',
      aliases: ['अधूरे रिकॉर्ड', 'अधूरे रिकॉर्ड की जाँच'],
      aiActionName: 'dataCheck',
    ),
    AppActionSpec(
      'calendar.open',
      'कैलेंडर खोलें',
      'तारीख के अनुसार पेशियाँ देखें',
      aliases: ['कैलेंडर', 'open calendar'],
      aiActionName: 'calendar',
    ),
    AppActionSpec(
      'report.open',
      'रिपोर्ट खोलें',
      'अधिकारी सूचना तैयार करें और साझा करें',
      aliases: ['सूचना खोलें', 'अधिकारी सूचना खोलें', 'reports'],
      aiActionName: 'reports',
    ),
    AppActionSpec(
      'statistics.open',
      'मुकदमों का सार देखें',
      'कुल, लंबित और निस्तारित मुकदमे',
      aliases: ['सांख्यिकी खोलें', 'आँकड़े', 'statistics'],
      aiActionName: 'statistics',
    ),
    AppActionSpec(
      'witness.list',
      'साक्षी सूची खोलें',
      'साक्षी और उनकी कार्यवाही देखें',
      aliases: ['साक्षी सूची', 'गवाह सूची'],
      aiActionName: 'witnesses',
    ),
    AppActionSpec(
      'witness.missing_phone',
      'बिना मोबाइल वाले साक्षी',
      'जिन साक्षियों का मोबाइल दर्ज नहीं है',
      aiActionName: 'missingPhones',
    ),
    AppActionSpec(
      'summons.pending',
      'लंबित समन देखें',
      'जिन समन की कार्यवाही बाकी है',
      aliases: ['लंबित समन', 'लंबित समन खोलें'],
      aiActionName: 'pendingSummons',
    ),
    AppActionSpec(
      'backup.open',
      'बैकअप और सेटिंग्स',
      'बैकअप बनाएँ, वापस लाएँ या सेटिंग बदलें',
      aliases: ['बैकअप', 'बैकअप स्क्रीन खोलें'],
      aiActionName: 'backup',
    ),
    AppActionSpec(
      'witness.add',
      'साक्षी जोड़ें',
      'मुकदमा चुनकर साक्षी का विवरण भरें',
      aliases: ['साक्षी जोड़ने का फॉर्म खोलें'],
      aiActionName: 'addWitness',
    ),
    AppActionSpec(
      'hearing.add',
      'कार्यवाही दर्ज करें',
      'तारीख, कार्यवाही और अगली पेशी भरें',
      aliases: ['कार्यवाही का फॉर्म खोलें', 'पेशी दर्ज करें'],
      aiActionName: 'addHearing',
    ),
    AppActionSpec('task.list', 'पैरवी कार्य देखें', 'पूरा करना बाकी काम देखें'),
    AppActionSpec(
      'task.add',
      'पैरवी कार्य जोड़ें',
      'काम, नियत तारीख और रिमाइंडर भरें',
    ),
    AppActionSpec(
      'ai.open',
      'Pairvi AI सहायक',
      'बोलें, लिखें या दस्तावेज से जानकारी लें',
    ),
    AppActionSpec(
      'settings.open',
      'ऐप का रूप बदलें',
      'अक्षरों का आकार और हल्की या गहरी थीम चुनें',
      aliases: ['फॉन्ट', 'फ़ॉन्ट', 'अक्षर', 'font', 'text size', 'theme'],
    ),
    AppActionSpec(
      'witness.attendance',
      'उपस्थिति दर्ज करें',
      'उपस्थित, अनुपस्थित या हाजिरी माफ',
    ),
    AppActionSpec(
      'witness.testimony',
      'गवाही दर्ज करें',
      'मुख्य परीक्षा, जिरह या पुनः परीक्षा',
    ),
    AppActionSpec(
      'witness.summons',
      'समन की कार्यवाही',
      'समन और तामील की स्थिति दर्ज करें',
    ),
    AppActionSpec(
      'witness.edit',
      'साक्षी का विवरण बदलें',
      'श्रेणी और वर्तमान स्थिति दर्ज करें',
    ),
    AppActionSpec(
      'witness.summary',
      'समन का सार बदलें',
      'पुराने रिकॉर्ड की संक्षिप्त समन स्थिति चुनें',
    ),
    AppActionSpec(
      'case.edit',
      'मुकदमे में संशोधन करें',
      'पहले से दर्ज विवरण बदलें',
    ),
    AppActionSpec(
      'case.history',
      'संशोधन इतिहास',
      'कब और क्या जानकारी बदली गई',
    ),
    AppActionSpec(
      'document.add',
      'दस्तावेज जोड़ें',
      'फोटो या PDF मुकदमे से जोड़ें',
    ),
    AppActionSpec(
      'backup.create',
      'बैकअप बनाएँ',
      'पासवर्ड से सुरक्षित पूरी प्रति बनाएँ',
    ),
    AppActionSpec(
      'backup.restore',
      'बैकअप वापस लाएँ',
      'जाँचकर सुरक्षित रूप से नया रजिस्टर पुनर्स्थापित करें',
    ),
    AppActionSpec(
      'report.export',
      'रिपोर्ट साझा करें',
      'PDF बनाएँ और भेजने का ऐप चुनें',
    ),
  ];

  static AppActionSpec? byId(String id) {
    for (final action in all) {
      if (action.id == id) return action;
    }
    return null;
  }

  static String label(String id) => byId(id)?.label ?? id;

  static String normalize(String text) =>
      text.trim().toLowerCase().replaceFirst(RegExp(r'[.!?।]+$'), '').trim();

  static AppActionSpec? matchCommand(String text) {
    final query = normalize(text);
    if (query.isEmpty) return null;
    for (final action in all.where((item) => item.aiActionName != null)) {
      if ([
        action.label,
        ...action.aliases,
      ].any((value) => normalize(value) == query)) {
        return action;
      }
    }
    return null;
  }

  static List<AppActionSpec> searchable(String text) {
    final query = normalize(text);
    return all
        .where(
          (action) =>
              query.isEmpty ||
              [
                action.label,
                action.description,
                ...action.aliases,
              ].any((value) => normalize(value).contains(query)),
        )
        .toList(growable: false);
  }
}
