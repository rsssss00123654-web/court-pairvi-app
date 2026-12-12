# API Key जाँच और छोटे, पढ़ने योग्य controls

## Gemini Key सेट करना

**सहायक → Pairvi AI सेटिंग्स** खोलें।

1. **पेस्ट करें** से अपनी पूरी Key भरें। आँख वाला बटन केवल आपके दबाने पर Key
   दिखाता है; सामान्य रूप में Key छिपी रहती है।
2. **Key सुरक्षित करें** दबाएँ। यह फोन के secure storage में होता है और इसके
   लिए इंटरनेट जरूरी नहीं है। “सुरक्षित” का अर्थ Google ने Key स्वीकार कर ली,
   ऐसा नहीं है।
3. इंटरनेट उपलब्ध होने पर **उपलब्ध मॉडल देखें** दबाएँ। सूची आपकी Key के साथ
   Google के `models.list` जवाब से आती है।
4. मॉडल पर टिक लगाएँ, फिर **जाँचें और मॉडल सुरक्षित करें** दबाएँ। ऐप एक छोटा
   काल्पनिक निर्देश भेजकर वास्तविक structured JSON जवाब जाँचता है। किसी केस
   या जुड़े दस्तावेज़ का उपयोग इस परीक्षण में नहीं होता।
5. परीक्षण और मॉडल का सुरक्षित होना, दोनों सफल होने पर **API Key सत्यापित है**
   का हरा टिक दिखता है। यह उस समय के सफल परीक्षण का संकेत है। Key या मॉडल
   बदलने, त्रुटि आने अथवा स्क्रीन दोबारा खोलने पर पुरानी पुष्टि नहीं दिखाई जाती।

मॉडल की उपलब्धता, कोटा और शुल्क Google project पर निर्भर हैं। मॉडल सूची आने
से generation quota या मुफ्त उपयोग सिद्ध नहीं होता। ऐप कोई billing setting
नहीं बदलता। परीक्षण और सामान्य AI generation दोनों फोन की मौजूदा 10 अनुरोध
प्रति UTC दिन सीमा में गिने जाते हैं। कोई स्वतः retry या दूसरे मॉडल का चुपचाप
उपयोग नहीं होता।

## Key सेव न होने का सुधार

पुरानी स्थानीय जाँच केवल अक्षर, अंक, `_` और `-` स्वीकार करती थी, साथ ही
20–128 अक्षरों की सीमा लगाती थी। इस कारण अलग प्रारूप की पूरी Key भी सेव होने
से पहले रुक सकती थी। नया Google key helper credential को opaque value मानता
है: कोई fixed prefix, अनुमानित exact length या पुरानी alphabet लागू नहीं है।
केवल सीमा के बाहर whitespace/copy marks हटते हैं; Key के बीच के अक्षर नहीं
बदले जाते। बीच के whitespace/control characters, खाली मान और 4096 से लंबी
Key अस्वीकार होती हैं। TextField लंबी paste की गई Key को चुपचाप काटता नहीं है।

Google की दस्तावेज़ी जानकारी standard तथा authorization keys अलग बताती है;
इसलिए वास्तविक स्वीकार्यता की पुष्टि provider request से होती है:

- [Gemini API keys](https://ai.google.dev/gemini-api/docs/api-key)
- [Models API](https://ai.google.dev/api/models)
- [API errors](https://aistudio.google.com/docs/api-errors)

पुरानी secure storage key का नाम वही है, इसलिए सुरक्षित पुरानी credentials
पढ़ी जा सकती हैं। Key बदलते समय पुराने मॉडल का चयन साफ होता है। मॉडल केवल
वास्तविक सूची से चुना जाता है; `gemini-3.8-flash` सूची में आने पर ही सुझाव हो
सकता है, runtime fallback नहीं है। मौजूदा users पहली बार मॉडल सूची लाकर जाँच
पूरी करें।

Key और मॉडल के स्थानीय बदलाव क्रम से पूरे होते हैं। पुरानी Key से शुरू हुई
जाँच नई Key के लिए मॉडल सुरक्षित नहीं कर सकती; सामान्य AI अनुरोध भी Key और
मॉडल की एक ही सुरक्षित स्थिति पढ़ता है।

## स्पष्ट त्रुटियाँ

| स्थिति | उपयोगकर्ता को मिलने वाला संकेत |
| --- | --- |
| स्थानीय paste/format समस्या | पूरी Key कॉपी करें; अंदर खाली जगह या अदृश्य अक्षर जाँचें |
| Google ने Key अस्वीकार की | Key गलत, समाप्त या रद्द हो सकती है; AI Studio में जाँचें |
| HTTP 403 | API / app / IP प्रतिबंध या project अनुमति जाँचें |
| HTTP 402 / project prerequisite | Google project/account की स्थिति, सत्यापन और billing स्थिति जाँचें |
| HTTP 429 | project का quota या दर सीमा जाँचें |
| HTTP 404 | उपलब्ध मॉडल सूची फिर लाएँ और मॉडल चुनें |
| नेटवर्क / समय सीमा | इंटरनेट और फोन का समय जाँचकर फिर प्रयास करें |
| structured response अनुपयुक्त | मॉडल ने ऐप का परीक्षण स्वीकार नहीं किया; सफलता का टिक नहीं |
| secure storage failure | सेव का दावा नहीं; जो मान पढ़ा जा सके उसकी स्थिति दिखाई जाती है |

API Key fixed HTTPS host पर `x-goog-api-key` header में जाती है, URL में नहीं।
किसी server-returned URL पर request नहीं भेजी जाती; redirects बंद हैं। Key,
raw server errors और response metadata स्क्रीन या logs में नहीं लिखे जाते।
मॉडल सूची और generation responses के size, page और time limits हैं।

## Professional typography और layout

| भाग | सामान्य base size |
| --- | --- |
| स्क्रीन शीर्षक | 20 |
| भाग का शीर्षक | 16 |
| मुख्य पाठ, input, विकल्प, बटन | 14 |
| सहायता और navigation labels | 12 |
| dashboard / आँकड़ों की संख्या | 24 |

**और → ऐप का रूप → अक्षरों का आकार** में **छोटा / सामान्य / बड़ा** चुनें।
सामान्य डिफ़ॉल्ट है। यह चुनाव सुरक्षित रहता है और फोन की accessibility text
scaling भी लागू रहती है। nonlinear system scaling को स्थिर multiplier से
बदला या clamp नहीं किया जाता; preference दोबारा लपेटने से आकार गुणा नहीं होता।

छोटे टिक विकल्प जगह और वास्तविक text measurement के अनुसार दो कॉलम में आ
सकते हैं। लंबे विवरण, संकरी स्क्रीन और बड़े अक्षरों पर एक कॉलम रहता है। एकल
चयन, वैकल्पिक चयन हटाना, लंबी सूची में खोज और cancel का व्यवहार बना रहता है।
मुख्य dashboard cards में पूरे शब्दों के लिए जगह जाँची जाती है; बड़ी लिखावट
में एक कॉलम रहता है। कार्ड और फॉर्म की अतिरिक्त खाली जगह कम है, जबकि बटन
और विकल्पों के touch targets कम से कम 48dp हैं।

## सत्यापन का दायरा

नए tests नकली credentials और fake transport/store इस्तेमाल करते हैं: offline
save, explicit paste, show/hide, model listing, वास्तविक generation response
contract, quota/error redaction, partial storage failures, selected-model use,
पुरानी success state हटना, text preference persistence, nonlinear scaling,
320px layouts और टिक/callback व्यवहार। किसी live personal key का परीक्षण CI
में नहीं होता। Python regression scripts मौजूदा record/data व्यवहार जाँचती हैं।

असली फोन पर अंतिम जाँच: अपने system font size के साथ होम और फॉर्म खोलें,
छोटा/सामान्य/बड़ा बदलें, settings फिर खोलकर आकार देखें, अपनी Key फोन पर पेस्ट
करें और ऊपर दिए क्रम से मॉडल का परीक्षण करें। वास्तविक device की secure
storage, keyboard, TalkBack और Google project की पहुँच वहीं सत्यापित होती है।
