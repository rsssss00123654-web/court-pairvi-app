# कोर्ट पैरवी रजिस्टर Pro (Flutter + SQLite)

100% ऑफ़लाइन Android मोबाइल ऐप का संपूर्ण सोर्स कोड (v2.0):
- 12-फ़ील्ड केस रजिस्टर + अभियुक्त स्थिति (जेल/ज़मानत/फरार) व निस्तारण (Conviction / Acquittal Rate %)
- तारीख़-वार कार्यवाही इतिहास (Hearing Timeline)
- गवाह व समन/वारंट ट्रैकर (1-टैप कॉल व WhatsApp रिमाइंडर)
- वन-क्लिक PDF कॉज़-लिस्ट व Operation Conviction प्रगति रिपोर्ट
- पत्रावली फ़ोटो / PDF ऑफ़लाइन अटैचमेंट
- दैनिक सुबह का लोकल नोटिफ़िकेशन अलर्ट
- CSV / Excel बैकअप व रिस्टोर + Google ML Kit Devanagari OCR

## Android APK कैसे बनाएँ
### तरीका 1 (कंप्यूटर पर):
```bash
cd court_pairvi_register
flutter create . --org com.pairvi.register --project-name court_pairvi_register
flutter pub get
flutter build apk --release
```
APK फ़ाइल: `build/app/outputs/flutter-apk/app-release.apk` (सुनिश्चित करें कि `android/app/build.gradle` में `minSdk = 21` हो)।

### तरीका 2 (बिना कंप्यूटर — फ़्री GitHub Actions से):
इस फ़ोल्डर को GitHub रिपॉजिटरी में अपलोड करें → **Actions** टैब → **Build Android APK** → **Run workflow** → 3-4 मिनट में `court-pairvi-register-apk` डाउनलोड करके मोबाइल में इंस्टॉल करें।
