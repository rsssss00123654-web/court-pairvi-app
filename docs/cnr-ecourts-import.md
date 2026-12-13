# CNR eCourts import pilot

- Existing CNR field moved to the top of the case form. The user opens the official eCourts district-court site, manually completes CAPTCHA and submits Search. CNR prefill is best-effort; explicit copy is available.
- Only the official HTTPS origin is allowed for navigation and extraction. No hidden API, CAPTCHA automation, server, AI, OCR, bulk lookup, or background refresh.
- User-triggered import reads visible result text locally. English labels and the provided table layout are supported; ambiguous/mismatched results fail closed. Review every proposed field before applying. Existing court transfers stay in the transfer workflow.
- One existing next-hearing-date field only. New untouched empty dates can be selected by default; existing, restored, or edited dates are not selected by default, even if empty. User can edit or clear the same field and save normally.
- Registration Date is extracted only from Case Details and offered in the review as a mapping to the existing cognizance date (अधिक विवरण). Registration is not proof of cognizance; the review explicitly warns the operator to verify the court record and deselect if different. A new untouched empty field may be preselected; saved, restored, or changed/cleared dates require explicit selection. Missing, invalid or ambiguous registration dates are omitted, never substituted with filing or hearing dates. No database migration or extra stored date.
- Original spelling is retained; names, legal sections, and custody must be verified. No witness or custody information is inferred. Existing form defaults remain unchanged. Case history and free-text stage are not automatically inserted into the hearing history/stage dropdown.
- Synthetic parser/date tests; no real court records in repository. Before release, verify official-site terms/permission for integration, Android WebView compatibility, actual CAPTCHA and English result extraction, dates and existing-case editing on device. Manual form entry remains available.

## Repeated-section import fix

- A result can contain repeated non-imported history/order sections. They are boundaries only; none of their dates, names or values are read into the form.
- Ignore empty duplicate headings and token-identical repetitions of import sections, including identical Case Details. Reject conflicting repeated import sections (including different registration details), and mismatched or ambiguous CNRs. Do not concatenate conflicting section contents.
- Support colon-separated values and labels wrapped into up to four tokens; never use the next recognized field label as a missing value. The CNR remains an exact 16-character match, optionally followed by the standard note in parentheses.
- The new tests are synthetic reproductions of possible visible-text layouts, not a captured live DOM. The reported error is explained by the old global duplicate-heading rejection, but the actual repeated heading on the device is not yet known. Re-test the same case on Android; no real court record or CNR is committed.

## CNR-01–10 follow-up (DOM-first)

- Read visible table rows and section headings, not only flattened text. Separate Case Status headings from field labels; exclude process/history/order sections. Row-spanning segments are accepted only when their label/value alignment is unambiguous; otherwise omit the unclear fields.
- Unknown DOM markup may fall back to visible text. Mismatched or ambiguous identity errors never trigger fallback. Visible CNR Number labels must agree with the requested CNR. A verified CNR and registration number are required; absent optional values are omitted and listed in review.
- Normalize equivalent repeated dates and courts; deduplicate party names and simple statute sections. Reject conflicting independent case details or overlapping source fields. Preserve existing case safeguards and the single editable hearing date; no new stored fields or dependencies.
- Review shows extraction source and missing fields. No telemetry, raw case logging, hidden requests or CAPTCHA automation.
- Synthetic parser tests cover repeated status fields, date formats, structured DOM, Processes isolation, mismatched CNR, partial import and deduplication. A form widget regression checks repeated import of the same accused.
- Device acceptance (pending): update signed APK without clearing data; open the previously failing CNR and manually complete CAPTCHA; verify court, party, sections and dates; import twice and check no duplicate names or changes to manually corrected dates; check existing case, different CNR rejection, alternate court/format and incomplete result. Confirm actual DOM layout on Android before release. Never store real case records in tests or logs.
