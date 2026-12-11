# Witness table recognition and phone acceptance

## Problem and changes

A recognizer can read every column of a witness table yet return no form fields:
its blocks may contain one column each, while the old parser expected complete
rows. A cropped witness page could also be rejected because it did not repeat
the FIR or IIF-V form title.

The scan pipeline now reconstructs reading order from positioned words. A table
needs identifiable serial, name and address columns. Wrapped English/Hindi
headers and cells are joined within those columns. Empty cells stay empty;
overlapping columns or an unreadable new person's serial are not guessed into
the previous person's details. Each reconstructed source row retains its image
region for review. Identical text in more than one region has no guessed highlight.
Plain name text on another baseline requires manual review when its row number
is absent, even if it could be a wrapped name. Explicit PNO/mobile continuations
remain usable. Narrow word spaces and overlapping word boxes cannot establish
new column boundaries.

An explicit witness/accused heading supplies the person type. For a cropped page,
the operator can select **साक्षी सूची** or **अभियुक्त सूची** before scanning.
That hint still requires labelled columns and does not declare a document to be
a charge sheet. Explicit document sections override the hint.

Names, father/husband/relative names and full addresses are kept in the editable
identity. Labelled PNO and mobile remain separate. The narrow printed police-rank
abbreviations using `०` as punctuation are preserved without treating arbitrary
numbers as names. An empty relative cell does not create a dangling relationship.

The current scan pipeline sends selected image pixels to Google Cloud Vision
after explicit consent and reconstructs rows from the returned word positions.
PDF pages are rasterized and follow the same cloud pipeline. The raw response
text and reconstructed rows remain separate alternatives; words from different
responses are not spliced together. The crop/rotation preview stays available
before upload. ML Kit, ONNX and the previous automatic local recognition passes
have been removed.

FIR candidates remain visible. A charge sheet takes priority only on pages whose
explicit FIR number, year and police station match. An unidentified additional
document cannot borrow another case's priority; explicit closure reports do not
receive charge-sheet priority. Alternative OCR passes retain this context.

## Review on a phone

1. Configure the separate Google Vision key and review the upload consent.
   Open a case form and choose **अपने-आप** for a full document. For a cropped
   table without its section heading, choose **साक्षी सूची** or **अभियुक्त सूची**.
2. Select the original photo/PDF where available. For a screenshot, keep every
   table column in the crop. If offered, **कागज़ का सुझाया हिस्सा चुनें** proposes
   a paper rectangle between dark margins; inspect it before scanning. **पूरा
   फोटो वापस लें** restores the full image and resets rotation.
3. Check each person's name, father/related person's name and address against the
   source preview. Verify that details from the next witness have not moved into
   the previous row. Check PNO and mobile separately.
4. Confirm FIR/charge-sheet values for the same case. The old FIR choice is still
   available for individual review; nothing is saved until the operator applies
   the selection and saves the case form.
5. If words were read but fields were not recognized, the dialog says so and
   opens the recognized text. **पूरा पाठ कॉपी करें**, manual entry, editing and
   retry remain available. A genuinely empty scan has a different message.

## Validation boundaries

Regression fixtures use synthetic identities and simulated OCR coordinates.
They cover column-major block ordering, wrapped rows/headers, blank cells,
duplicate names, uncertain boundaries, screenshot controls, selected context,
case precedence and a narrow-phone crop review. User case photographs are not
committed to the repository.

Parser and widget tests do not prove recognition accuracy on a physical Android
phone. The same original pages must still be tested in the rebuilt app. Low
resolution, missing columns, damaged text and ambiguous handwriting can still
require manual correction. No accuracy percentage is claimed.
