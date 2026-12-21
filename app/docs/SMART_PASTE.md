# Paste text into the Case and Dak forms

Use **मुकदमा जोड़ें → टेक्स्ट से भरें** for one case at a time. Use the
Dak text-paste action for a letter, or the existing bulk intake for several
letters. Both flows run locally and propose values for review; filling a
form is not the same as saving it.

Supported layouts include labelled lines, bullet lists, labelled sentences
in a paragraph, Markdown tables, and spreadsheet clipboard text with
recognizable headings (TSV or basic CSV). Hindi and English labels may be
mixed. For person lists, use an explicit heading such as **साक्षी** or
**अभियुक्त**, or a role column; give each person one row. For a series of
letters, place each letter in its own block with its heading or use a table
with a category column.

Example (synthetic data):

```text
साक्षी सम्मन
- न्यायालय: सीजेएम 17
- मुकदमा संख्या: 642/2028
- अपराध संख्या: 71/2027
- तारीख पेशी: 24/03/2029

साक्षी
| नाम | पिता का नाम | पता |
| --- | --- | --- |
| परीक्षण शालिनी | परीक्षण आनंद | नमूना ग्राम |
| उदाहरण किशोर | उदाहरण अर्जुन | परीक्षण नगर |
```

Use an explicit four-digit year when available. Review unclear names,
numbers and dates against the original. Unrecognized layouts and unlabeled
narrative may only partially fill the form; added format support is not a
guarantee that every pasted document can be interpreted. The supported
fields differ between Case and Dak. For example, the Case form has an
explicit dispatch date field, and a 173(4) BNSS Dak does not show case
number, FIR number or section columns.

No new database columns are required. Run synthetic tests and then check
both paste entry points on an Android test device before release.
