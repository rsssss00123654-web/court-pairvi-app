// Entirely synthetic identities and identifiers; mirrors the reported layout.
const names = ['नमूना प्रथम', 'नमूना द्वितीय', 'नमूना तृतीय',
  'नमूना चतुर्थ', 'नमूना पंचम', 'नमूना षष्ठ'];
const types = ['प्राथमिकी साक्ष्य', 'चक्षुदर्शी साक्ष्य', 'गिरफ्तारी के गवाह',
  'गिरफ्तारी के गवाह', 'प्राथमिकी साक्ष्य', 'अनुसंधान साक्षी'];
const ranks = ['जेटीओ, बीएसएनएल', '', 'हेड कांस्टेबल', 'हेड कांस्टेबल',
  'हेड कांस्टेबल, कायमी लेखक', 'उपनिरीक्षक, विवेचक'];

String current(int i) => i == 0 ? 'परीक्षण कार्यालय, जनपद नमूना' :
    i == 1 ? 'ग्राम उदाहरण, थाना परीक्षण, जनपद नमूना, उत्तर प्रदेश' :
    'थाना परीक्षण, जनपद नमूना';
String permanent(int i) => 'ग्राम काल्पनिक $i, थाना उदाहरण, जनपद अन्य, उत्तर प्रदेश';
String father(int i) => i == 2 || i >= 4 ? 'स्वर्गीय परीक्षण लाल' : 'परीक्षण लाल';
String pno(int i) => '10000000$i';

String fixture({String separator = '\n\n', int count = 6}) => [
  'कुल साक्षियों की संख्या: $count',
  for (var i = 0; i < names.length; i++) [
    'साक्षी संख्या: ${i + 1}',
    'साक्षी का नाम: ${names[i]}',
    'पिता का नाम: ${father(i)}',
    if (ranks[i].isNotEmpty) 'पद: ${ranks[i]}',
    if (i >= 2) 'PNO नंबर: ${pno(i)}',
    'पता: ${current(i)}',
    if (i != 1) 'स्थायी पता: ${permanent(i)}',
    'साक्ष्य का प्रकार: ${types[i]}',
  ].join('\n'),
].join(separator);

