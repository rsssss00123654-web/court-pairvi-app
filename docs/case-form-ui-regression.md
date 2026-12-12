# Case form UI regression review

Compared the form before and after the collapsible-section change. The eight
officer-proforma fields were still present in code, but nested inside the
remarks expansion. The reported gray screen is not reproduced without the
device/runtime log. This change removes the nested expansion and lazy section
lifecycle, uses one scroll viewport with explicit expansion state, and keeps
long Hindi labels outside the input border.

The optional officer-proforma section again has its own header. All eight
existing fields retain their original controller, draft key, and database
column. Date pickers handle old/out-of-range stored values and can clear dates.
Witness summons status is editable using the existing stored field. Removed
person controllers are retired after the frame; failed related-record loads
block edits and provide retry. Required-field and priority checks also run
when sections are closed. CNR import and its single editable hearing date
remain unchanged.

Regression tests use synthetic records, a narrow phone viewport and large
text; no network or actual court records. Verify on Android in light/dark
mode, open/close all sections, add/remove people, edit/clear dates, and save
and reopen a test case. Actual gray-screen cause and on-device fix remain to
be confirmed by testing. No schema change.
