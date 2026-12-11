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

## वैकल्पिक हस्तलेखन मॉडल
हिंदी और English HTR मॉडल परीक्षण स्क्रीन से अलग-अलग डाउनलोड किए जा सकते हैं। डाउनलोड के बाद पहचान डिवाइस पर चलती है; केस की फोटो या पहचाना पाठ किसी सर्वर पर नहीं भेजा जाता। हिंदी पैक लगभग 13 MB और English पैक लगभग 78 MB का है। मॉडल का स्रोत [wycliffeassociates/docscanner-ocr](https://huggingface.co/wycliffeassociates/docscanner-ocr) (Apache-2.0) है और यह PaddleOCR के मॉडल से निर्यात हुआ है; PaddleOCR attribution बनाए रखें। ऐप में डाउनलोड एक निश्चित model revision और SHA-256 जाँच के साथ होता है। यह प्रायोगिक सुविधा है और पहचाने गए पाठ को केस में भरने से पहले उपयोगकर्ता समीक्षा करता है।

### तरीका 2 (बिना कंप्यूटर — फ़्री GitHub Actions से):
इस फ़ोल्डर को GitHub रिपॉजिटरी में अपलोड करें → **Actions** टैब → **Build Android APK** → **Run workflow** → 3-4 मिनट में `court-pairvi-register-apk` डाउनलोड करके मोबाइल में इंस्टॉल करें।
