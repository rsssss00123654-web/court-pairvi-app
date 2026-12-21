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

## Teach the paste parser

A label is different from its value. For example, a document may say
`अगली सुनवाई का दिन: 24/03/2029`. The reusable rule is that the heading
means **तारीख पेशी**. The date itself is not part of the rule.

In the Case paste box, use **सिखाएँ** beside an eligible unrecognized
heading, pick its field, and review the re-read text before filling the
form. Later documents can use the same heading with different values.
In Dak, correct the field during review or assign the source value to the
right field, then save. Eligible corrections can teach a category-specific
heading, including reused labels from Markdown or Excel. A field already
filled correctly or left unchanged is not evidence of a correction.
Learning is local and does not save a Case or a Dak record by itself.
Standard headings and field safety checks still take priority. Identifiers,
ambiguous values and person-specific labels cannot be taught as generic
rules. When the form has no suitable field, keep or review the original
rather than inventing a value or a new database column.
