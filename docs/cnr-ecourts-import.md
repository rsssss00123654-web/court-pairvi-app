# CNR eCourts import pilot

- Existing CNR field moved to the top of the case form. The user opens the official eCourts district-court site, manually completes CAPTCHA and submits Search. CNR prefill is best-effort; explicit copy is available.
- Only the official HTTPS origin is allowed for navigation and extraction. No hidden API, CAPTCHA automation, server, AI, OCR, bulk lookup, or background refresh.
- User-triggered import reads visible result text locally. English labels and the provided table layout are supported; ambiguous/mismatched results fail closed. Review every proposed field before applying. Existing court transfers stay in the transfer workflow.
- One existing next-hearing-date field only. New untouched empty dates can be selected by default; existing, restored, or edited dates are not selected by default, even if empty. User can edit or clear the same field and save normally. No database migration or extra stored date.
- Original spelling is retained; names, legal sections, and custody must be verified. No witness or custody information is inferred. Existing form defaults remain unchanged. Case history and free-text stage are not automatically inserted into the hearing history/stage dropdown.
- Synthetic parser/date tests; no real court records in repository. Before release, verify official-site terms/permission for integration, Android WebView compatibility, actual CAPTCHA and English result extraction, dates and existing-case editing on device. Manual form entry remains available.
