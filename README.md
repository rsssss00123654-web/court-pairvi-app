# Court Pairvi Register

**ऑफ़लाइन कोर्ट पैरवी रजिस्टर — Flutter + SQLite**

यह Android ऐप कोर्ट केस, तारीख़वार कार्यवाही, अभियुक्त, गवाह, समन/वारंट, दस्तावेज़ अटैचमेंट और रिपोर्ट का रिकॉर्ड स्थानीय डिवाइस पर रखने के लिए बनाया गया है।

## मुख्य सुविधाएँ

- ऑफ़लाइन केस रजिस्टर और केस विवरण
- तारीख़वार सुनवाई/कार्यवाही इतिहास
- अभियुक्त और गवाह प्रबंधन
- समन/वारंट की स्थिति और रिमाइंडर
- केस के साथ फ़ोटो/PDF अटैचमेंट
- हिंदी PDF रिपोर्ट
- CSV केस आयात/निर्यात और पूर्ण encrypted backup/restore
- OCR सहायता

## सोर्स कोड

Flutter प्रोजेक्ट `app/` फ़ोल्डर में है।

### ज़रूरी सॉफ़्टवेयर

- Flutter SDK (Dart SDK सहित)
- Android SDK और Android build tools

### लोकल बिल्ड

पूरा क्रम [Canonical Android build](docs/BUILDING.md) में है। मौजूदा Flutter 3.50.2, Java 21 और Android SDK वाले environment में repository root से:

```sh
python3 .github/scripts/verify_build_inputs.py
python3 .github/scripts/bootstrap_android.py
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

यह helper CI का वही Android host/native-bridge setup चलाता है। Fonts repository में checksum सहित हैं। Dependency lockfile के शेष काम और release signing की सीमाएँ build guide में दर्ज हैं।

### GitHub Actions से बिल्ड

रिपॉजिटरी के **Actions** टैब में उपलब्ध Android build workflow चलाएँ। सफल रन के बाद APK artifact डाउनलोड किया जा सकता है।

## डेटा और गोपनीयता

- ऐप का केस डेटा SQLite डेटाबेस में डिवाइस पर रखा जाता है।
- इस रिपॉजिटरी में वास्तविक केस रिकॉर्ड, निजी अटैचमेंट या उपयोगकर्ता डेटाबेस शामिल नहीं किए जाने चाहिए।
- सार्वजनिक सोर्स कोड डाउनलोड करने वाले व्यक्ति को अपने वास्तविक/संवेदनशील केस डेटा के साथ परीक्षण नहीं करना चाहिए।
- ऐप को इंस्टॉल/अपडेट करने या बैकअप/रिस्टोर करने से पहले अपने डेटा का सुरक्षित बैकअप रखें।

## लाइसेंस

इस रिपॉजिटरी का ऐप सोर्स कोड [MIT License](LICENSE) के अंतर्गत उपलब्ध है। `app/assets/fonts/` में शामिल Hind फ़ॉन्ट फ़ाइलें अपने अलग [SIL Open Font License 1.1](app/assets/fonts/OFL.txt) के अंतर्गत हैं। तीसरे पक्ष की dependencies अपने-अपने लाइसेंस के अधीन हैं।

## योगदान

Issues और pull requests के माध्यम से बग रिपोर्ट और सुधार प्रस्तावित किए जा सकते हैं। कृपया किसी भी रिपोर्ट में वास्तविक नाम, केस नंबर, फ़ोन नंबर, दस्तावेज़ या अन्य संवेदनशील जानकारी साझा न करें।
